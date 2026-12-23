import DavesFeedbackShared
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
    func files(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }
    /// Where comments with a sender wait.
    func own(_ folder: URL) -> URL {
        folder.deletingLastPathComponent().appending(path: folder.lastPathComponent + "-own")
    }
    /// Everything waiting, in either folder.
    func queued(_ folder: URL) -> [String] {
        (files(folder) + files(own(folder))).sorted()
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

    // MARK: Whose comment it is

    /// Sign-ins by sender, changeable while the outbox holds on to the closure.
    final class Tokens: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String?: String]
        init(_ values: [String?: String]) { self.values = values }
        subscript(_ sender: String?) -> String? {
            get { lock.withLock { values[sender] } }
            set { lock.withLock { values[sender] = newValue } }
        }
    }

    func outbox(_ net: StubNetwork, folder: URL, tokens: Tokens) -> KitOutbox {
        KitOutbox(folder: folder, client: KitClient(session: net.session, pass: { "shared" }), token: { tokens[$0] })
    }
    func comment(_ id: String, at: TimeInterval, by sender: String?) -> KitComment {
        var comment = KitClientTests.comment(id: id, at: at)
        comment.sender = sender
        return comment
    }
    func sent(_ net: StubNetwork) -> [String] {
        net.seen.map { "\($0.path) \($0.headers["Authorization"] ?? "none")" }
    }
    /// Sarah's two, then Tom's, then one for the shared pass.
    func fill(_ box: KitOutbox) async {
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        await box.save(comment("s2", at: 2, by: "sarah"), jpeg: nil)
        await box.save(comment("t1", at: 3, by: "tom"), jpeg: nil)
        await box.save(comment("x1", at: 4, by: nil), jpeg: nil)
    }

    @Test func neverSendsOnePersonsCommentAsAnother() async {
        let net = StubNetwork()
        let dir = folder()
        let own = MemoryOwnStore()
        let shared = MemorySharedStore()
        shared.setPass("shared")
        let passes = KitPasses(own: own, shared: shared, signInWithApple: true)
        let box = KitOutbox(folder: dir, client: KitClient(session: net.session, pass: { passes.current()?.token }),
                            token: { passes.token(for: $0) })

        // Sarah writes offline, signs out, and Tom signs in.
        own.setAccount(KitAccount(token: "sarahs", personId: "sarah", name: "Sarah", appleUser: "a1"))
        net.queue(.failure(.notConnectedToInternet))
        await box.enqueue(comment("s1", at: 1, by: passes.current()?.sender), jpeg: Data([1]))
        own.setAccount(KitAccount(token: "toms", personId: "tom", name: "Tom", appleUser: "a2"))
        let before = net.seen.count
        let refusals = await box.flush()
        #expect(net.seen.count == before)
        #expect(refusals.isEmpty)
        #expect(queued(dir) == ["s1"])

        // Sarah signs in again.
        own.setAccount(KitAccount(token: "sarahs-new", personId: "sarah", name: "Sarah", appleUser: "a1"))
        net.queue(.status(201, "{}"), .status(204, ""))
        await box.flush()
        #expect(Array(sent(net).dropFirst(before)) == [
            "/api/comments/s1 Bearer sarahs-new", "/api/comments/s1/screenshot Bearer sarahs-new",
        ])
        #expect(queued(dir).isEmpty)
    }

    @Test func aSenderWithNoTokenIsSkippedAndTheOthersGo() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["tom": "toms", nil: "shared"]))
        await fill(box)
        net.queue(.status(201, "{}"), .status(201, "{}"))
        let refusals = await box.flush()
        #expect(sent(net) == ["/api/comments/t1 Bearer toms", "/api/comments/x1 Bearer shared"])
        #expect(refusals.isEmpty)
        #expect(queued(dir) == ["s1", "s2"])
    }

    @Test(arguments: [(401, "{}"), (403, #"{"error":{"code":"blocked","message":"x"}}"#)])
    func aRefusedSignInKeepsThatSendersCommentsAndStopsOnlyThem(status: Int, body: String) async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs", "tom": "toms", nil: "shared"]))
        await fill(box)
        net.queue(.status(status, body), .status(201, "{}"), .status(201, "{}"))
        let refusals = await box.flush()
        #expect(net.seen.map(\.path) == ["/api/comments/s1", "/api/comments/t1", "/api/comments/x1"])
        #expect(refusals == [.init(sender: "sarah", token: "sarahs", kind: .signedOut)])
        #expect(queued(dir) == ["s1", "s2"])
    }

    static let noAccess = #"{"error":{"code":"no_access","message":"x"}}"#

    @Test func noAccessRemovesThatSendersCommentsAndIsReported() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs", "tom": "toms", nil: "shared"]))
        await fill(box)
        net.queue(.status(403, Self.noAccess), .status(503, "{}"), .status(503, "{}"))
        let refusals = await box.flush()
        #expect(net.seen.map(\.path) == ["/api/comments/s1", "/api/comments/t1", "/api/comments/x1"])
        #expect(refusals == [.init(sender: "sarah", token: "sarahs", kind: .noAccess)])
        #expect(queued(dir) == ["t1", "x1"])
    }

    @Test func noAccessForTheSharedPassKeepsItsComments() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens([nil: "shared"]))
        await box.save(comment("x1", at: 1, by: nil), jpeg: nil)
        await box.save(comment("x2", at: 2, by: nil), jpeg: nil)
        net.queue(.status(403, Self.noAccess))
        let refusals = await box.flush()
        #expect(net.seen.count == 1)
        #expect(refusals == [.init(sender: nil, token: "shared", kind: .signedOut)])
        #expect(queued(dir) == ["x1", "x2"])
    }

    @Test func offlineStopsTheWholePass() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs", "tom": "toms"]))
        await fill(box)
        net.queue(.failure(.notConnectedToInternet))
        let refusals = await box.flush()
        #expect(net.seen.count == 1)
        #expect(refusals.isEmpty)
        #expect(queued(dir) == ["s1", "s2", "t1", "x1"])
    }

    @Test func aRefusedPictureCountsAsARefusalToo() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs", "tom": "toms"]))
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: Data([1]))
        await box.save(comment("s2", at: 2, by: "sarah"), jpeg: nil)
        net.queue(.status(201, "{}"), .status(401, "{}"))
        #expect(await box.flush() == [.init(sender: "sarah", token: "sarahs", kind: .signedOut)])
        #expect(net.seen.count == 2)
        #expect(queued(dir) == ["s1", "s2"])

        net.queue(.status(201, "{}"), .status(403, Self.noAccess))
        #expect(await box.flush() == [.init(sender: "sarah", token: "sarahs", kind: .noAccess)])
        #expect(net.seen.count == 4)
        #expect(queued(dir).isEmpty)
    }

    @Test func signingOutDuringAFlushStopsTheRest() async {
        let net = StubNetwork()
        let dir = folder()
        let tokens = Tokens(["sarah": "sarahs"])
        let box = outbox(net, folder: dir, tokens: tokens)
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        await box.save(comment("s2", at: 2, by: "sarah"), jpeg: nil)
        net.whileInFlight = { _ in tokens["sarah"] = nil }
        net.queue(.status(201, "{}"), .status(201, "{}"))
        await box.flush()
        #expect(net.seen.count == 1)
        #expect(queued(dir) == ["s2"])
    }

    /// Runs `work` on the outbox while a request is held in flight.
    func hold(_ work: @escaping @Sendable () async -> Void) {
        let done = DispatchSemaphore(value: 0)
        Task.detached { await work(); done.signal() }
        #expect(done.wait(timeout: .now() + 5) == .success)
    }

    @Test func discardRemovesOneSendersCommentsAndLeavesTheOthers() async {
        let dir = folder()
        let box = outbox(StubNetwork(), folder: dir, tokens: Tokens([:]))
        await fill(box)
        await box.discard(sender: "sarah")
        #expect(queued(dir) == ["t1", "x1"])
    }

    @Test(arguments: [201, 503])
    func discardAlsoHoldsForACommentBeingSent(status: Int) async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs"]))
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: Data([1]))
        await box.save(comment("s2", at: 2, by: "sarah"), jpeg: nil)
        net.whileInFlight = { _ in hold { await box.discard(sender: "sarah") } }
        net.queue(.status(status, "{}"))
        await box.flush()
        #expect(net.seen.map(\.path) == ["/api/comments/s1"])
        #expect(queued(dir).isEmpty)
    }

    @Test func aFlushDuringAFlushReturnsNothingAndTheRunningOneReports() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs"]))
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        net.whileInFlight = { [net] _ in
            net.whileInFlight = nil
            hold { #expect(await box.flush().isEmpty) }
        }
        net.queue(.status(401, "{}"), .status(401, "{}"))
        #expect(await box.flush() == [.init(sender: "sarah", token: "sarahs", kind: .signedOut)])
        #expect(net.seen.count == 2)
    }

    @Test func theSenderIsSavedButNeverSent() async throws {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs"]))
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        #expect(await box.waiting().map(\.sender) == ["sarah"])
        net.queue(.status(201, "{}"))
        await box.flush()
        let request = try #require(net.seen.first)
        let body = try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        #expect(body["text"] != nil)
        #expect(body["sender"] == nil)
    }

    @Test func aCommentSavedBy1_1LoadsAndGoesWithTheSharedPass() async throws {
        let net = StubNetwork()
        let dir = folder()
        let item = dir.appending(path: "old1")
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        let json = #"{"id":"old1","siteId":"site1","buildId":"b1","appBuild":"124","text":"Too small","pin":null,"device":{"model":"iPhone16,2","os":"19.0"},"createdAt":"2026-12-18T10:00:00Z","kind":"idea"}"#
        try Data(json.utf8).write(to: item.appending(path: "comment.json"))
        let box = outbox(net, folder: dir, tokens: Tokens(["sarah": "sarahs", nil: "shared"]))
        #expect(await box.waiting().map(\.sender) == [nil])
        net.queue(.status(201, "{}"))
        await box.flush()
        #expect(sent(net) == ["/api/comments/old1 Bearer shared"])
        #expect(queued(dir).isEmpty)
    }

    @Test func withNoTokenClosureANamedCommentIsKeptAndTheSharedOnesGo() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: Data([1]))
        await box.save(comment("x1", at: 2, by: nil), jpeg: nil)
        net.queue(.status(201, "{}"))
        #expect(await box.flush().isEmpty)
        #expect(sent(net) == ["/api/comments/x1 Bearer p"])
        #expect(queued(dir) == ["s1"])
    }

    @Test(arguments: [403, 404])
    func withNoTokenClosureSharedCommentsBehaveAs1_1(status: Int) async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir)
        await box.save(comment("x1", at: 1, by: nil), jpeg: nil)
        await box.save(comment("x2", at: 2, by: nil), jpeg: nil)
        net.queue(.status(status, Self.noAccess), .status(201, "{}"))
        #expect(await box.flush().isEmpty)
        // A 403 keeps everything and stops; a 404 drops that one and carries on.
        #expect(queued(dir) == (status == 403 ? ["x1", "x2"] : []))
        #expect(net.seen.count == (status == 403 ? 1 : 2))
    }

    @Test func aNamedCommentNeverAppearsInTheFolder1_1Reads() async {
        let dir = folder()
        let box = outbox(StubNetwork(), folder: dir, tokens: Tokens([:]))
        await box.save(comment("s1", at: 2, by: "sarah"), jpeg: Data([1]))
        await box.save(comment("x1", at: 3, by: nil), jpeg: nil)
        await box.save(comment("t1", at: 1, by: "tom"), jpeg: nil)
        #expect(files(dir) == ["x1"])
        #expect(files(own(dir)) == ["s1", "t1"])
        #expect(own(dir).deletingLastPathComponent().path == dir.deletingLastPathComponent().path)
        #expect(own(dir).lastPathComponent == dir.lastPathComponent + "-own")
        // Both folders, still oldest first.
        #expect(await box.waiting().map(\.id) == ["t1", "s1", "x1"])
    }

    @Test func aSharedCommentTheAppIsNotOpenToIsKeptAndReported() async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["tom": "toms", nil: "shared"]))
        await box.save(comment("x1", at: 1, by: nil), jpeg: nil)
        await box.save(comment("x2", at: 2, by: nil), jpeg: nil)
        await box.save(comment("t1", at: 3, by: "tom"), jpeg: nil)
        net.queue(.status(404, "{}"), .status(201, "{}"))
        #expect(await box.flush() == [.init(sender: nil, token: "shared", kind: .noAccess)])
        #expect(net.seen.map(\.path) == ["/api/comments/x1", "/api/comments/t1"])
        #expect(queued(dir) == ["x1", "x2"])
    }

    @Test(arguments: [(404, "tom"), (400, nil), (415, nil)] as [(Int, String?)])
    func otherRefusedWordsAreStillDropped(status: Int, sender: String?) async {
        let net = StubNetwork()
        let dir = folder()
        let box = outbox(net, folder: dir, tokens: Tokens(["tom": "toms", nil: "shared"]))
        await box.save(comment("c1", at: 1, by: sender), jpeg: nil)
        net.queue(.status(status, "{}"))
        #expect(await box.flush().isEmpty)
        #expect(queued(dir).isEmpty)
    }

    @Test func noAccessForAnOldTokenKeepsTheCommentsForTheNewOne() async {
        let net = StubNetwork()
        let dir = folder()
        let tokens = Tokens(["sarah": "old"])
        let box = outbox(net, folder: dir, tokens: tokens)
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        net.whileInFlight = { _ in tokens["sarah"] = "new" }
        net.queue(.status(403, Self.noAccess))
        #expect(await box.flush() == [.init(sender: "sarah", token: "old", kind: .noAccess)])
        #expect(queued(dir) == ["s1"])
    }

    @Test func noAccessAfterSigningOutStillRemovesTheirComments() async {
        let net = StubNetwork()
        let dir = folder()
        let tokens = Tokens(["sarah": "sarahs"])
        let box = outbox(net, folder: dir, tokens: tokens)
        await box.save(comment("s1", at: 1, by: "sarah"), jpeg: nil)
        net.whileInFlight = { _ in tokens["sarah"] = nil }
        net.queue(.status(403, Self.noAccess))
        #expect(await box.flush() == [.init(sender: "sarah", token: "sarahs", kind: .noAccess)])
        #expect(queued(dir).isEmpty)
    }
}
