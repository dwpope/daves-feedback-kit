import DavesFeedbackShared
import Testing
@testable import DavesFeedbackKit

struct WelcomeRuleTests {
    static func card(_ note: String = "Try the map", at updated: String = "t1") -> SharedCard {
        SharedCard(note: note, asks: [], updatedAt: updated, latestAppBuild: "125", latestBuildId: "b1", siteId: "s1")
    }

    @Test func firstLaunchWithACardShowsIt() {
        #expect(welcomeToShow(card: Self.card(), installedBuild: "124", seen: nil) == .full(Self.card()))
    }

    @Test func firstLaunchWithNoCardShowsTheHint() {
        #expect(welcomeToShow(card: nil, installedBuild: "124", seen: nil) == .hintOnly)
    }

    @Test func sameBuildAndSameCardShowsNothing() {
        let seen = SeenMark(cardUpdatedAt: "t1", appBuild: "124")
        #expect(welcomeToShow(card: Self.card(), installedBuild: "124", seen: seen) == nil)
        #expect(welcomeToShow(card: nil, installedBuild: "124", seen: SeenMark(cardUpdatedAt: nil, appBuild: "124")) == nil)
    }

    @Test func newCardTextShowsAgain() {
        let seen = SeenMark(cardUpdatedAt: "t1", appBuild: "124")
        let newer = Self.card("Now try the list", at: "t2")
        #expect(welcomeToShow(card: newer, installedBuild: "124", seen: seen) == .full(newer))
    }

    @Test func newBuildWithTheSameCardShowsAgain() {
        let seen = SeenMark(cardUpdatedAt: "t1", appBuild: "124")
        #expect(welcomeToShow(card: Self.card(), installedBuild: "125", seen: seen) == .full(Self.card()))
    }

    @Test func hintSeenThenCardArrivesShowsTheCard() {
        let seen = SeenMark(cardUpdatedAt: nil, appBuild: "124")
        #expect(welcomeToShow(card: Self.card(), installedBuild: "124", seen: seen) == .full(Self.card()))
    }

    @Test func aCardWithNoNoteCountsAsNoCardOnFirstLaunch() {
        for note in ["", "  \n\t "] {
            #expect(welcomeToShow(card: Self.card(note, at: ""), installedBuild: "124", seen: nil) == .hintOnly)
        }
    }

    @Test func aNoteLessCardStaysQuietOnceSeenThenShowsWhenItGainsANote() {
        let empty = Self.card("", at: "")
        let seen = SeenMark(cardUpdatedAt: empty.updatedAt, appBuild: "124")
        #expect(welcomeToShow(card: empty, installedBuild: "124", seen: seen) == nil)
        let real = Self.card("Welcome!", at: "2026-12-18T09:00:00Z")
        #expect(welcomeToShow(card: real, installedBuild: "124", seen: seen) == .full(real))
    }

    static func card(note: String, asks: [String]) -> SharedCard {
        SharedCard(note: note, asks: asks, updatedAt: "t1", latestAppBuild: "125", latestBuildId: "b1", siteId: "s1")
    }

    @Test func hintOnlyHasNoHeadingNoteOrTry() {
        #expect(welcomeText(for: .hintOnly) == WelcomeText(heading: nil, note: nil, tryThis: nil))
    }
    @Test func aCardWithAThingToTryIsWhatToTry() {
        let w = welcomeText(for: .full(Self.card(note: "  I changed the buzz. ", asks: ["Slouch on purpose.", "Second"])))
        #expect(w == WelcomeText(heading: "What to try", note: "I changed the buzz.", tryThis: "Slouch on purpose."))
    }
    @Test func aBlankFirstAskIsSkipped() {
        #expect(welcomeText(for: .full(Self.card(note: "n", asks: ["  ", "Try this"]))).tryThis == "Try this")
    }
    @Test func onlyBlankAsksIsWhatsNew() {
        #expect(welcomeText(for: .full(Self.card(note: "n", asks: [" "]))) == WelcomeText(heading: "What's new", note: "n", tryThis: nil))
    }
}
