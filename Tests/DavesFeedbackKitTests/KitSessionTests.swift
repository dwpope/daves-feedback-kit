import DavesFeedbackShared
import Foundation
import Testing
@testable import DavesFeedbackKit

struct KitSessionTests {
    static let sarah = KitAccount(token: "sarahs", personId: "sarah", name: "Sarah", appleUser: "a1")
    static let tom = KitAccount(token: "toms", personId: "tom", name: "Tom", appleUser: "a2")

    static let card = #"{"siteId":"s1","card":null,"latest":null,"currentBuildId":"b1"}"#
    static let joined = #"{"kind":"pass","token":"sarahs","person":{"id":"sarah","name":"Sarah"},"siteId":"s1"}"#
    static let asked = #"{"receipt":"r1","deletesBy":"2027-01-06T10:00:00.250Z"}"#
    static func error(_ code: String) -> String { #"{"error":{"code":"\#(code)","message":"x"}}"# }

    static func proof(_ appleUser: String = "a1", name: String? = nil) -> AppleProof {
        AppleProof(identityToken: "it", nonce: "n", appleUser: appleUser, authorizationCode: "ac", name: name)
    }

    /// One phone. `session()` again is the app closed and opened.
    struct Phone: Sendable {
        let net = StubNetwork()
        let own: any OwnStoring
        let shared = MemorySharedStore()
        let outbox: KitOutbox
        let client: KitClient
        let signInWithApple: Bool

        init(_ account: KitAccount? = nil, shared pass: String? = nil, own: any OwnStoring = MemoryOwnStore(),
             signInWithApple: Bool = true) {
            self.own = own
            self.signInWithApple = signInWithApple
            if let account { own.setAccount(account) }
            shared.setPass(pass)
            let passes = KitPasses(own: own, shared: shared, signInWithApple: signInWithApple)
            client = KitClient(session: net.session, pass: { nil })
            outbox = KitOutbox(folder: FileManager.default.temporaryDirectory.appending(path: "kit-session-\(UUID().uuidString)"),
                               client: client, token: { passes.token(for: $0) })
        }

        /// By default the time limit never runs out.
        func session(wait: @escaping @Sendable (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(600)) })
            -> KitSession {
            KitSession(siteId: "s1", own: own, shared: shared, client: client, outbox: outbox,
                       signInWithApple: signInWithApple, wait: wait)
        }

        var account: KitAccount? { (try? own.account()) ?? nil }
        var asked: [String] {
            net.seen.map { "\($0.method) \($0.path) \($0.headers["Authorization"]?.replacing("Bearer ", with: "") ?? "none")" }
        }

        func write(_ id: String, by sender: String?) async {
            var comment = KitClientTests.comment(id: id)
            comment.sender = sender
            await outbox.save(comment, jpeg: nil)
        }
        func waiting() async -> [String] { await outbox.waiting().map(\.id) }
    }

    static let cardPath = "/api/apps/s1/card"

    func body(_ request: SeenRequest) throws -> [String: String] {
        try #require(JSONSerialization.jsonObject(with: request.body) as? [String: String])
    }

    // MARK: Joining

