import Testing
@testable import DavesFeedbackKit

struct NoteLineTests {
    @Test func aNoteShowsAtOnceAndASecondSentReplacesIt() {
        var line = NoteLine()
        #expect(line.add(.sent) == .sent)
        #expect(line.add(.sent) == .sent)
        #expect(line.finished() == nil)
    }

    @Test func theDeletionNoteWaitsForTheWelcomeCard() {
        var line = NoteLine()
        #expect(line.sheet(up: true) == nil)
        #expect(line.add(.accountDeleted) == nil)
        #expect(line.finished() == nil)
        #expect(line.sheet(up: false) == .accountDeleted)
        #expect(line.finished() == nil && line.sheet(up: false) == nil)
    }

    @Test func twoDifferentNotesTakeTurns() {
        var line = NoteLine()
        #expect(line.add(.accountDeleted) == .accountDeleted)
        #expect(line.add(.sent) == nil)
        #expect(line.finished() == .sent)
        #expect(line.finished() == nil)
        #expect(line.add(.sent) == .sent)
        #expect(line.add(.accountDeleted) == nil)
        #expect(line.finished() == .accountDeleted)
    }

    @Test func sentNeverWaitsForASheet() {
        var line = NoteLine()
        _ = line.sheet(up: true)
        _ = line.add(.accountDeleted)
        #expect(line.add(.sent) == .sent)
        #expect(line.finished() == nil)
        #expect(line.sheet(up: false) == .accountDeleted)
    }

    @Test func theDeletionNoteStaysForFourSeconds() {
        #expect(NoteLine.Note.accountDeleted == .init(text: KitWords.accountDeleted, shownFor: .seconds(4)))
        #expect(NoteLine.Note.sent == .init(text: KitWords.sent, shownFor: .seconds(1.2)))
    }
}
