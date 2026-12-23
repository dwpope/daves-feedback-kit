import DavesFeedbackShared
import Foundation
import Testing
@testable import DavesFeedbackKit

struct KitClientTests {
    static func comment(id: String = UUID().uuidString.lowercased(), at seconds: Double = 0) -> KitComment {
        KitComment(id: id, siteId: "site1", buildId: "b1", appBuild: "124", text: "Too small",
                   pin: KitComment.Pin(x: 0.25, y: 0.5), device: KitComment.Device(model: "iPhone16,2", os: "19.0"),
                   createdAt: "2026-12-18T10:00:\(String(format: "%02d", Int(seconds)))Z")
    }

    @Test func sendsTheBearerPassAndTheCommentAsDavesFeedbackDoes() async throws {
        let net = StubNetwork()
        net.queue(.status(201, "{}"))
        let client = KitClient(session: net.session, pass: { "pass-1" })
        let c = Self.comment(id: "abc")
        try await client.sendComment(c)

        let r = try #require(net.seen.first)
        #expect(r.method == "PUT")
        #expect(r.path == "/api/comments/abc")
        #expect(r.headers["Authorization"] == "Bearer pass-1")
        #expect(r.headers["Content-Type"] == "application/json")
        let json = try #require(JSONSerialization.jsonObject(with: r.body) as? [String: Any])
        #expect(json["siteId"] as? String == "site1")
        #expect(json["buildId"] as? String == "b1")
        #expect(json["appBuild"] as? String == "124")
        #expect(json["text"] as? String == "Too small")
        #expect(json["createdAt"] as? String == c.createdAt)
        #expect((json["pin"] as? [String: Double]) == ["x": 0.25, "y": 0.5])
        #expect(json["element"] is NSNull)
        #expect(json["askText"] is NSNull)
        #expect((json["device"] as? [String: String]) == ["model": "iPhone16,2", "os": "19.0"])
        #expect(json["id"] == nil)
        #expect(json["kind"] as? String == "comment")
    }

    @Test func anIdeaIsSentAsKindIdea() async throws {
        let net = StubNetwork()
        net.queue(.status(201, "{}"))
        var c = Self.comment(id: "abc")
        c.kind = .idea
        try await KitClient(session: net.session, pass: { "p" }).sendComment(c)
        let json = try #require(JSONSerialization.jsonObject(with: net.seen[0].body) as? [String: Any])
        #expect(json["kind"] as? String == "idea")
    }

    @Test func aNilPinIsSentAsNull() async throws {
        let net = StubNetwork()
        net.queue(.status(201, "{}"))
        var c = Self.comment()
        c.pin = nil
        try await KitClient(session: net.session, pass: { "p" }).sendComment(c)
        let json = try #require(JSONSerialization.jsonObject(with: net.seen[0].body) as? [String: Any])
        #expect(json["pin"] is NSNull)
    }

    @Test func screenshotIsPutAsJPEG() async throws {
        let net = StubNetwork()
        net.queue(.status(204, ""))
        let client = KitClient(session: net.session, pass: { "pass-1" })
        try await client.sendScreenshot(id: "abc", jpeg: Data([0xFF, 0xD8, 0xFF, 1]))
        let r = try #require(net.seen.first)
        #expect(r.method == "PUT")
        #expect(r.path == "/api/comments/abc/screenshot")
        #expect(r.headers["Content-Type"] == "image/jpeg")
        #expect(r.headers["Authorization"] == "Bearer pass-1")
        #expect(r.body == Data([0xFF, 0xD8, 0xFF, 1]))
    }