    @Test func joiningKeepsTheSignInAndFetchesTheCard() async throws {
        let phone = Phone()
        let session = phone.session()
        #expect(await session.access() == .join(apple: true))
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .joined)
        #expect(phone.account == Self.sarah)
        #expect(phone.own.unfinished(appleUser: "a1") == nil)
        #expect(await session.access() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(phone.shared.card(siteId: "s1")?.latestBuildId == "b1")
        #expect(phone.asked == ["POST /api/join/apple none", "GET \(Self.cardPath) sarahs"])
        let sent = try body(phone.net.seen[0])
        #expect(sent["identityToken"] == "it" && sent["nonce"] == "n" && sent["authorizationCode"] == "ac")
        #expect(sent["name"] == "Sarah" && sent["deviceName"] == "iPhone")
    }

    @Test(arguments: [false, true])
    func aLostAnswerKeepsTheNameAndTheJoinForTheNextTry(reopened: Bool) async throws {
        let phone = Phone()
        var session = phone.session()
        phone.net.queue(.failure(.networkConnectionLost))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .offline)
        #expect(await session.access() == .join(apple: true))
        if reopened { session = phone.session() }

        // Somebody else tries on the same phone: they get neither.
        phone.net.queue(.failure(.networkConnectionLost))
        #expect(await session.join(Self.proof("a2"), deviceName: "iPhone") == .offline)
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card))
        #expect(await session.join(Self.proof(), deviceName: "iPhone") == .joined)

        let sent = try phone.net.seen.prefix(3).map(body)
        let joinId = try #require(sent[0]["joinId"])
        #expect(joinId.wholeMatch(of: /[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/) != nil)  // all the service takes
        #expect(sent[1]["name"] == nil && sent[1]["joinId"] != joinId)
        #expect(sent[2]["name"] == "Sarah" && sent[2]["joinId"] == joinId)
        #expect(phone.own.unfinished(appleUser: "a1") == nil)
        #expect(phone.own.unfinished(appleUser: "a2") != nil)
    }

    @Test func theJoinIsWrittenDownBeforeItIsSent() async {
        let phone = Phone()
        phone.net.during("/api/join/apple") { #expect(phone.own.unfinished(appleUser: "a1")?.name == "Sarah") }
        phone.net.queue(.status(503, "{}"))
        #expect(await phone.session().join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .failed)
    }

    @Test func aNameFromAppleReplacesABlankOneKeptEarlierAndABlankOneNeverReplacesAName() async throws {
        let phone = Phone()
        phone.own.setUnfinished(UnfinishedJoin(appleUser: "a1", name: nil, joinId: "j1"))
        let session = phone.session()
        phone.net.queue(.status(503, "{}"), .status(503, "{}"))
        _ = await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone")
        _ = await session.join(Self.proof(name: " "), deviceName: "iPhone")
        for request in phone.net.seen {
            #expect(try body(request)["name"] == "Sarah")
            #expect(try body(request)["joinId"] == "j1")
        }
    }

    @Test(arguments: ["blocked", "no_access"])
    func aRefusedJoinHoldsUntilTheAppComesBack(code: String) async {
        let phone = Phone(shared: "shared")
        let session = phone.session()
        phone.net.queue(.status(403, Self.error(code)))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .refused)
        #expect(await session.access() == .refused)
        #expect(await session.check() == .refused)
        #expect(await session.maySend() == false)
        #expect(phone.net.seen.count == 1)
        #expect(phone.own.unfinished(appleUser: "a1")?.name == "Sarah")
        await session.cameBack()
        #expect(await session.access() == .ready(signedInAs: nil))
    }

    @Test(arguments: [(401, "bad_token"), (503, "apple_unavailable"), (400, "bad"), (429, "slow_down")])
    func anyOtherAnswerToAJoinIsAFailure(status: Int, code: String) async {
        let phone = Phone()
        let session = phone.session()
        phone.net.queue(.status(status, Self.error(code)))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .failed)
        #expect(await session.access() == .join(apple: true))
        #expect(phone.own.unfinished(appleUser: "a1")?.name == "Sarah")
    }

    @Test func aSignInThePhoneCannotKeepIsEndedAgain() async {
        let bytes = OwnStoreTests.LockableBytes()
        let phone = Phone(own: KeychainOwnStore(bytes: bytes))
        phone.net.during("/api/join/apple") { bytes.refusesWrites = true }
        phone.net.queue(.status(200, Self.joined), .status(204, ""))
        let session = phone.session()
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .failed)
        #expect(phone.asked == ["POST /api/join/apple none", "POST /api/sign-out sarahs"])
        #expect(phone.own.unfinished(appleUser: "a1")?.name == "Sarah")
        #expect(await session.access() == .join(apple: true))
    }

    @Test func aSecondJoinAtOnceFailsWithoutAsking() async {
        let phone = Phone()
        let session = phone.session()
        phone.net.during("/api/join/apple") {
            #expect(await session.join(Self.proof("a2"), deviceName: "iPhone") == .failed)
        }
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card))
        #expect(await session.join(Self.proof(), deviceName: "iPhone") == .joined)
        #expect(phone.asked == ["POST /api/join/apple none", "GET \(Self.cardPath) sarahs"])
        // And the way is clear again.
        phone.net.queue(.status(503, "{}"))
        _ = await session.join(Self.proof(), deviceName: "iPhone")
        #expect(phone.net.seen.count == 3)
    }

    @Test(arguments: [(401, "sign_in", JoinResult.failed, KitAccess.join(apple: true)),
                      (403, "blocked", .failed, .join(apple: true)), (403, "no_access", .refused, .refused)])
    func aJoinWhoseSignInIsRefusedStraightAwayIsNotJoined(status: Int, code: String, result: JoinResult, access: KitAccess) async {
        let phone = Phone()
        let session = phone.session()
        phone.net.queue(.status(200, Self.joined), .status(status, Self.error(code)))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == result)
        #expect(await session.access() == access)
        #expect(phone.account == nil)
    }

    @Test func signingOutWhileAJoinFetchesTheCardIsNotJoined() async {
        let phone = Phone()
        let session = phone.session()
        phone.net.during(Self.cardPath) { await session.signOut() }
        phone.net.queue(.status(200, Self.joined), .status(204, ""), .status(200, Self.card))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .failed)
        #expect(await session.access() == .join(apple: true))
        #expect(phone.asked.last == "GET \(Self.cardPath) sarahs")
    }

    @Test func aJoinWaitsTwoSecondsForTheCardAndNoLonger() async {
        let phone = Phone()
        let (held, letGo) = AsyncStream.makeStream(of: Void.self)
        phone.net.during(Self.cardPath) { for await _ in held {} }
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card))
        let session = phone.session(wait: { #expect($0 == .seconds(2)) })
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .joined)
        #expect(phone.shared.card(siteId: "s1") == nil)
        letGo.finish()
        #expect(await session.check() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(phone.shared.card(siteId: "s1")?.latestBuildId == "b1")
    }

    @Test func aJoinThatWorksAfterARefusedOneNeedsNoComingBack() async {
        let phone = Phone()
        let session = phone.session()
        phone.net.queue(.status(403, Self.error("blocked")), .status(200, Self.joined), .status(200, Self.card))
        #expect(await session.join(Self.proof("a2"), deviceName: "iPhone") == .refused)
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .joined)
        #expect(await session.access() == .ready(signedInAs: "Sarah", personId: "sarah"))
    }

    @Test func joiningOverAnotherSignInEndsTheOldOneWithoutWaitingForIt() async {
        let phone = Phone(Self.tom)
        let session = phone.session()
        let (held, letGo) = AsyncStream.makeStream(of: Void.self)
        phone.net.during("/api/sign-out") { for await _ in held {} }
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card), .status(204, ""))
        #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .joined)
        #expect(phone.account == Self.sarah)
        // Remembered until the service has heard.
        #expect(phone.own.endedTokens() == ["toms"])
        letGo.finish()
        for _ in 0..<500 where !phone.own.endedTokens().isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.own.endedTokens().isEmpty)
        #expect(phone.asked.last == "POST /api/sign-out toms")
    }

    @Test func aJoinThePhoneCannotKeepLeavesTheOldSignInAlone() async {
        let bytes = OwnStoreTests.LockableBytes()
        let phone = Phone(Self.tom, own: KeychainOwnStore(bytes: bytes))
        phone.net.during("/api/join/apple") { bytes.refusesWrites = true }
        phone.net.queue(.status(200, Self.joined), .status(204, ""))
        #expect(await phone.session().join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .failed)
        #expect(phone.account == Self.tom)
        #expect(phone.asked == ["POST /api/join/apple none", "POST /api/sign-out sarahs"])
    }

    // MARK: Access

    @Test(arguments: [(404, "not_found"), (401, "sign_in")])
    func aSharedPassThatIsRefusedBringsTheAppleButton(status: Int, code: String) async {
        let phone = Phone(shared: "shared")
        await phone.write("x1", by: nil)
        let session = phone.session()
        #expect(await session.access() == .ready(signedInAs: nil))
        phone.net.queue(.status(status, Self.error(code)))
        #expect(await session.check() == .join(apple: true))
        #expect(await session.maySend() == false)
        #expect(await phone.waiting() == ["x1"])
        #expect(phone.shared.pass() == "shared")
        #expect(phone.net.seen.count == 1)
        // Somebody else signs in to Dave's Feedback.
        phone.shared.setPass("another")
        #expect(await session.access() == .ready(signedInAs: nil))
    }

    @Test(arguments: [404, 401])
    func withTheSettingOffNothingChangesAndTheOwnStoreIsLeftAlone(status: Int) async {
        let own = RecordingOwnStore()
        let phone = Phone(shared: "shared", own: own, signInWithApple: false)
        let session = phone.session()
        phone.net.queue(.status(status, "{}"))
        #expect(await session.check() == .ready(signedInAs: nil))
        #expect(await session.maySend())
        #expect(await session.finishWaiting() == [])
        await session.signOut()
        await session.appleRevoked(appleUser: "a1")
        #expect(await session.join(Self.proof(), deviceName: "iPhone") == .failed)
        #expect(await session.delete() == .failed)
        #expect(await session.delete(with: Self.proof()) == .failed)
        #expect(phone.asked == ["GET \(Self.cardPath) shared"])
        phone.shared.setPass(nil)
        #expect(await session.access() == .join(apple: false))
        #expect(await session.maySend() == false)
        #expect(own.calls.isEmpty)
    }

    /// Notes every call, reads included.
    final class RecordingOwnStore: OwnStoring, @unchecked Sendable {
        private let lock = NSLock()
        private var noted: [String] = []
        var calls: [String] { lock.withLock { noted } }
        private func note(_ call: String = #function) { lock.withLock { noted.append(call) } }

        func account() -> KitAccount? { note(); return nil }
        func setAccount(_ account: KitAccount?) -> Bool { note(); return true }
        func unfinished(appleUser: String) -> UnfinishedJoin? { note(); return nil }
        func setUnfinished(_ join: UnfinishedJoin) { note() }
        func clearUnfinished(appleUser: String) { note() }
        func endedTokens() -> [String] { note(); return [] }
        func addEndedToken(_ token: String) -> Bool { note(); return true }
        func removeEndedToken(_ token: String) { note() }
        func receipts() -> [String] { note(); return [] }
        func addReceipt(_ receipt: String) -> Bool { note(); return true }
        func removeReceipt(_ receipt: String) { note() }
    }

    @Test(arguments: [(401, "sign_in"), (403, "blocked")])
    func anEndedSignInIsDroppedAndItsCommentsKept(status: Int, code: String) async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        let session = phone.session()
        phone.net.queue(.status(status, Self.error(code)))
        #expect(await session.check() == .join(apple: true))
        #expect(phone.account == nil)
        #expect(await phone.waiting() == ["s1"])
        #expect(await session.maySend() == false)
    }

    @Test func whenTheAppsOwnSignInHasEndedTheSharedPassIsAskedAboutToo() async {
        let phone = Phone(Self.sarah, shared: "shared")
        phone.net.queue(.status(401, "{}"), .status(404, "{}"))
        #expect(await phone.session().check() == .join(apple: true))
        #expect(phone.asked == ["GET \(Self.cardPath) sarahs", "GET \(Self.cardPath) shared"])
    }

    @Test func noAccessDropsTheSignInAndTheirCommentsAndRefuses() async {
        let phone = Phone(Self.sarah, shared: "shared")
        await phone.write("s1", by: "sarah")
        await phone.write("t1", by: "tom")
        let session = phone.session()
        phone.net.queue(.status(403, Self.error("no_access")))
        // Send is where it is found out.
        #expect(await session.maySend() == false)
        #expect(await session.access() == .refused)
        #expect(phone.account == nil)
        #expect(await phone.waiting() == ["t1"])
        #expect(phone.net.seen.count == 1)
        await session.cameBack()
        #expect(await session.access() == .ready(signedInAs: nil))
    }

    @Test(arguments: [false, true])
    func offlineChangesNothingAndTheyMaySend(ownSignIn: Bool) async {
        let phone = ownSignIn ? Phone(Self.sarah) : Phone(shared: "shared")
        let session = phone.session()
        let before = await session.access()
        phone.net.queue(.failure(.notConnectedToInternet), .status(503, "{}"))
        #expect(await session.maySend())
        #expect(await session.maySend())
        #expect(await session.access() == before)
        #expect(phone.account == (ownSignIn ? Self.sarah : nil))
    }

    @Test func withNobodySignedInTheyMayNotSendAndNothingIsAsked() async {
        let phone = Phone()
        #expect(await phone.session().maySend() == false)
        #expect(phone.net.seen.isEmpty)
    }

    @Test func aSlowAnswerIsWaitedForTwoSecondsAndThenItIsYes() async {
        let phone = Phone(Self.sarah)
        let (held, letGo) = AsyncStream.makeStream(of: Void.self)
        phone.net.during(Self.cardPath) { for await _ in held {} }
        phone.net.queue(.status(403, Self.error("no_access")))
        let session = phone.session(wait: { #expect($0 == .seconds(2)) })
        #expect(await session.maySend())
        // The answer still counts when it comes.
        letGo.finish()
        #expect(await session.check() == .refused)
        #expect(phone.net.seen.count == 1)
    }

    @Test func maySendJoinsACheckAlreadyOnItsWay() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        let (answers, answered) = AsyncStream.makeStream(of: Bool.self)
        phone.net.during(Self.cardPath) {
            Task { answered.yield(await session.maySend()); answered.finish() }
            try? await Task.sleep(for: .milliseconds(50))  // time for a second question to go out, if there were one
        }
        phone.net.queue(.status(403, Self.error("no_access")))
        #expect(await session.check() == .refused)
        for await answer in answers { #expect(!answer) }
        #expect(phone.net.seen.count == 1)
    }

    @Test func whenTheSignInCannotBeReadTheLastAnswerStands() async {
        let bytes = OwnStoreTests.LockableBytes()
        let phone = Phone(Self.sarah, shared: "shared", own: KeychainOwnStore(bytes: bytes))
        let session = phone.session()
        #expect(await session.access() == .ready(signedInAs: "Sarah", personId: "sarah"))
        bytes.locked = true
        #expect(await session.access() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(await phone.session().access() == .join(apple: true))
        #expect(await session.maySend() == false)
        #expect(await session.delete() == .failed)
        #expect(phone.net.seen.isEmpty)
        bytes.locked = false
        #expect(phone.account == Self.sarah)
    }

    // MARK: The sign-in changes while an answer is on its way

    @Test(arguments: [(401, "sign_in"), (403, "no_access")])
    func aRefusalOfAnOldTokenNeverDropsANewerSignIn(status: Int, code: String) async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        let session = phone.session()
        var newer = Self.sarah
        newer.token = "sarahs-new"
        phone.net.during(Self.cardPath) { [newer] in phone.own.setAccount(newer) }
        phone.net.queue(.status(status, Self.error(code)), .status(200, Self.card))
        #expect(await session.check() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(phone.account == newer)
        #expect(await phone.waiting() == ["s1"])
    }

    @Test(arguments: [(200, card), (403, error("no_access"))])
    func signingOutDuringACheck(status: Int, answer: String) async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        phone.net.during(Self.cardPath) { await session.signOut() }
        phone.net.queue(.status(204, ""), .status(status, answer))
        #expect(await session.check() == .join(apple: true))
        #expect(phone.account == nil)
        // Not theirs any more, so the card is not kept.
        #expect(phone.shared.card(siteId: "s1") == nil)
    }

    @Test func joiningDuringACheckOfTheOldSharedPass() async {
        let phone = Phone(shared: "shared")
        let session = phone.session()
        phone.net.during(Self.cardPath) {
            #expect(await session.join(Self.proof(name: "Sarah"), deviceName: "iPhone") == .joined)
        }
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card), .status(404, "{}"), .status(200, Self.card))
        #expect(await session.check() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(phone.account == Self.sarah)
        #expect(phone.shared.card(siteId: "s1")?.latestBuildId == "b1")
        // What was learnt about the shared pass still holds.
        phone.net.queue(.status(204, ""))
        await session.signOut()
        #expect(await session.access() == .join(apple: true))
    }

    // MARK: Signing out

    @Test(arguments: [204, 401])
    func signingOutGoesAtOnceAndTheServiceIsTold(status: Int) async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        let session = phone.session()
        phone.net.during("/api/sign-out") {
            #expect(await session.access() == .join(apple: true))
            #expect(phone.own.endedTokens() == ["sarahs"])
        }
        phone.net.queue(.status(status, "{}"))
        await session.signOut()
        #expect(phone.asked == ["POST /api/sign-out sarahs"])
        #expect(phone.account == nil)
        #expect(phone.own.endedTokens().isEmpty)
        #expect(await phone.waiting() == ["s1"])
    }

    @Test(arguments: [204, 401])
    func signedOutOfflineTheServiceIsToldNextTime(status: Int) async {
        let phone = Phone(Self.sarah)
        phone.net.queue(.failure(.notConnectedToInternet))
        await phone.session().signOut()
        #expect(phone.account == nil)
        #expect(phone.own.endedTokens() == ["sarahs"])

        let next = phone.session()
        phone.net.queue(.status(503, "{}"), .status(status, "{}"))
        #expect(await next.finishWaiting() == [])
        #expect(phone.own.endedTokens() == ["sarahs"])
        #expect(await next.finishWaiting() == [])
        #expect(phone.own.endedTokens().isEmpty)
        #expect(phone.asked == Array(repeating: "POST /api/sign-out sarahs", count: 3))
    }

    @Test func aSignOutThePhoneCannotRememberIsStillToldOnce() async {
        let bytes = OwnStoreTests.LockableBytes()
        let phone = Phone(Self.sarah, own: KeychainOwnStore(bytes: bytes))
        bytes.refusesWrites = true
        phone.net.queue(.failure(.notConnectedToInternet))
        await phone.session().signOut()
        #expect(phone.asked == ["POST /api/sign-out sarahs"])
        #expect(phone.own.endedTokens().isEmpty)
    }

    @Test func stoppingWithAppleDropsOnlyTheAppsOwnSignInAndTellsTheService() async {
        let phone = Phone(Self.sarah, shared: "shared")
        await phone.write("s1", by: "sarah")
        phone.own.addReceipt("r1")
        let session = phone.session()
        phone.net.during("/api/sign-out") { #expect(phone.own.endedTokens() == ["sarahs"]) }
        phone.net.queue(.status(204, ""))
        await session.appleRevoked(appleUser: "a1")
        #expect(await session.access() == .ready(signedInAs: nil))
        #expect(phone.account == nil)
        #expect(phone.shared.pass() == "shared")
        #expect(phone.own.receipts() == ["r1"])
        #expect(await phone.waiting() == ["s1"])
        await Self.until { phone.net.seen.count == 1 && phone.own.endedTokens().isEmpty }
        #expect(phone.asked == ["POST /api/sign-out sarahs"])
        #expect(phone.own.endedTokens().isEmpty)
    }

    @Test func stoppingWithAppleOfflineTheServiceIsToldNextTime() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        phone.net.queue(.failure(.notConnectedToInternet), .status(204, ""))
        await session.appleRevoked(appleUser: "a1")
        #expect(phone.account == nil)
        #expect(phone.own.endedTokens() == ["sarahs"])
        await Self.until { phone.net.seen.count == 1 }
        #expect(await session.finishWaiting() == [])
        #expect(phone.own.endedTokens().isEmpty)
        #expect(phone.asked == Array(repeating: "POST /api/sign-out sarahs", count: 2))
    }

    @Test func stoppingWithAnotherAppleIDLeavesTheSignInAlone() async {
        let phone = Phone(Self.tom)
        let session = phone.session()
        await session.appleRevoked(appleUser: "a1")
        #expect(phone.account == Self.tom)
        #expect(await session.access() == .ready(signedInAs: "Tom", personId: "tom"))
        #expect(phone.own.endedTokens().isEmpty)
        #expect(phone.net.seen.isEmpty)
    }

    /// Waits up to 5 seconds for something that happens behind the session.
    static func until(_ done: () -> Bool) async {
        for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Deleting

    static let deletesBy = Date(timeIntervalSince1970: 1_799_229_600.25)  // 2027-01-06T10:00:00.250Z

    @Test func deletingDropsTheSignInAndTheirCommentsAndIsToldOnceWhenDone() async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        await phone.write("t1", by: "tom")
        let session = phone.session()
        phone.net.queue(.status(202, Self.asked))
        #expect(await session.delete() == .asked(by: Self.deletesBy))
        #expect(await session.access() == .join(apple: true))
        #expect(phone.account == nil)
        #expect(await phone.waiting() == ["t1"])
        #expect(phone.own.receipts() == ["r1"])
        #expect(phone.own.endedTokens().isEmpty)

        let next = phone.session()
        phone.net.queue(.failure(.notConnectedToInternet), .status(503, "{}"), .status(200, #"{"done":false}"#),
                        .status(200, #"{"done":true}"#))
        #expect(await next.finishWaiting() == [])
        #expect(await next.finishWaiting() == [])
        #expect(await next.finishWaiting() == [])
        #expect(phone.own.receipts() == ["r1"])
        #expect(await next.finishWaiting() == ["r1"])
        await next.forgetDeletions(["r1"])
        #expect(phone.own.receipts().isEmpty)
        #expect(await next.finishWaiting() == [])
        #expect(phone.asked == ["POST /api/my/account/delete sarahs"] + Array(repeating: "GET /api/deletions/r1 none", count: 4))
    }

    @Test(arguments: [nil, 503, 403] as [Int?])
    func aDeletionThatFailsChangesNothing(status: Int?) async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        phone.net.queue(status.map { .status($0, Self.error("no_access")) } ?? .failure(.notConnectedToInternet))
        #expect(await phone.session().delete() == .failed)
        #expect(phone.account == Self.sarah)
        #expect(await phone.waiting() == ["s1"])
        #expect(phone.own.receipts().isEmpty)
    }

    @Test func deletingWithASignInThatHadEndedDropsIt() async {
        let phone = Phone(Self.sarah)
        phone.net.queue(.status(401, "{}"))
        #expect(await phone.session().delete() == .failed)
        #expect(phone.account == nil)
    }

    @Test func withNothingToDeleteItSaysSo() async {
        let phone = Phone(shared: "shared")
        let session = phone.session()
        #expect(await session.delete() == .noAccount)
        #expect(phone.net.seen.isEmpty)
        phone.net.queue(.status(404, Self.error("no_account")))
        #expect(await session.delete(with: Self.proof()) == .noAccount)
        phone.net.queue(.failure(.notConnectedToInternet))
        #expect(await session.delete(with: Self.proof()) == .failed)
    }

    @Test func aDateThatCannotBeReadIsTwoWeeksFromNow() async throws {
        let phone = Phone(Self.sarah)
        phone.net.queue(.status(202, #"{"receipt":"r1","deletesBy":"soon"}"#))
        guard case .asked(let date) = await phone.session().delete() else { Issue.record("not asked"); return }
        #expect(abs(date.timeIntervalSinceNow - 14 * 86_400) < 60)
    }

    @Test func someoneRefusedCanStillDelete() async throws {
        let phone = Phone()
        let session = phone.session()
        phone.net.queue(.status(403, Self.error("blocked")), .status(202, Self.asked))
        #expect(await session.join(Self.proof(), deviceName: "iPhone") == .refused)
        #expect(await session.delete(with: Self.proof()) == .asked(by: Self.deletesBy))
        #expect(phone.asked.last == "POST /api/account/delete/apple none")
        #expect(try body(phone.net.seen[1]) == ["identityToken": "it", "nonce": "n"])
        #expect(phone.own.receipts() == ["r1"])
        #expect(await session.access() == .refused)
    }

    @Test(arguments: ["a1", "a2"])
    func deletingWithAppleDropsTheSignInOnlyIfItIsTheirs(appleUser: String) async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        phone.net.queue(.status(202, Self.asked))
        #expect(await phone.session().delete(with: Self.proof(appleUser)) == .asked(by: Self.deletesBy))
        #expect(phone.account == (appleUser == "a1" ? nil : Self.sarah))
        #expect(await phone.waiting() == (appleUser == "a1" ? [] : ["s1"]))
    }

    @Test func deletingWhileACommentIsBeingSent() async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        await phone.write("s2", by: "sarah")
        let session = phone.session()
        phone.net.during("/api/comments/s1") { #expect(await session.delete() == .asked(by: Self.deletesBy)) }
        phone.net.queue(.status(202, Self.asked), .status(401, "{}"))
        await session.sendWaiting()
        #expect(phone.asked == ["POST /api/my/account/delete sarahs", "PUT /api/comments/s1 sarahs"])
        #expect(await phone.waiting().isEmpty)
        #expect(await session.access() == .join(apple: true))
        #expect(phone.own.receipts() == ["r1"])
    }

    @Test func aNewSignInMadeWhileDeletingIsKept() async {
        let phone = Phone(Self.sarah)
        phone.net.during("/api/my/account/delete") { phone.own.setAccount(Self.tom) }
        phone.net.queue(.status(202, Self.asked))
        #expect(await phone.session().delete() == .asked(by: Self.deletesBy))
        #expect(phone.account == Self.tom)
    }

    @Test func aNewerSignInIsKeptWhenTheOldOneTurnsOutToHaveEndedWhileDeleting() async {
        let phone = Phone(Self.sarah)
        phone.net.during("/api/my/account/delete") { phone.own.setAccount(Self.tom) }
        phone.net.queue(.status(401, "{}"))
        #expect(await phone.session().delete() == .failed)
        #expect(phone.account == Self.tom)
    }

    // MARK: What was left waiting

    @Test func commentsGoLastAndARefusedSignInIsDropped() async {
        let phone = Phone(Self.sarah)
        phone.own.addEndedToken("old")
        phone.own.addReceipt("r1")
        await phone.write("s1", by: "sarah")
        let session = phone.session()
        phone.net.queue(.status(204, ""), .status(200, #"{"done":true}"#), .status(401, "{}"))
        #expect(await session.finishWaiting() == ["r1"])
        // Told of the deletion before any comment is sent.
        #expect(phone.asked == ["POST /api/sign-out old", "GET /api/deletions/r1 none"])
        await session.sendWaiting()
        #expect(phone.asked == ["POST /api/sign-out old", "GET /api/deletions/r1 none", "PUT /api/comments/s1 sarahs"])
        #expect(await session.access() == .join(apple: true))
        #expect(await phone.waiting() == ["s1"])
    }

    @Test func aCommentRefusedForNoAccessRefusesTheApp() async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        let session = phone.session()
        phone.net.queue(.status(403, Self.error("no_access")))
        await session.sendWaiting()
        #expect(await session.access() == .refused)
        #expect(phone.account == nil)
        #expect(await phone.waiting().isEmpty)
    }

    @Test(arguments: [404, 401])
    func aSharedCommentThatIsRefusedBringsTheAppleButton(status: Int) async {
        let phone = Phone(shared: "shared")
        await phone.write("x1", by: nil)
        let session = phone.session()
        phone.net.queue(.status(status, "{}"))
        await session.sendWaiting()
        #expect(await session.access() == .join(apple: true))
        #expect(await phone.waiting() == ["x1"])
    }

    @Test func aCommentRefusedUnderAnOldTokenKeepsTheNewSignIn() async {
        let phone = Phone(Self.sarah)
        await phone.write("s1", by: "sarah")
        phone.net.during("/api/comments/s1") { phone.own.setAccount(Self.tom) }
        phone.net.queue(.status(403, Self.error("no_access")))
        let session = phone.session()
        await session.sendWaiting()
        #expect(await session.access() == .ready(signedInAs: "Tom", personId: "tom"))
    }

    /// The app was closed, or the note was cut short.
    @Test func aFinishedDeletionIsToldAgainUntilItHasBeenShown() async {
        let phone = Phone()
        phone.own.addReceipt("r1")
        phone.net.queue(.status(200, #"{"done":true}"#), .status(200, #"{"done":true}"#))
        #expect(await phone.session().finishWaiting() == ["r1"])
        let next = phone.session()
        #expect(await next.finishWaiting() == ["r1"])
        await next.forgetDeletions(["r1"])
        #expect(await phone.session().finishWaiting() == [])
        #expect(phone.asked.count == 2)
    }

    /// The app is opened again while the launch's questions are still out.
    @Test func aSecondFinishDuringOneAsksNothingAgain() async {
        let phone = Phone()
        phone.own.addEndedToken("old")
        phone.own.addReceipt("r1")
        phone.own.addReceipt("r2")
        let session = phone.session()
        phone.net.during("/api/sign-out") { #expect(await session.finishWaiting() == []) }
        phone.net.queue(.status(204, ""), .status(200, #"{"done":true}"#), .status(200, #"{"done":false}"#))
        #expect(await session.finishWaiting() == ["r1"])
        #expect(phone.asked == ["POST /api/sign-out old", "GET /api/deletions/r1 none", "GET /api/deletions/r2 none"])
        // The next return asks about what is still waiting.
        phone.net.queue(.status(200, #"{"done":true}"#), .status(200, #"{"done":true}"#))
        #expect(await session.finishWaiting() == ["r1", "r2"])
    }

    /// A question that was out as the phone slept is usually lost, and the return must not be lost with it.
    @Test func whatWasLostDuringASecondFinishIsAskedOnceMore() async {
        let phone = Phone()
        phone.own.addEndedToken("old")
        phone.own.addReceipt("r1")
        let session = phone.session()
        phone.net.during("/api/sign-out") { #expect(await session.finishWaiting() == []) }
        phone.net.queue(.failure(.networkConnectionLost), .failure(.networkConnectionLost),
                        .status(204, ""), .status(200, #"{"done":true}"#))
        #expect(await session.finishWaiting() == ["r1"])
        #expect(phone.own.endedTokens().isEmpty)
        #expect(phone.asked == ["POST /api/sign-out old", "GET /api/deletions/r1 none",
                                "POST /api/sign-out old", "GET /api/deletions/r1 none"])
    }

    /// Signed out, away and straight back: the service is told once, or again if that was lost.
    @Test(arguments: [false, true])
    func aFinishDuringASignOutWaitsForIt(lost: Bool) async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        let (finished, done) = AsyncStream.makeStream(of: [String].self)
        phone.net.during("/api/sign-out") {
            Task { done.yield(await session.finishWaiting()); done.finish() }
            try? await Task.sleep(for: .milliseconds(100))  // time for a second one to go out, if there were one
            #expect(phone.net.seen.isEmpty)
        }
        phone.net.queue(lost ? .failure(.networkConnectionLost) : .status(204, ""), .status(204, ""))
        await session.signOut()
        for await receipts in finished { #expect(receipts == []) }
        #expect(phone.asked == Array(repeating: "POST /api/sign-out sarahs", count: lost ? 2 : 1))
        #expect(phone.own.endedTokens().isEmpty)
    }

    // MARK: One thing at a time

    @Test func whileADeleteRunsNothingElseOfTheirsStarts() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        phone.net.during("/api/my/account/delete") {
            #expect(await session.join(Self.proof("a2", name: "Tom"), deviceName: "iPhone") == .failed)
            #expect(await session.delete() == .failed)
            #expect(await session.delete(with: Self.proof()) == .failed)
            #expect(await session.maySend() == false)
        }
        phone.net.queue(.status(503, "{}"), .status(200, Self.card))
        #expect(await session.delete() == .failed)
        #expect(phone.asked == ["POST /api/my/account/delete sarahs"])
        #expect(phone.own.unfinished(appleUser: "a2")?.name == "Tom")
        // And the way is clear again.
        #expect(await session.maySend())
    }

    @Test func whileAJoinRunsADeleteIsRefused() async {
        let phone = Phone()
        let session = phone.session()
        phone.net.during("/api/join/apple") {
            #expect(await session.delete() == .failed)
            #expect(await session.delete(with: Self.proof()) == .failed)
        }
        phone.net.queue(.status(200, Self.joined), .status(200, Self.card), .status(202, Self.asked))
        #expect(await session.join(Self.proof(), deviceName: "iPhone") == .joined)
        #expect(await session.delete() == .asked(by: Self.deletesBy))
    }

    @Test func aSendDuringADeleteIsStoppedEvenWithAnAnswerFromTheService() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        phone.net.during("/api/my/account/delete") {
            phone.net.queue(.status(200, Self.card))
            #expect(await session.check() == .ready(signedInAs: "Sarah", personId: "sarah"))
            #expect(await session.readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
        }
        _ = await session.delete()
    }

    @Test(arguments: [true, false])
    func aDeleteGivesUpAfterFifteenSeconds(ownSignIn: Bool) async {
        let waits = Waits()
        let phone = Phone(ownSignIn ? Self.sarah : nil)
        phone.net.during(ownSignIn ? "/api/my/account/delete" : "/api/account/delete/apple") {
            try? await Task.sleep(for: .seconds(1))
        }
        phone.net.queue(.status(202, Self.asked))
        let session = phone.session { waits.add($0) }
        #expect(await (ownSignIn ? session.delete() : session.delete(with: Self.proof())) == .failed)
        #expect(waits.all == [.seconds(15)])
        #expect(phone.account == (ownSignIn ? Self.sarah : nil))
        #expect(phone.own.receipts().isEmpty)
    }

    // MARK: Sending

    static let ready = KitSession.Readiness.ready(sender: "sarah", buildId: "b1")

    @Test func sendAsksTheServiceFirstAndGivesTheSenderAndTheBuild() async {
        let phone = Phone(Self.sarah, shared: "shared")
        phone.net.queue(.status(200, Self.card))
        #expect(await phone.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == Self.ready)
        #expect(phone.asked == ["GET \(Self.cardPath) sarahs"])
        let guest = Phone(shared: "shared")
        guest.net.queue(.status(200, Self.card))
        #expect(await guest.session().readyToSend(showing: .ready(signedInAs: nil)) == .ready(sender: nil, buildId: "b1"))
    }

    @Test func aRefusalStopsASend() async {
        let phone = Phone(Self.sarah)
        phone.net.queue(.status(403, Self.error("no_access")))
        #expect(await phone.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .refused)
        let ended = Phone(Self.sarah)
        ended.net.queue(.status(401, "{}"))
        #expect(await ended.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
    }

    /// Her sign-in has ended, and the phone's shared pass, maybe someone else's, takes its place.
    @Test func aDraftNeverGoesUnderAnotherSignInThanTheOneShowing() async {
        let phone = Phone(Self.sarah, shared: "shared")
        let session = phone.session()
        phone.net.queue(.status(401, "{}"), .status(200, Self.card))
        #expect(await session.readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
        // The draft stays hers: Send stays off, however often she tries, until somebody joins.
        var screen = KitScreenState(signInWithApple: true)
        screen.accessChanged(.ready(signedInAs: "Sarah", personId: "sarah"))
        screen.choose(.comment); screen.text = "Too bright"; screen.sending = true
        screen.sendFinished(.needsJoin, access: await session.access())
        #expect(await session.access() == .ready(signedInAs: nil))
        #expect(!screen.canSend && screen.panel == .join(apple: true) && screen.text == "Too bright")
    }

    @Test func somebodyElseSigningInDuringASendStopsIt() async {
        let phone = Phone(Self.sarah)
        phone.net.during(Self.cardPath) { phone.own.setAccount(Self.tom) }
        phone.net.queue(.status(200, Self.card))
        #expect(await phone.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
    }

    @Test func anotherPersonOfTheSameNameIsStillAnotherPerson() async {
        let phone = Phone(KitAccount(token: "sarahs2", personId: "sarah2", name: "Sarah", appleUser: "a3"))
        phone.net.queue(.status(200, Self.card))
        let session = phone.session()
        #expect(await session.readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
    }

    @Test func withNoBuildYetItAsksOnceMoreAndThenSaysSo() async {
        let phone = Phone(Self.sarah)
        phone.net.queue(.failure(.notConnectedToInternet), .status(200, Self.card))
        #expect(await phone.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == Self.ready)
        let offline = Phone(Self.sarah)
        offline.net.queue(.failure(.notConnectedToInternet), .failure(.notConnectedToInternet))
        #expect(await offline.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .noBuild)
    }

    /// The comment would otherwise be saved just after her others were thrown away.
    @Test func aRefusalWhileWaitingForTheBuildStopsTheSend() async {
        let phone = Phone(Self.sarah)
        phone.net.queue(.failure(.notConnectedToInternet), .status(403, Self.error("no_access")))
        #expect(await phone.session().readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .refused)
    }

    /// The comment would be saved just as everything of theirs is thrown away.
    @Test func aDeleteStartedWhileWaitingForTheBuildStopsTheSend() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        let (held, letGo) = AsyncStream.makeStream(of: Void.self)
        let (deleting, started) = AsyncStream.makeStream(of: Void.self)
        phone.net.during(Self.cardPath) {
            phone.net.during(Self.cardPath) {
                phone.net.during("/api/my/account/delete") {
                    started.finish()
                    for await _ in held {}
                }
                Task { #expect(await session.delete() == .asked(by: Self.deletesBy)) }
                for await _ in deleting {}
            }
        }
        phone.net.queue(.failure(.notConnectedToInternet), .status(200, Self.card), .status(202, Self.asked))
        #expect(await session.readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .needsJoin)
        #expect(phone.shared.card(siteId: "s1")?.latestBuildId == "b1")
        #expect(phone.account == Self.sarah)  // the delete is still on its way
        letGo.finish()
        await Self.until { phone.account == nil }
    }

    @Test func aSlowServiceHoldsASendForTwoSecondsOrTenWithoutABuild() async {
        let waits = Waits()
        let phone = Phone(Self.sarah)
        phone.net.during(Self.cardPath) { try? await Task.sleep(for: .seconds(1)) }
        let session = phone.session { waits.add($0) }
        #expect(await session.readyToSend(showing: .ready(signedInAs: "Sarah", personId: "sarah")) == .noBuild)
        #expect(waits.all == [.seconds(2), .seconds(10)])
    }

    final class Waits: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Duration] = []
        var all: [Duration] { lock.withLock { values } }
        func add(_ value: Duration) { lock.withLock { values.append(value) } }
    }

    // MARK: What the screen needs at once

    @Test func signingOutIsDoneOnThePhoneBeforeTheServiceAnswers() async {
        let phone = Phone(Self.sarah)
        let session = phone.session()
        phone.net.during("/api/sign-out") { try? await Task.sleep(for: .seconds(0.3)) }
        phone.net.queue(.status(204, ""))
        let telling = await session.startSigningOut()
        #expect(await session.access() == .join(apple: true))
        #expect(phone.asked.isEmpty && phone.own.endedTokens() == ["sarahs"])
        await telling?.value
        #expect(phone.asked == ["POST /api/sign-out sarahs"] && phone.own.endedTokens().isEmpty)
    }

    /// Apple gives the name once, so an answer that can't be used still leaves it behind.
    @Test func aNameIsKeptEvenWhenItsAnswerCannotBeUsed() async throws {
        let phone = Phone()
        let session = phone.session()
        await session.keepName("Sarah", appleUser: "a1")
        let kept = try #require(phone.own.unfinished(appleUser: "a1"))
        await session.keepName(nil, appleUser: "a1")
        #expect(phone.own.unfinished(appleUser: "a1") == kept)
        phone.net.queue(.failure(.networkConnectionLost))
        _ = await session.join(Self.proof(), deviceName: "iPhone")
        #expect(try body(phone.net.seen[0])["name"] == "Sarah")
        #expect(try body(phone.net.seen[0])["joinId"] == kept.joinId)
    }
}
