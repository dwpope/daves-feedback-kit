import Testing
@testable import DavesFeedbackKit

struct KitWordsTests {
    @Test func commentBoxWords() {
        #expect(KitWords.boxTitle == "Tell me what you think")
        #expect(KitWords.send == "Send")
        #expect(KitWords.cancel == "Cancel")
        #expect(KitWords.includePicture == "Include picture")
        #expect(KitWords.cantCommentYet == "I can't take comments on this app yet.")
        #expect(KitWords.couldntSave == "I couldn't save that. Please try again.")
        #expect(KitWords.textPlaceholder == "What's on your mind?")
        #expect(KitWords.pinHint == "Tap the picture to point at something.")
        #expect(KitWords.pinLabel == "Your pin")
        #expect(KitWords.picture == "Picture of the screen")
    }

    @Test func joinWords() {
        #expect(KitWords.joinFirst == "Join in Dave's Feedback first, so I know who it's from.")
        #expect(KitWords.openDavesFeedback == "Open Dave's Feedback")
    }

    @Test func welcomeWords() {
        #expect(KitWords.hint == "Tap with three fingers on the screen to tell me what you think.")
        #expect(KitWords.gotIt == "Got it")
        #expect(KitWords.ok == "OK")
        #expect(KitWords.whatToTry == "What to try")
        #expect(KitWords.whatsNew == "What's new")
    }

    @Test func threeFingerScreenWords() {
        #expect(KitWords.comment == "Comment")
        #expect(KitWords.idea == "Idea")
        #expect(KitWords.ideaForFormat == "Idea for %@")
        #expect(KitWords.ideaFor("Aware") == "Idea for Aware")
        #expect(KitWords.pointHint == "Tap to point at something")
        #expect(KitWords.sent == "Sent, thanks")
        #expect(KitWords.close == "Close")
        #expect(KitWords.back == "Back")
    }

    @Test func voiceOverActionIsComment() {
        #expect(KitWords.commentAction == "Comment")
    }
}