    @Test func unauthorisedAndForbiddenMeanNeedsJoin() async {
        for status in [401, 403] {
            let net = StubNetwork()
            net.queue(.status(status, #"{"error":{"code":"pass_only","message":"x"}}"#))
            let client = KitClient(session: net.session, pass: { "old" })
            await #expect(throws: KitError.needsJoin) { try await client.sendComment(Self.comment()) }
        }
    }

    @Test func noPassMeansNeedsJoinWithoutAskingTheNetwork() async {
        let net = StubNetwork()
        let client = KitClient(session: net.session, pass: { nil })
        await #expect(throws: KitError.needsJoin) { try await client.sendComment(Self.comment()) }
        await #expect(throws: KitError.needsJoin) { _ = try await client.fetchCard(siteId: "s") }
        #expect(net.seen.isEmpty)
    }

    @Test func aDeletedCommentCountsAsSent() async throws {
        let net = StubNetwork()
        net.queue(.status(200, #"{"deleted":true}"#))
        try await KitClient(session: net.session, pass: { "p" }).sendComment(Self.comment())
    }

    @Test func serverAndBadRequestAreTold() async {
        let net = StubNetwork()
        net.queue(.status(400, "{}"), .status(503, "{}"), .failure(.notConnectedToInternet))
        let client = KitClient(session: net.session, pass: { "p" })
        await #expect(throws: KitError.rejected(status: 400)) { try await client.sendComment(Self.comment()) }
        await #expect(throws: KitError.server(status: 503)) { try await client.sendComment(Self.comment()) }
        await #expect(throws: KitError.offline) { try await client.sendComment(Self.comment()) }
    }

    @Test func fetchCardFillsTheSharedCard() async throws {
        let net = StubNetwork()
        net.queue(.status(200, """
        {"siteId":"s1","card":{"note":"Try the map","asks":["Clear?"],"updatedAt":"2026-12-18T09:00:00Z"},
         "latest":{"buildId":"b2","appBuild":"125","madeAt":"2026-12-17T09:00:00Z","expiresAt":"2027-03-17T09:00:00Z"},
         "currentBuildId":"b1"}
        """))
        let client = KitClient(session: net.session, pass: { "p" })
        let card = try #require(try await client.fetchCard(siteId: "s1"))
        #expect(card == SharedCard(note: "Try the map", asks: ["Clear?"], updatedAt: "2026-12-18T09:00:00Z",
                                   latestAppBuild: "125", latestBuildId: "b2", siteId: "s1"))
        #expect(net.seen[0].method == "GET")
        #expect(net.seen[0].path == "/api/apps/s1/card")
        #expect(net.seen[0].headers["Authorization"] == "Bearer p")
    }

    @Test func fetchCardFallsBackToCurrentBuildAndIsNilWithNeitherCardNorBuild() async throws {
        let net = StubNetwork()
        net.queue(
            .status(200, #"{"siteId":"s1","card":{"note":"n","asks":[],"updatedAt":"t"},"latest":null,"currentBuildId":"b1"}"#),
            .status(200, #"{"siteId":"s1","card":null,"latest":null,"currentBuildId":null}"#))
        let client = KitClient(session: net.session, pass: { "p" })
        let card = try #require(try await client.fetchCard(siteId: "s1"))
        #expect(card.latestBuildId == "b1")
        #expect(card.latestAppBuild == nil)
        #expect(try await client.fetchCard(siteId: "s1") == nil)
    }

    @Test func fetchCardWithNoCardButABuildGivesANoteLessCard() async throws {
        let net = StubNetwork()
        net.queue(
            .status(200, #"{"siteId":"s1","card":null,"latest":{"buildId":"b2","appBuild":"125","madeAt":"m","expiresAt":"e"},"currentBuildId":"b1"}"#),
            .status(200, #"{"siteId":"s1","card":null,"latest":null,"currentBuildId":"b1"}"#))
        let client = KitClient(session: net.session, pass: { "p" })
        #expect(try await client.fetchCard(siteId: "s1")
            == SharedCard(note: "", asks: [], updatedAt: "", latestAppBuild: "125", latestBuildId: "b2", siteId: "s1"))
        #expect(try await client.fetchCard(siteId: "s1")
            == SharedCard(note: "", asks: [], updatedAt: "", latestAppBuild: nil, latestBuildId: "b1", siteId: "s1"))
    }

    // MARK: Sign in with Apple

    static let appleJoin = AppleJoin(identityToken: "it", nonce: "n1", authorizationCode: "ac", name: "Sarah",
                                     deviceName: "iPhone", joinId: "j1")

    private static func json(_ data: Data) throws -> [String: String] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
    }

    @Test func joinPostsTheAppleSignInWithNoAuthorization() async throws {
        let net = StubNetwork()
        net.queue(.status(200, #"{"kind":"pass","token":"t1","person":{"id":"p1","name":"Sarah"},"siteId":"s1"}"#))
        // A pass on the phone must not travel with a join.
        let joined = try await KitClient(session: net.session, pass: { "shared" }).join(Self.appleJoin)
        #expect(joined == JoinedApp(token: "t1", person: .init(id: "p1", name: "Sarah"), siteId: "s1"))
        let r = try #require(net.seen.first)
        #expect(r.method == "POST")
        #expect(r.path == "/api/join/apple")
        #expect(r.headers["Authorization"] == nil)
        #expect(r.headers["Content-Type"] == "application/json")
        #expect(try Self.json(r.body) == ["identityToken": "it", "nonce": "n1", "authorizationCode": "ac",
                                          "name": "Sarah", "deviceName": "iPhone", "joinId": "j1"])
    }

    @Test func joinLeavesOutANilNameAndCode() async throws {
        let net = StubNetwork()
        net.queue(.status(200, #"{"kind":"pass","token":"t","person":{"id":"p","name":"S"},"siteId":"s"}"#))
        var body = Self.appleJoin
        body.name = nil
        body.authorizationCode = nil
        _ = try await KitClient(session: net.session, pass: { nil }).join(body)
        #expect(try Self.json(net.seen[0].body)
            == ["identityToken": "it", "nonce": "n1", "deviceName": "iPhone", "joinId": "j1"])
    }

    @Test func aSessionAnswerToJoinIsNotTaken() async {
        let net = StubNetwork()
        net.queue(.status(200, #"{"kind":"session","token":"t","person":{"id":"p","name":"S"},"siteId":"s"}"#))
        await #expect(throws: KitError.server(status: 200)) {
            _ = try await KitClient(session: net.session, pass: { nil }).join(Self.appleJoin)
        }
    }

    @Test func signOutPostsWithItsOwnToken() async throws {
        let net = StubNetwork()
        net.queue(.status(204, ""))
        try await KitClient(session: net.session, pass: { "shared" }).signOut(token: "own")
        let r = try #require(net.seen.first)
        #expect(r.method == "POST")
        #expect(r.path == "/api/sign-out")
        #expect(r.headers["Authorization"] == "Bearer own")
    }

    @Test func askingToDeleteWhileSignedIn() async throws {
        let net = StubNetwork()
        net.queue(.status(202, #"{"receipt":"r_1-A","deletesBy":"2027-01-06T10:00:00.000Z"}"#))
        let asked = try await KitClient(session: net.session, pass: { nil }).askToDelete(token: "own")
        #expect(asked == DeletionAsked(receipt: "r_1-A", deletesBy: "2027-01-06T10:00:00.000Z"))
        let r = try #require(net.seen.first)
        #expect(r.method == "POST")
        #expect(r.path == "/api/my/account/delete")
        #expect(r.headers["Authorization"] == "Bearer own")
    }

    @Test func askingToDeleteWithAFreshAppleSignIn() async throws {
        let net = StubNetwork()
        net.queue(.status(202, #"{"receipt":"r","deletesBy":"d"}"#))
        let asked = try await KitClient(session: net.session, pass: { "shared" }).askToDelete(identityToken: "it", nonce: "n1")
        #expect(asked == DeletionAsked(receipt: "r", deletesBy: "d"))
        let r = try #require(net.seen.first)
        #expect(r.method == "POST")
        #expect(r.path == "/api/account/delete/apple")
        #expect(r.headers["Authorization"] == nil)
        #expect(try Self.json(r.body) == ["identityToken": "it", "nonce": "n1"])
    }

    @Test func isDeletedAsksAboutTheReceipt() async throws {
        let net = StubNetwork()
        net.queue(.status(200, #"{"done":false}"#), .status(200, #"{"done":true}"#), .status(200, "nonsense"))
        let client = KitClient(session: net.session, pass: { "shared" })
        #expect(try await client.isDeleted(receipt: "r_1-A") == false)
        #expect(try await client.isDeleted(receipt: "r_1-A") == true)
        await #expect(throws: KitError.server(status: 200)) { _ = try await client.isDeleted(receipt: "r_1-A") }
        #expect(net.seen[0].method == "GET")
        #expect(net.seen[0].path == "/api/deletions/r_1-A")
        #expect(net.seen[0].headers["Authorization"] == nil)
    }

    @Test func commentsPicturesAndCardsCanGoWithTheirOwnToken() async throws {
        let net = StubNetwork()
        net.queue(.status(201, "{}"), .status(204, ""),
                  .status(200, #"{"siteId":"s1","card":null,"latest":null,"currentBuildId":"b1"}"#))
        let client = KitClient(session: net.session, pass: { "shared" })
        try await client.sendComment(Self.comment(id: "abc"), token: "own")
        try await client.sendScreenshot(id: "abc", jpeg: Data([1]), token: "own")
        #expect(try await client.fetchCard(siteId: "s1", token: "own")?.latestBuildId == "b1")
        #expect(net.seen.map(\.path) == ["/api/comments/abc", "/api/comments/abc/screenshot", "/api/apps/s1/card"])
        #expect(net.seen.allSatisfy { $0.headers["Authorization"] == "Bearer own" })
    }

    @Test func anEmptyTokenOfItsOwnNeverAsksTheNetwork() async {
        let net = StubNetwork()
        let client = KitClient(session: net.session, pass: { "shared" })
        await #expect(throws: KitError.needsJoin) { try await client.sendComment(Self.comment(), token: "") }
        await #expect(throws: KitError.needsJoin) { try await client.signOut(token: "") }
        #expect(net.seen.isEmpty)
    }

    @Test(arguments: [
        (403, "no_access", KitError.noAccess),
        (403, "blocked", KitError.blocked),
        (403, "pass_only", KitError.needsJoin),
        (401, "bad_token", KitError.needsJoin),
        (401, "blocked", KitError.needsJoin),
        (404, "no_account", KitError.noAccount),
        (404, "not_found", KitError.rejected(status: 404)),
        (429, "slow_down", KitError.server(status: 429)),
    ])
    func refusalsAreTold(status: Int, code: String, expected: KitError) async {
        let net = StubNetwork()
        net.queue(.status(status, #"{"error":{"code":"\#(code)","message":"x"}}"#))
        let client = KitClient(session: net.session, pass: { "p" })
        await #expect(throws: expected) { try await client.sendComment(Self.comment()) }
    }

    @Test func aForbiddenAnswerWithNoReadableCodeMeansNeedsJoin() async {
        let net = StubNetwork()
        net.queue(.status(403, "<html>"))
        await #expect(throws: KitError.needsJoin) {
            try await KitClient(session: net.session, pass: { "p" }).sendComment(Self.comment())
        }
    }
}
