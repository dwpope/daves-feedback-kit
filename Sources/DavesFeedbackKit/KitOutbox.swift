import Foundation
import os

/// Keeps comments on the phone until the service has them. Each queued comment has its own folder holding
/// `comment.json` and, if there is one, `screenshot.jpg`; the json is written last, so it is what makes a comment queued.
/// The disk is written before anything touches the network.
public actor KitOutbox {
    private let folder: URL
    private let client: KitClient
    private let log = Logger(subsystem: "DavesFeedbackKit", category: "outbox")
    private var flushing = false
    private var again = false

    public init(folder: URL, client: KitClient) {
        self.folder = folder
        self.client = client
    }

    /// Writes the comment (and picture) to disk, then tries to send everything waiting.
    public func enqueue(_ comment: KitComment, jpeg: Data?) async {
        guard save(comment, jpeg: jpeg) else { return }
        await flush()
    }

    /// Writes the comment (and picture) to disk without sending. False when it could not be written.
    @discardableResult
    public func save(_ comment: KitComment, jpeg: Data?) -> Bool {
        let dir = folder.appending(path: comment.id)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // A full phone may have room for the words but not the picture.
            if let jpeg { try? jpeg.write(to: dir.appending(path: "screenshot.jpg"), options: .atomic) }
            try JSONEncoder().encode(comment).write(to: dir.appending(path: "comment.json"), options: .atomic)
        } catch {
            log.error("Could not queue a comment: \(error.localizedDescription, privacy: .public)")
            return false
        }
        return true
    }

    /// Everything not yet sent, oldest first.
    public func waiting() -> [KitComment] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var found: [KitComment] = []
        for name in names {
            let dir = folder.appending(path: name)
            if let data = try? Data(contentsOf: dir.appending(path: "comment.json")),
               let comment = try? JSONDecoder().decode(KitComment.self, from: data) {
                found.append(comment)
            } else {
                // A folder with no readable comment is what a crash mid-write leaves; nothing in it can be sent.
                try? FileManager.default.removeItem(at: dir)
            }
        }
        return found.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Sends what is waiting, in order. Safe to call often: a call made while sending asks for one more pass.
    public func flush() async {
        if flushing { again = true; return }
        flushing = true
        repeat {
            again = false
            for comment in waiting() {
                guard await send(comment) else { break }
            }
        } while again
        flushing = false
    }

    /// False means stop this pass: there is no connection or no pass, so the rest would fail the same way.
    private func send(_ comment: KitComment) async -> Bool {
        let dir = folder.appending(path: comment.id)
        do {
            try await client.sendComment(comment)
        } catch KitError.rejected(let status) {
            log.error("The service refused a comment (\(status)); dropping it")
            try? FileManager.default.removeItem(at: dir)
            return true
        } catch KitError.server(let status) {
            log.notice("The service had a problem (\(status)); will retry")
            return true  // that comment stays; later ones may still go
        } catch {
            return false  // offline, needs a join, no access or blocked: kept
        }
        if let jpeg = try? Data(contentsOf: dir.appending(path: "screenshot.jpg")) {
            do {
                try await client.sendScreenshot(id: comment.id, jpeg: jpeg)
            } catch KitError.rejected {
                // Will never be accepted: the words are safe, so let the picture go.
            } catch KitError.server {
                return true
            } catch {
                return false
            }
        }
        try? FileManager.default.removeItem(at: dir)
        return true
    }
}
