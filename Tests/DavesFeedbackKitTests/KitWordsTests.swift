import Testing
@testable import DavesFeedbackKit

struct KitWordsTests {
    @Test func commentBoxWords() {
        #expect(KitWords.send == "Send")
        #expect(KitWords.cantCommentYet == "I can't take comments on this app yet.")
        #expect(KitWords.couldntSave == "I couldn't save that. Please try again.")
        #expect(KitWords.textPlaceholder == "What's on your mind?")
        #expect(KitWords.pinLabel == "Your pin")
        #expect(KitWords.picture == "Picture of the screen")
    }

    @Test func joinWords() {
        #expect(KitWords.joinFirst == "Join in Dave's Feedback first, so I know who it's from.")
        #expect(KitWords.openDavesFeedback == "Open Dave's Feedback")
    }

    @Test func welcomeWords() {
        #expect(KitWords.hint == "Tap with three fingers on the screen to tell me what you think.")
        #expect(KitWords.ok == "OK")
        #expect(KitWords.whatToTry == "What to try")
        #expect(KitWords.whatsNew == "What's new")
    }

    @Test func threeFingerScreenWords() {
        #expect(KitWords.comment == "Comment")
        #expect(KitWords.ideaForFormat == "Idea for %@")
        #expect(KitWords.ideaFor("Aware") == "Idea for Aware")
        #expect(KitWords.thisApp == "this app")
        #expect(KitWords.pictureHint == "Tap the picture to comment")
        #expect(KitWords.pointHint == "Tap to point at something")
        #expect(KitWords.sent == "Sent, thanks")
        #expect(KitWords.close == "Close")
        #expect(KitWords.back == "Back")
    }

    @Test func ideasWords() {
        #expect(KitWords.ideas == "Ideas")
        #expect(KitWords.workingOn == "Working on")
        #expect(KitWords.done == "Done")
        #expect(KitWords.suggest == "Suggest something")
        #expect(KitWords.vote == "Vote")
        #expect(KitWords.voted == "Voted")
        #expect(KitWords.votes(0) == "0 votes" && KitWords.votes(1) == "1 vote" && KitWords.votes(12) == "12 votes")
        #expect(KitWords.ideasFailed == "I couldn't load the ideas. Check your connection and try again.")
        #expect(KitWords.tryAgain == "Try again")
        #expect(KitWords.voteFailed == "I couldn't save that vote. Please try again.")
    }

    @Test func voiceOverActionIsComment() {
        #expect(KitWords.commentAction == "Comment")
    }

    @Test func discardWords() {
        #expect(KitWords.discardQuestion(.comment) == "Discard this comment?")
        #expect(KitWords.discardQuestion(.idea) == "Discard this idea?")
        #expect(KitWords.discard(.comment) == "Discard comment")
        #expect(KitWords.discard(.idea) == "Discard idea")
        #expect(KitWords.notSentYet == "It hasn't been sent.")
        #expect(KitWords.keepWriting == "Keep writing")
    }
}
