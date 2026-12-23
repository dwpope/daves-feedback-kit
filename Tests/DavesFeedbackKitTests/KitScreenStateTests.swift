import Testing
@testable import DavesFeedbackKit

struct KitScreenStateTests {
    @Test func startsChoosing() { #expect(KitScreenState().step == .choosing) }

    @Test func wordsAndPinSurviveBackAndForth() {
        var s = KitScreenState(); s.choose(.comment); s.text = "Too bright"; s.tap(at: .init(x: 0.2, y: 0.3)); s.back()
        #expect(s.step == .choosing && s.text == "Too bright" && s.pin == .init(x: 0.2, y: 0.3))
    }

    @Test func anIdeaHasNoPinAndATitle() {
        var s = KitScreenState(); s.choose(.idea); s.tap(at: .init(x: 0.5, y: 0.5))
        #expect(s.pin == nil && s.pinToSend == nil && s.title(appName: "Aware") == "Idea for Aware")
    }

    @Test func aPinSetOnACommentIsNotSentWithAnIdea() {
        var s = KitScreenState(); s.choose(.comment); s.tap(at: .init(x: 0.5, y: 0.5)); s.back(); s.choose(.idea)
        #expect(s.pinToSend == nil)
    }

    @Test func blankWordsCannotBeSentAndNothingClosesMidSend() {
        var s = KitScreenState(); s.choose(.comment); s.text = "  \n"
        #expect(!s.canSend)
        s.text = "Hi"; #expect(s.canSend)
        s.sending = true; #expect(!s.canSend && !s.canClose)
    }

    @Test func afterASendTheScreenStaysOffSoASecondTapSendsNothing() {
        var s = KitScreenState(); s.choose(.comment); s.text = "Hi"; s.sending = true
        s.sendFinished(.sent)
        #expect(s.sending && !s.canSend && !s.canClose)
    }

    @Test func aSendThatDidNotGoLetsTheGuestTryAgain() {
        for outcome in [SendOutcome.needsJoin, .noBuild, .notSaved] {
            var s = KitScreenState(); s.choose(.idea); s.text = "Dark mode"; s.sending = true
            s.sendFinished(outcome)
            #expect(!s.sending && s.canSend && s.canClose)
        }
    }

    @Test func choosingCannotSend() { var s = KitScreenState(); s.text = "Hi"; #expect(!s.canSend) }

    // MARK: Tapping the picture

    @Test func tappingThePictureWhileChoosingStartsACommentPinnedThere() {
        var s = KitScreenState(); s.tap(at: .init(x: 0.2, y: 0.3))
        #expect(s.step == .writing(.comment) && s.pinToSend == .init(x: 0.2, y: 0.3))
    }

    @Test func nothingMovesThePinMidSend() {
        var s = KitScreenState(); s.tap(at: .init(x: 0.2, y: 0.3)); s.sending = true; s.tap(at: .init(x: 0.9, y: 0.9))
        #expect(s.pin == .init(x: 0.2, y: 0.3))
    }

    // MARK: Leaving

    @Test func withNothingTypedItJustCloses() {
        var s = KitScreenState()
        #expect(s.leaving == .close)
        s.tap(at: .init(x: 0.5, y: 0.5)); s.text = " \n "
        #expect(s.leaving == .close)
    }

    @Test func typedWordsAreAskedAboutEvenAfterGoingBack() {
        var s = KitScreenState(); s.choose(.idea); s.text = "Dark mode"
        #expect(s.leaving == .ask && s.kind == .idea)
        s.back()
        #expect(s.leaving == .ask && s.kind == .idea)
        s.tap(at: .init(x: 0.5, y: 0.5))
        #expect(s.kind == .comment)
    }

    @Test func nothingLeavesMidSendOrOnceSent() {
        var s = KitScreenState(); s.choose(.comment); s.text = "Hi"; s.sending = true
        #expect(s.leaving == .stay)
        s.sendFinished(.sent)
        #expect(s.leaving == .stay)
    }
}
