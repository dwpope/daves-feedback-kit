import Foundation
import Testing
@testable import DavesFeedbackKit

struct KitOutboxTests {
    func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "kit-outbox-\(UUID().uuidString)")
    }
    func outbox(_ net: StubNetwork, folder: URL, pass: String? = "p") -> KitOutbox {
        KitOutbox(folder: folder, client: KitClient(session: net.session, pass: { pass }))
    }
    func queued(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func enqueueWritesToDiskBeforeAnyNetworkAndSendsCommentThenScreenshot() async throws {
        let net = StubNetwork()
        net.queue(.failure(.notConnectedToInternet))
        let dir = folder()
        let box = outbox(net, folder: dir)
        await box.enqueue(KitClientTests.comment(id: "c1"), jpeg: Data([0xFF, 0xD8, 0xFF]))
        // Offline: still on disk, comment and picture together in one folder.
        #expect(queued(dir) == ["c1"])
        #expect(queued(dir.appending(path: "c1")) == ["comment.json", "screenshot.jpg"])

        net.queue(.status(201, "{}"), .status(204, ""))
        await box.flush()
        let paths = net.seen.map { "\($0.method) \($0.path)" }
        #expect(paths == ["PUT /api/comments/c1", "PUT /api/comments/c1", "PUT /api/comments/c1/screenshot"])
        #expect(queued(dir).isEmpty)
    }

    @Test func aCommentQueuedBy1_0WithNoKindIsSentAsAComment() async throws {
        let net = StubNetwork()
        let dir = folder()
        let item = dir.appending(path: "old1")
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        let json = #"{"id":"old1","siteId":"site1","buildId":"b1","appBuild":"124","text":"Too small","pin":{"x":0.25,"y":0.5},"device":{"model":"iPhone16,2","os":"19.0"},"createdAt":"2026-12-18T10:00:00Z"}"#
        try Data(json.utf8).write(to: item.appending(path: "comment.json"))
        net.queue(.status(201, "{}"))
        await outbox(net, folder: dir).flush()
        let r = try #require(net.seen.first)
        #expect(r.path == "/api/comments/old1")
        let body = try #require(JSONSerialization.jsonObject(with: r.body) as? [String: Any])
        #expect(body["kind"] as? String == "comment")
        #expect(queued(dir).isEmpty)
    }

    @Test func aQueuedCommentWithAKindThisVersionDoesNotKnowIsSentAsAComment() async throws {
        let net = StubNetwork()
        let dir = folder()
        let item = dir.appending(path: "new1")
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        let json = #"{"id":"new1","siteId":"site1","buildId":"b1","appBuild":"124","text":"Hmm","pin":null,"device":{"model":"iPhone16,2","os":"19.0"},"createdAt":"2026-12-18T10:00:00Z","kind":"question"}"#
        try Data(json.utf8).write(to: item.appending(path: "comment.json"))
        net.queue(.status(201, "{}"))
        await outbox(net, folder: dir).flush()
        let r = try #require(net.seen.first)
        #expect(r.path == "/api/comments/new1")
        let body = try #require(JSONSerialization.jsonObject(with: r.body) as? [String: Any])
        #expect(body["kind"] as? String == "comment")
        #expect(queued(dir).isEmpty)
    }

    @Test func aNetworkErrorKeepsTheCommentAndTheNextFlushSendsIt() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        net.queue(.failure(.timedOut))
        await box.enqueue(KitClientTests.comment(id: "c1"), jpeg: nil)
        #expect(queued(dir) == ["c1"])
        net.queue(.status(201, "{}"))
        await box.flush()
        #expect(queued(dir).isEmpty)
        #expect(net.seen.count == 2)
    }

    @Test func aDeletedAnswerCountsAsSent() async {
        let net = StubNetwork()
        let dir = folder()
        net.queue(.status(200, #"{"deleted":true}"#))
        await outbox(net, folder: dir).enqueue(KitClientTests.comment(id: "c1"), jpeg: nil)
        #expect(queued(dir).isEmpty)
    }

    @Test func needsJoinKeepsTheCommentUntilThereIsAPass() async {
        let net = StubNetwork()
        let dir = folder()
        net.queue(.status(403, #"{"error":{"code":"pass_only","message":"x"}}"#))
        await outbox(net, folder: dir, pass: "old").enqueue(KitClientTests.comment(id: "c1"), jpeg: nil)
        #expect(queued(dir) == ["c1"])
        // Joined since: a fresh pass appears and it goes.
        net.queue(.status(201, "{}"))
        await outbox(net, folder: dir, pass: "new").flush()
        #expect(queued(dir).isEmpty)
        #expect(net.seen.last?.headers["Authorization"] == "Bearer new")
    }

    @Test(arguments: ["no_access", "blocked"])
    func aRefusalKeepsEveryCommentAndStopsThePass(code: String) async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        await box.save(KitClientTests.comment(id: "c1", at: 1), jpeg: nil)
        await box.save(KitClientTests.comment(id: "c2", at: 2), jpeg: nil)
        net.queue(.status(403, #"{"error":{"code":"\#(code)","message":"x"}}"#))
        await box.flush()
        #expect(queued(dir) == ["c1", "c2"])
        #expect(net.seen.count == 1)
    }

    @Test func fiveHundredKeepsAndFourHundredDrops() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        net.queue(.status(503, "{}"))
        await box.enqueue(KitClientTests.comment(id: "c1"), jpeg: nil)
        #expect(queued(dir) == ["c1"])
        net.queue(.status(400, "{}"))
        await box.flush()
        #expect(queued(dir).isEmpty)
    }

    @Test func sendsOldestFirstAndStopsAtTheFirstNetworkFailure() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        // Written while offline, in the wrong order.
        net.queue(.failure(.notConnectedToInternet), .failure(.notConnectedToInternet))
        await box.enqueue(KitClientTests.comment(id: "later", at: 30), jpeg: nil)
        await box.enqueue(KitClientTests.comment(id: "earlier", at: 10), jpeg: nil)
        let before = net.seen.count
        net.queue(.status(201, "{}"), .status(201, "{}"))
        await box.flush()
        let order = net.seen.dropFirst(before).map(\.path)
        #expect(order == ["/api/comments/earlier", "/api/comments/later"])
        #expect(queued(dir).isEmpty)
    }

    @Test func aScreenshotThatCannotBeSentNeverHoldsBackTheWords() async {
        let net = StubNetwork()
        let dir = folder()
        net.queue(.status(201, "{}"), .status(415, "{}"))
        await outbox(net, folder: dir).enqueue(KitClientTests.comment(id: "c1"), jpeg: Data([1, 2, 3]))
        #expect(queued(dir).isEmpty)
    }
}
