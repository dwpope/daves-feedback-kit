import Foundation
import Testing
@testable import DavesFeedbackKit

/// The Ideas step of the three-finger screen.
struct KitIdeasStateTests {
    static let sarah = KitAccess.ready(signedInAs: "Sarah", personId: "sarah")
    static let tom = KitAccess.ready(signedInAs: "Tom", personId: "tom")
    static let list = KitIdeas(asked: [KitIdea(id: "i1", title: "Bigger text", votes: 2, iVoted: false),
                                       KitIdea(id: "i2", title: "Dark mode", votes: 5, iVoted: true)],
                               working: [KitIdea(id: "i3", title: "A widget", votes: 3, iVoted: false)], done: [])
    static let none = KitIdeas(asked: [], working: [], done: [])

    static func open() throws -> (state: KitScreenState, load: Int) {
        var s = KitScreenState(signInWithApple: true); s.accessChanged(sarah); s.openIdeas()
        return (s, try #require(s.ideasToLoad))
    }
    static func showing(_ ideas: KitIdeas = list) throws -> KitScreenState {
        var (s, load) = try open(); s.ideasLoaded(ideas, for: load)
        return s
    }

    static func vote(_ id: String, _ s: inout KitScreenState) throws -> KitScreenState.VoteTicket {
        let ticket = s.startVote(id)
        return try #require(ticket)
    }
    static func refuses(_ id: String, _ s: KitScreenState) -> Bool { var s = s; return s.startVote(id) == nil }

    @Test func openingIdeasLoadsThem() throws {
        var (s, load) = try Self.open()
        #expect(s.step == .ideas && s.panel == .ideas && s.ideas == .loading && s.title(appName: "Aware") == "Ideas")
        #expect(s.showsBack && !s.takesTaps && !s.canSend && !s.showsPointHint && s.leaving == .close)
        s.ideasLoaded(Self.list, for: load)
        #expect(s.ideas == .loaded(Self.list) && s.ideasToLoad == nil && s.step == .ideas)
    }

    @Test func thePictureStartsNoCommentThere() throws {
        var s = try Self.showing(); s.tap(at: .init(x: 0.5, y: 0.5))
        #expect(s.step == .ideas && s.pin == nil)
    }

    @Test func withNoIdeasYetItGoesStraightToWritingOne() throws {
        var s = try Self.showing(Self.none)
        #expect(s.step == .writing(.idea) && s.kind == .idea && s.title(appName: "Aware") == "Idea for Aware")
        s.back()
        #expect(s.step == .choosing)
    }

    @Test func suggestingGoesToWritingAndBackToTheList() throws {
        var s = try Self.showing(); s.suggest(); s.text = "Sounds"
        #expect(s.step == .writing(.idea) && s.canSend && s.leaving == .ask && s.kind == .idea)
        s.back()
        #expect(s.step == .ideas && s.ideas == .loaded(Self.list) && s.ideasToLoad == nil && s.text == "Sounds")
        s.back()
        #expect(s.step == .choosing && s.text == "Sounds")
    }

    @Test func couldNotLoadOffersAnotherTryAndSuggesting() throws {
        var (s, load) = try Self.open(); s.ideasLoaded(nil, for: load)
        #expect(s.ideas == .failed && s.ideasToLoad == nil)
        s.suggest(); s.back()
        #expect(s.step == .ideas && s.ideas == .failed)
        s.loadIdeasAgain()
        let again = try #require(s.ideasToLoad)
        #expect(s.ideas == .loading && again != load)
        s.ideasLoaded(Self.list, for: again)
        #expect(s.ideas == .loaded(Self.list))
    }

    @Test func anOldAnswerChangesNothing() throws {
        var (s, load) = try Self.open(); s.back(); s.ideasLoaded(Self.none, for: load)
        #expect(s.step == .choosing && s.ideasToLoad == nil)
        s.openIdeas(); s.ideasLoaded(Self.list, for: load)
        #expect(s.ideas == .loading && s.ideasToLoad != nil)
    }

    // MARK: Who is signed in

    @Test func somebodyElsesSignInLoadsTheListAgain() throws {
        var s = try Self.showing()
        let ticket = try Self.vote("i1", &s)
        s.accessChanged(Self.tom)
        #expect(s.ideas == .loading && s.ideasToLoad != nil && s.voting.isEmpty)
        s.voteFinished(.failed, ticket: ticket)
        #expect(s.problem == nil)
    }

    @Test func theSameSignInKeepsTheList() throws {
        var s = try Self.showing(); s.accessChanged(Self.sarah)
        #expect(s.ideas == .loaded(Self.list) && s.ideasToLoad == nil)
    }

    @Test func signedOutItAsksThemToJoinAndLoadsAfterwards() throws {
        var s = try Self.showing(); s.accessChanged(.join(apple: true))
        #expect(s.panel == .join(apple: true) && s.ideasToLoad == nil && s.title(appName: "Aware") == nil && !s.showsBack)
        let started = s.startJoining()
        #expect(started)
        s.joinFinished(.joined, access: Self.sarah)
        #expect(s.panel == .ideas && s.ideasToLoad != nil)
    }

    @Test func refusedItSaysSo() throws {
        var s = try Self.showing(); s.accessChanged(.refused)
        #expect(s.panel == .refused && !s.showsBack && s.ideasToLoad == nil)
    }

    // MARK: Voting

    @Test func aVoteShowsOnceTheServiceHasIt() throws {
        var s = try Self.showing()
        let ticket = try Self.vote("i1", &s)
        #expect(ticket.on && ticket.idea == "i1" && s.voting == ["i1"] && s.ideas == .loaded(Self.list))
        #expect(Self.refuses("i1", s))  // one at a time
        let other = try Self.vote("i2", &s)
        #expect(!other.on)  // theirs already, so it is taken back
        s.voteFinished(.saved(KitIdea(id: "i1", title: "Bigger text", votes: 4, iVoted: true)), ticket: ticket)
        guard case .loaded(let now) = s.ideas else { Issue.record("no list"); return }
        #expect(now.asked.map(\.votes) == [4, 5] && now.asked[0].iVoted && s.voting == ["i2"])
    }

    @Test func onlyOpenIdeasTakeVotes() throws {
        var s = try Self.showing()
        #expect(Self.refuses("i3", s) && Self.refuses("gone", s))
        s.suggest()
        #expect(Self.refuses("i1", s))
    }

    @Test func anIdeaDaveHasMovedLoadsTheListAgainWithoutHidingIt() throws {
        var s = try Self.showing()
        let ticket = try Self.vote("i1", &s)
        s.voteFinished(.moved, ticket: ticket)
        #expect(s.ideas == .loaded(Self.list) && s.ideasToLoad != nil && s.voting.isEmpty && s.problem == nil)
    }

    @Test func anIdeaMovedWhileTheyWriteLoadsTheListOnceTheyAreBack() throws {
        var s = try Self.showing()
        let ticket = try Self.vote("i1", &s)
        s.suggest(); s.voteFinished(.moved, ticket: ticket)
        #expect(s.ideasToLoad == nil)
        s.back()
        #expect(s.step == .ideas && s.ideasToLoad != nil)
    }

    @Test func aVoteThatDidNotGoSaysSoUntilTheNextOne() throws {
        var s = try Self.showing()
        let first = try Self.vote("i1", &s)
        s.voteFinished(.failed, ticket: first)
        #expect(s.problem == KitWords.voteFailed && s.ideas == .loaded(Self.list) && s.voting.isEmpty)
        _ = s.startVote("i1")
        #expect(s.problem == nil)
        let second = try Self.vote("i2", &s)
        s.voteFinished(.failed, ticket: second)
        s.back()
        #expect(s.problem == nil)
    }

    @Test func aVoteAnsweredWhileWritingStillCounts() throws {
        var s = try Self.showing()
        let ticket = try Self.vote("i1", &s)
        s.suggest()
        s.voteFinished(.saved(KitIdea(id: "i1", title: "Bigger text", votes: 3, iVoted: true)), ticket: ticket)
        s.back()
        guard case .loaded(let now) = s.ideas else { Issue.record("no list"); return }
        #expect(now.asked[0].iVoted)
    }
}
