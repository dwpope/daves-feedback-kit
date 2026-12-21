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
}
