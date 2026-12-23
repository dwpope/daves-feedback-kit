import Foundation
import os

/// Keeps comments on the phone until the service has them. Those with a sender wait in a second folder beside
/// the first, `<name>-own`, because kit 1.1 sends whatever it finds in the first with the shared pass.
/// Each queued comment has its own folder holding
/// `comment.json` and, if there is one, `screenshot.jpg`; the json is written last, so it is what makes a comment queued.
/// The disk is written before anything touches the network.
public actor KitOutbox {
    /// A sign-in the service would not take during a flush, and whose it was.
    public struct Refusal: Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            /// Their comments are kept for when they sign in again.
            case signedOut
            /// The app is closed to them. Their waiting comments are gone, unless it was the shared pass, or they
            /// have signed in afresh since: then they are kept.
            case noAccess
        }
        public var sender: String?
        /// The token the service refused, which may no longer be the sender's.
        public var token: String
        public var kind: Kind
        public init(sender: String?, token: String, kind: Kind) {
            self.sender = sender; self.token = token; self.kind = kind
        }
    }

    private let folder: URL
    private let ownFolder: URL
    private let client: KitClient
    private let token: (@Sendable (String?) -> String?)?
    private let log = Logger(subsystem: "DavesFeedbackKit", category: "outbox")
    private var flushing = false
    private var again = false

    /// `token` gives the sign-in for a comment's sender, or nil when there is none just now. Without it every
    /// comment with no sender goes with the client's own pass, and those with a sender are kept.
    public init(folder: URL, client: KitClient, token: (@Sendable (String?) -> String?)? = nil) {
        self.folder = folder
        self.ownFolder = folder.deletingLastPathComponent().appending(path: folder.lastPathComponent + "-own")
        self.client = client
        self.token = token
    }

    /// Writes the comment (and picture) to disk, then tries to send everything waiting.
    public func enqueue(_ comment: KitComment, jpeg: Data?) async {
        guard save(comment, jpeg: jpeg) else { return }
        await flush()
    }

    /// Writes the comment (and picture) to disk without sending. False when it could not be written.
    @discardableResult
    public func save(_ comment: KitComment, jpeg: Data?) -> Bool {
        let dir = directory(for: comment)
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
        var found: [KitComment] = []
        for dir in [folder, ownFolder].flatMap(entries) {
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

    private func entries(in parent: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.map { parent.appending(path: $0) }
    }

    private func directory(for comment: KitComment) -> URL {
        (comment.sender == nil ? folder : ownFolder).appending(path: comment.id)
    }

    /// Removes everything this person has waiting, including a comment being sent right now.
    public func discard(sender: String) {
        for comment in waiting() where comment.sender == sender {
            try? FileManager.default.removeItem(at: directory(for: comment))
        }
    }

    /// Sends what is waiting, in order, each with its own sender's sign-in, and says which sign-ins were refused.
    /// Safe to call often: a call made while sending asks for one more pass and returns nothing itself.
    @discardableResult
    public func flush() async -> Set<Refusal> {
        if flushing { again = true; return [] }
        flushing = true
        var refusals: Set<Refusal> = []
        repeat {
            again = false
            var stopped: Set<String?> = []
            comments: for comment in waiting() {
                // It may have been discarded since the list was read.
                let file = directory(for: comment).appending(path: "comment.json")
                guard FileManager.default.fileExists(atPath: file.path), !stopped.contains(comment.sender) else { continue }
                // Read for each comment, so a sign-out stops the rest.
                var pass: String?
                if let token {
                    guard let found = token(comment.sender) else { continue }
                    pass = found
                } else if comment.sender != nil {
                    continue  // the client's pass is not theirs
                }
                guard let error = await send(comment, token: pass) else { continue }
                // Offline, or one pass for everything: the rest would fail the same way.
                guard let token, let pass else { break }
                let kind: Refusal.Kind
                switch (error, comment.sender) {
                case (.noAccess, let sender?):
                    kind = .noAccess
                    // If they have signed in afresh since, the new sign-in gets its own answer.
                    let now = token(sender)
                    if now == nil || now == pass { discard(sender: sender) }
                case (.rejected(404), nil):
                    kind = .noAccess
                case (.needsJoin, _), (.blocked, _), (.noAccess, nil):
                    kind = .signedOut
                default:
                    break comments
                }
                stopped.insert(comment.sender)
                refusals.insert(Refusal(sender: comment.sender, token: pass, kind: kind))
            }
        } while again
        flushing = false
        return refusals
    }

    /// Nil means carry on with the next one. An error means this comment, and others like it, can't go just now.
    private func send(_ comment: KitComment, token: String?) async -> KitError? {
        let dir = directory(for: comment)
        do {
            if let token {
                try await client.sendComment(comment, token: token)
            } else {
                try await client.sendComment(comment)
            }
        } catch KitError.rejected(404) where token != nil && comment.sender == nil {
            return .rejected(status: 404)  // the app isn't open to whoever has the shared pass: kept
        } catch KitError.rejected(let status) {
            log.error("The service refused a comment (\(status)); dropping it")
            try? FileManager.default.removeItem(at: dir)
            return nil
        } catch KitError.server(let status) {
            log.notice("The service had a problem (\(status)); will retry")
            return nil  // that comment stays; later ones may still go
        } catch {
            return error as? KitError ?? .offline  // offline, needs a join, no access or blocked: kept
        }
        if let jpeg = try? Data(contentsOf: dir.appending(path: "screenshot.jpg")) {
            do {
                if let token {
                    try await client.sendScreenshot(id: comment.id, jpeg: jpeg, token: token)
                } else {
                    try await client.sendScreenshot(id: comment.id, jpeg: jpeg)
                }
            } catch KitError.rejected {
                // Will never be accepted: the words are safe, so let the picture go.
            } catch KitError.server {
                return nil
            } catch {
                return error as? KitError ?? .offline
            }
        }
        try? FileManager.default.removeItem(at: dir)
        return nil
    }
}
