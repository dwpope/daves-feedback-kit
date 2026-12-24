import DavesFeedbackShared
import Foundation
import Testing
@testable import DavesFeedbackKit

/// Reading the backlog and voting: the client, and the session around it.
struct KitIdeasTests {
    typealias Phone = KitSessionTests.Phone
    static let sarah = KitAccess.ready(signedInAs: "Sarah", personId: "sarah")
    static let backlogPath = "/api/sites/s1/backlog"

    /// As the service writes one, with what the kit has no use for.
    static func idea(_ id: String, _ title: String = "Bigger text", votes: Int = 1, iVoted: Bool = false, group: String = "asked") -> String {
        #"{"id":"\#(id)","title":"\#(title)","group":"\#(group)","suggestedBy":{"id":"","name":""},"votes":\#(votes),"superVotes":0,"iVoted":\#(iVoted),"iSuperVoted":false,"commentCount":0,"createdAt":"2026-12-24T10:00:00.000Z","movedAt":null,"landedSite":null}"#
    }
    static func backlog(asked: [String] = [], working: [String] = [], done: [String] = []) -> String {
        #"{"scope":{"projectId":"p1","projectName":"Aware","siteId":null,"siteName":null},"asked":[\#(asked.joined(separator: ","))],"working":[\#(working.joined(separator: ","))],"done":[\#(done.joined(separator: ","))]}"#
    }

    @Test func readsTheBacklogWithTheSignInInUse() async throws {
        let phone = Phone(KitSessionTests.sarah, shared: "shared")
        phone.net.queue(.status(200, Self.backlog(asked: [Self.idea("i1", votes: 3, iVoted: true)], working: [Self.idea("i2")],
                                                  done: [Self.idea("i3")])))
        let ideas = try #require(await phone.session().ideas())
        #expect(ideas.asked == [KitIdea(id: "i1", title: "Bigger text", votes: 3, iVoted: true)])
        #expect(ideas.working.map(\.id) == ["i2"] && ideas.done.map(\.id) == ["i3"] && !ideas.isEmpty)
        #expect(phone.asked == ["GET \(Self.backlogPath) sarahs"])
    }

    @Test(arguments: [true, false])
    func theSharedPassReadsAndVotesToo(signInWithApple: Bool) async {
        let phone = Phone(shared: "shared", signInWithApple: signInWithApple)
        let session = phone.session()
        phone.net.queue(.status(200, Self.backlog()), .status(200, #"{"idea":\#(Self.idea("i1", votes: 2, iVoted: true))}"#))
        #expect(await session.ideas()?.isEmpty == true)
        #expect(await session.vote(true, idea: "i1", showing: .ready(signedInAs: nil)) == .saved(KitIdea(id: "i1", title: "Bigger text", votes: 2, iVoted: true)))
        #expect(phone.asked == ["GET \(Self.backlogPath) shared", "PUT /api/ideas/i1/vote shared"])
    }

    @Test func aVoteIsTakenBack() async {
        let phone = Phone(KitSessionTests.sarah)
        phone.net.queue(.status(200, #"{"idea":\#(Self.idea("i1"))}"#))
        #expect(await phone.session().vote(false, idea: "i1", showing: Self.sarah) == .saved(KitIdea(id: "i1", title: "Bigger text", votes: 1, iVoted: false)))
        #expect(phone.asked == ["DELETE /api/ideas/i1/vote sarahs"])
    }

    @Test(arguments: [(409, "votes_frozen"), (404, "not_found")])
    func aVoteOnAnIdeaThatHasMovedOrGoneSaysSo(status: Int, code: String) async {
        let phone = Phone(KitSessionTests.sarah)
        phone.net.queue(.status(status, KitSessionTests.error(code)))
        #expect(await phone.session().vote(true, idea: "i1", showing: Self.sarah) == .moved)
        #expect(phone.account == KitSessionTests.sarah)
    }

    /// The service without this change refuses every pass here with `pass_only`, which must not cost anyone their sign-in.
    @Test func anOlderServiceSignsNobodyOut() async {
        let phone = Phone(KitSessionTests.sarah)
        let session = phone.session()
        phone.net.queue(.status(403, KitSessionTests.error("pass_only")), .status(200, KitSessionTests.card),
                        .status(403, KitSessionTests.error("pass_only")), .status(200, KitSessionTests.card))
        #expect(await session.ideas() == nil)
        #expect(await session.vote(true, idea: "i1", showing: Self.sarah) == .failed)
        #expect(phone.account == KitSessionTests.sarah)
        #expect(await session.access() == .ready(signedInAs: "Sarah", personId: "sarah"))
        #expect(phone.asked.filter { $0.contains(KitSessionTests.cardPath) }.count == 2)
    }

    @Test func aSignInTheServiceHasEndedIsFoundOut() async {
        let phone = Phone(KitSessionTests.sarah)
        let session = phone.session()
        phone.net.queue(.status(401, KitSessionTests.error("unauthorised")), .status(401, KitSessionTests.error("unauthorised")))
        #expect(await session.ideas() == nil)
        #expect(await session.access() == .join(apple: true))
    }

    @Test func accessTakenAwayIsFoundOut() async {
        let phone = Phone(KitSessionTests.sarah)
        let session = phone.session()
        phone.net.queue(.status(403, KitSessionTests.error("no_access")), .status(403, KitSessionTests.error("no_access")))
        #expect(await session.vote(true, idea: "i1", showing: Self.sarah) == .failed)
        #expect(await session.access() == .refused)
    }

    @Test func offlineChangesNothing() async {
        let phone = Phone(KitSessionTests.sarah)
        let session = phone.session()
        phone.net.queue(.failure(.notConnectedToInternet), .failure(.notConnectedToInternet), .status(200, "not json"))
        #expect(await session.ideas() == nil)
        #expect(await session.vote(true, idea: "i1", showing: Self.sarah) == .failed)
        #expect(await session.ideas() == nil)
        #expect(phone.account == KitSessionTests.sarah && phone.net.seen.count == 3)
    }

    @Test func aVoteNeverGoesUnderAnotherSignInThanTheOneShown() async {
        let phone = Phone(KitSessionTests.tom)
        #expect(await phone.session().vote(true, idea: "i1", showing: Self.sarah) == .failed)
        #expect(phone.net.seen.isEmpty)
    }

    @Test func withNoSignInNothingIsAsked() async {
        let phone = Phone()
        #expect(await phone.session().ideas() == nil)
        #expect(await phone.session().vote(true, idea: "i1", showing: Self.sarah) == .failed)
        #expect(phone.net.seen.isEmpty)
    }
}
