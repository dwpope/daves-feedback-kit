import Testing
@testable import DavesFeedbackKit

struct NoteLineTests {
    @Test func aNoteShowsAtOnceAndASecondSentReplacesIt() {
        var line = NoteLine()
        #expect(line.add(.sent) == .show(.sent))
        #expect(line.add(.sent) == .show(.sent))
        #expect(line.finished() == .none)
        #expect(line.add(.sent) == .show(.sent))
    }

    @Test func theDeletionNoteWaitsForTheWelcomeCard() {
        var line = NoteLine()
        #expect(line.sheet(up: true) == .none)
        #expect(line.add(.accountDeleted) == .none)
        #expect(line.sheet(up: false) == .show(.accountDeleted))
        #expect(line.finished() == .none && line.sheet(up: false) == .none)
    }

    @Test func theDeletionNoteWaitsForTheAppToBeActive() {
        var line = NoteLine()
        #expect(line.app(active: false) == .none)
        #expect(line.add(.accountDeleted) == .none)
        #expect(line.app(active: true) == .show(.accountDeleted))
    }

    /// Cut short, it is told at the next launch, and not twice in this one.
    @Test(arguments: [true, false])
    func aSheetOrLeavingTheAppHidesTheDeletionNoteForThisRun(bySheet: Bool) {
        var line = NoteLine()
        #expect(line.add(.accountDeleted) == .show(.accountDeleted))
        #expect((bySheet ? line.sheet(up: true) : line.app(active: false)) == .hide)
        #expect((bySheet ? line.sheet(up: false) : line.app(active: true)) == .none)
        #expect(line.add(.accountDeleted) == .none)
    }

    @Test func theDeletionIsToldOnceInARun() {
        var line = NoteLine()
        #expect(line.add(.accountDeleted) == .show(.accountDeleted))
        #expect(line.add(.accountDeleted) == .none)
        #expect(line.finished() == .none)
        #expect(line.add(.accountDeleted) == .none)
    }

    @Test func twoDifferentNotesTakeTurns() {
        var line = NoteLine()
        #expect(line.add(.sent) == .show(.sent))
        #expect(line.add(.accountDeleted) == .none)
        #expect(line.finished() == .show(.accountDeleted))
        #expect(line.add(.sent) == .none)
        #expect(line.finished() == .show(.sent))
        #expect(line.finished() == .none)
    }

    @Test func sentNeverWaitsForASheetNorIsHiddenByOne() {
        var line = NoteLine()
        _ = line.sheet(up: true)
        _ = line.add(.accountDeleted)
        #expect(line.add(.sent) == .show(.sent))
        #expect(line.sheet(up: true) == .none)
        #expect(line.finished() == .none)
        #expect(line.sheet(up: false) == .show(.accountDeleted))
    }

    @Test func theDeletionNoteStaysForFourSeconds() {
        #expect(NoteLine.Note.accountDeleted == .init(text: KitWords.accountDeleted, shownFor: .seconds(4)))
        #expect(NoteLine.Note.sent == .init(text: KitWords.sent, shownFor: .seconds(1.2)))
    }
}
