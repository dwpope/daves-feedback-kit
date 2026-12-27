import Foundation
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

    // MARK: Without the Apple setting, as in kit 1.1

    @Test func withoutThePassItAsksThemToJoinInDavesFeedback() {
        var s = KitScreenState()
        #expect(s.panel == .waiting && !s.takesTaps && !s.dimsPicture)
        s.accessChanged(.join(apple: false))
        #expect(s.panel == .join(apple: false) && !s.takesTaps && s.dimsPicture && s.leaving == .close)
        s.accessChanged(.ready(signedInAs: nil))
        #expect(s.panel == .choosing && s.takesTaps && !s.dimsPicture && s.signedInAs == nil)
    }

    @Test func aSendWithNoPassSaysSoOverTheWordsUntilTheyJoin() {
        var s = KitScreenState(); s.accessChanged(.ready(signedInAs: nil)); s.choose(.comment); s.text = "Hi"
        s.sending = true; s.sendFinished(.needsJoin)
        #expect(s.panel == .writing && s.note == .needsJoin && s.canSend)
        s.accessChanged(.ready(signedInAs: nil))
        #expect(s.note == .none && s.text == "Hi")
    }

    @Test func aChangeCountsEvenMidSendWithoutTheSetting() {
        var s = KitScreenState(); s.accessChanged(.ready(signedInAs: nil)); s.choose(.comment); s.sending = true
        s.accessChanged(.join(apple: false))
        #expect(s.panel == .join(apple: false))
    }

    // MARK: Sign in with Apple

    private static let sarah = KitAccess.ready(signedInAs: "Sarah", personId: "sarah")

    private static func apple(_ access: KitAccess = sarah) -> KitScreenState {
        var s = KitScreenState(signInWithApple: true)
        s.accessChanged(access)
        return s
    }

    /// A pinned comment, and then the sign-in is gone.
    private static func writtenThenSignedOut() -> KitScreenState {
        var s = apple(); s.tap(at: .init(x: 0.2, y: 0.3)); s.text = "Too bright"
        s.accessChanged(.join(apple: true))
        return s
    }

    @Test func wordsPinAndStepSurviveJoining() {
        var s = Self.writtenThenSignedOut()
        #expect(s.panel == .join(apple: true) && !s.canSend && !s.takesTaps)
        #expect(s.askApple() != nil); #expect(s.startJoining() == true)
        #expect(s.panel == .join(apple: true))
        s.joinFinished(.joined, access: Self.sarah)
        #expect(s.panel == .writing && s.step == .writing(.comment) && s.canSend && s.work == nil)
        #expect(s.text == "Too bright" && s.pinToSend == .init(x: 0.2, y: 0.3))
    }

    @Test func joiningBeforeChoosingGoesToCommentAndIdea() {
        var s = Self.apple(.join(apple: true))
        #expect(s.startJoining() == true)
        s.joinFinished(.joined, access: Self.sarah)
        #expect(s.panel == .choosing && s.signedInAs == "Sarah" && s.takesTaps)
    }

    @Test(arguments: [(JoinResult.offline, KitWords.signInOffline), (.failed, KitWords.signInFailed)])
    func aFailedJoinSaysWhyAndKeepsTheWords(result: JoinResult, words: String) {
        var s = Self.writtenThenSignedOut()
        _ = s.startJoining(); s.joinFinished(result, access: .join(apple: true))
        #expect(s.problem == words && s.panel == .join(apple: true) && s.work == nil && s.text == "Too bright")
        #expect(s.askApple() != nil && s.problem == nil)
    }

    @Test func aJoinThatFailedButCountsAnywayIsAJoin() {
        var s = Self.apple(.join(apple: true))
        _ = s.startJoining(); s.joinFinished(.failed, access: Self.sarah)
        #expect(s.problem == nil && s.panel == .choosing)
    }

    @Test func aRefusedJoinShowsTheRefusedPanel() {
        var s = Self.apple(.join(apple: true))
        _ = s.startJoining(); s.joinFinished(.refused, access: .refused)
        #expect(s.panel == .refused && s.problem == nil && !s.takesTaps && s.leaving == .close)
    }

    @Test func nothingLeavesWhileApplesSheetIsUpButAJoinCanBeLeft() {
        var s = Self.apple(.join(apple: true))
        _ = s.askApple()
        #expect(s.leaving == .stay && !s.canClose && !s.takesTaps)
        _ = s.startJoining()
        #expect(s.leaving == .close && s.canClose)
        s.text = "Hi"
        #expect(s.leaving == .ask)
        var t = Self.apple()
        _ = t.startDeleting()
        #expect(t.leaving == .stay && !t.canClose)
        t.deleteFinished(.failed, access: Self.sarah)
        #expect(t.leaving == .close)
    }

    @Test func cancellingApplesSheetSaysNothing() {
        var s = Self.apple(.join(apple: true))
        _ = s.askApple(); s.appleAnswered(problem: nil)
        #expect(s.work == nil && s.problem == nil && s.canClose)
        _ = s.askApple(); s.appleAnswered(problem: KitWords.signInFailed)
        #expect(s.work == nil && s.problem == KitWords.signInFailed)
    }

    @Test func anotherAnswerFromAppleDoesNotDisturbAJoin() {
        var s = Self.apple(.join(apple: true))
        _ = s.startJoining(); s.appleAnswered(problem: KitWords.signInFailed)
        #expect(s.work == .joining && s.problem == nil)
        #expect(s.startJoining() == false)
    }

    @Test func anAskAppleNeverAnswersLetsGoAndNeverEndsALaterOne() throws {
        var s = Self.apple(.join(apple: true))
        let asked = s.askApple()
        let first = try #require(asked)
        #expect(s.askApple() == nil)
        s.stopWaitingForApple(first)
        #expect(s.work == nil && s.canClose)
        _ = s.askApple(); s.stopWaitingForApple(first)
        #expect(s.work == .askingApple)
    }

    /// The Apple button must stay the same button until its request is answered.
    @Test func nothingChangesThePanelWhileAppleIsAskedOrARequestRuns() {
        var s = Self.apple(.join(apple: true))
        _ = s.askApple(); s.accessChanged(Self.sarah)
        #expect(s.panel == .join(apple: true))
        _ = s.startJoining(); s.accessChanged(.refused)
        #expect(s.panel == .join(apple: true))
        var sending = Self.apple(); sending.choose(.comment); sending.sending = true
        sending.accessChanged(.join(apple: true))
        #expect(sending.panel == .writing)
    }

    @Test func joiningAndDeletingNeverHappenAtOnce() {
        var s = Self.apple()
        #expect(s.startDeleting() == true)
        #expect(!s.startJoining() && s.askApple() == nil && !s.takesTaps && !s.canChoose)
        s.tap(at: .init(x: 0.5, y: 0.5)); s.choose(.idea)
        #expect(s.step == .choosing && s.pin == nil)
        var t = Self.apple(.join(apple: true))
        _ = t.startJoining()
        #expect(t.startDeleting() == false)
    }

    // MARK: Refused

    @Test func aRefusedSendKeepsTheScreenOpenWithSendOff() {
        var s = Self.apple(); s.choose(.comment); s.text = "Hi"; s.sending = true
        s.sendFinished(.refused)
        #expect(!s.sending && !s.canSend && s.isRefused && s.panel == .writing && s.text == "Hi")
        #expect(!s.showsBack && !s.takesTaps && s.canClose && s.leaving == .ask)
    }

    @Test func refusedWhileWritingTurnsSendOffUntilTheAppIsOpenedAgain() {
        var s = Self.apple(); s.choose(.idea); s.text = "Dark mode"
        s.accessChanged(.refused)
        #expect(s.panel == .writing && s.isRefused && !s.canSend && s.text == "Dark mode")
        s.accessChanged(Self.sarah)
        #expect(s.canSend && s.showsBack)
    }

    @Test func aSendThatNeedsAJoinShowsApplesPanelAtOnce() {
        var s = Self.apple(); s.choose(.comment); s.text = "Hi"; s.sending = true
        s.sendFinished(.needsJoin, access: .join(apple: true))
        #expect(s.panel == .join(apple: true) && s.note == .none && s.text == "Hi" && !s.sending)
    }

    /// A sign-in that can't be read just now, say: Send must not simply seem to do nothing.
    @Test(arguments: [SendOutcome.needsJoin, .refused])
    func aSendThatStoppedThoughTheyAreSignedInSaysSo(outcome: SendOutcome) {
        var s = Self.apple(); s.choose(.comment); s.text = "Hi"; s.sending = true
        s.sendFinished(outcome, access: Self.sarah)
        #expect(s.panel == .writing && s.note == .notSaved && s.canSend)
    }

    // MARK: Whose words they are

    private static let shared = KitAccess.ready(signedInAs: nil)
    private static let tom = KitAccess.ready(signedInAs: "Tom", personId: "tom")

    private static func draft(as access: KitAccess) -> KitScreenState {
        var s = apple(access); s.tap(at: .init(x: 0.2, y: 0.3)); s.text = "Too bright"
        return s
    }

    private static func isHeldForAJoin(_ s: KitScreenState) -> Bool {
        s.panel == .join(apple: true) && !s.canSend && !s.takesTaps && !s.showsBack && s.tapHint == nil
            && s.text == "Too bright" && s.pinToSend == .init(x: 0.2, y: 0.3) && s.leaving == .ask
    }

    /// By a check in the background or a revoke, by a Send, by a refusal and the app coming back, and by way of nobody.
    @Test(arguments: [(sarah, shared), (sarah, tom), (shared, sarah),
                      (sarah, .ready(signedInAs: "Sarah", personId: "another sarah"))])
    func aDraftNeverPassesQuietlyToAnotherSignIn(writer: KitAccess, other: KitAccess) {
        var checked = Self.draft(as: writer); checked.accessChanged(other)
        #expect(Self.isHeldForAJoin(checked))
        var sent = Self.draft(as: writer); sent.sending = true; sent.sendFinished(.needsJoin, access: other)
        #expect(Self.isHeldForAJoin(sent) && sent.note == .none)
        var refused = Self.draft(as: writer); refused.accessChanged(.refused); refused.accessChanged(other)
        #expect(Self.isHeldForAJoin(refused))
        var signedOut = Self.draft(as: writer); signedOut.accessChanged(.join(apple: true)); signedOut.accessChanged(other)
        #expect(Self.isHeldForAJoin(signedOut))
        // Their own sign-in back again: theirs to send.
        checked.accessChanged(writer)
        #expect(checked.panel == .writing && checked.canSend)
    }

    @Test func aDraftLeftBehindAtSignOutIsHeldToo() {
        var s = Self.draft(as: Self.sarah); s.back(); s.accessChanged(Self.shared)
        #expect(s.panel == .join(apple: true) && s.text == "Too bright" && s.signedInAs == nil)
    }

    @Test func joiningFromTheScreenMakesTheWordsTheirs() {
        var s = Self.draft(as: Self.sarah); s.accessChanged(Self.shared)
        _ = s.askApple(); _ = s.startJoining(); s.joinFinished(.joined, access: Self.tom)
        #expect(s.panel == .writing && s.canSend && s.text == "Too bright")
        s.accessChanged(Self.shared)
        #expect(Self.isHeldForAJoin(s))
    }

    /// The new sign-in ended again before the screen heard, and the shared pass is in its place.
    @Test func aJoinThatLeavesNobodySignedInHereDoesNotHandOverTheWords() {
        for writer in [Self.sarah, .join(apple: true)] {
            var s = Self.draft(as: Self.sarah); s.accessChanged(writer); s.accessChanged(.join(apple: true))
            _ = s.startJoining(); s.joinFinished(.joined, access: .ready(signedInAs: nil))
            #expect(!s.canSend && Self.isHeldForAJoin(s))
        }
    }

    @Test func aJoinThatFailedLeavesTheWordsHeldAndSaysWhy() {
        for now in [Self.shared, Self.tom] {
            var s = Self.draft(as: Self.sarah); s.accessChanged(Self.shared)
            _ = s.startJoining(); s.joinFinished(.offline, access: now)
            #expect(Self.isHeldForAJoin(s) && s.problem == KitWords.signInOffline)
        }
    }

    @Test func withNoWordsThereIsNoDraftToHold() {
        var s = Self.apple(); s.choose(.comment); s.text = " \n"; s.accessChanged(Self.shared)
        #expect(s.panel == .writing && s.takesTaps)
        s.text = "Hi"
        #expect(s.canSend)
        s.text = ""; s.accessChanged(Self.sarah); s.text = "Hello"
        #expect(s.canSend)
    }

    /// Typed while refused, so under nobody's sign-in.
    @Test func wordsStartedWhileRefusedBelongToNobody() {
        var s = Self.apple(); s.choose(.comment); s.accessChanged(.refused); s.text = "Hi"; s.accessChanged(Self.shared)
        #expect(s.panel == .join(apple: true) && !s.canSend)
    }

    /// VoiceOver can't see that Apple's button has taken the place of the words.
    @Test func aDraftGivingWayToApplesPanelIsSaidAloud() {
        for now in [KitAccess.join(apple: true), Self.shared] {
            var s = Self.draft(as: Self.sarah)
            #expect(s.saidOverADraft == nil)
            s.accessChanged(now)
            #expect(s.saidOverADraft == KitWords.signInNote)
            _ = s.startJoining(); s.joinFinished(.offline, access: now)
            #expect(s.saidOverADraft == nil && s.problem != nil)
        }
        #expect(Self.apple(.join(apple: true)).saidOverADraft == nil)
        var refused = Self.draft(as: Self.sarah); refused.accessChanged(.refused)
        #expect(refused.saidOverADraft == nil)
        var off = KitScreenState(); off.accessChanged(.ready(signedInAs: nil)); off.choose(.comment); off.text = "Hi"
        off.accessChanged(.join(apple: false))
        #expect(off.saidOverADraft == nil)
    }

    // MARK: Signed in as, and deleting

    @Test func theCrossIsDimmedOnlyWhileADeletionIsAskedFor() {
        var s = Self.apple()
        #expect(!s.dimsClose)
        _ = s.startDeleting()
        #expect(s.dimsClose && !s.canClose)
        s.deleteFinished(.failed, access: Self.sarah)
        #expect(!s.dimsClose)
        var sending = Self.draft(as: Self.sarah); sending.sending = true
        #expect(!sending.dimsClose)
    }

    @Test func theNameShowsOnlyWhileChoosing() {
        var s = Self.apple()
        #expect(s.signedInAs == "Sarah")
        s.choose(.comment); #expect(s.signedInAs == nil)
        #expect(Self.apple(.ready(signedInAs: nil)).signedInAs == nil)
    }

    @Test func aDeletionAskedForStaysOnTheScreenAndClosesWithoutAsking() {
        var s = Self.apple(); s.choose(.comment); s.text = "Hi"; s.back()
        #expect(s.deletesWithOwnSignIn && s.startDeleting())
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        s.deleteFinished(.asked(by: date), access: .join(apple: true))
        #expect(s.panel == .deletionAsked(by: date) && s.leaving == .close && s.work == nil && !s.takesTaps && s.dimsPicture)
        s.accessChanged(.join(apple: true))
        #expect(s.panel == .deletionAsked(by: date))
    }

    @Test(arguments: [(DeleteResult.noAccount, KitWords.nothingToDelete), (.failed, KitWords.deleteFailed)])
    func aDeleteThatFailedSaysWhy(result: DeleteResult, words: String) {
        var s = Self.apple(); _ = s.startDeleting()
        s.deleteFinished(result, access: Self.sarah)
        #expect(s.problem == words && s.panel == .choosing && s.canChoose)
        s.accessChanged(Self.sarah)  // the same again, from coming back to the app
        #expect(s.problem == words)
        s.choose(.comment)
        #expect(s.problem == nil)
    }

    @Test func aFailedDeleteThatFoundTheSignInGoneSaysSoOnTheJoinPanel() {
        var s = Self.apple(); _ = s.startDeleting()
        s.deleteFinished(.failed, access: .join(apple: true))
        #expect(s.panel == .join(apple: true) && s.problem == KitWords.deleteFailed)
    }

    @Test func fromTheRefusedPanelAppleIsAskedFirst() {
        var s = Self.apple(.refused)
        #expect(!s.deletesWithOwnSignIn)
        #expect(s.askApple() != nil && s.startDeleting())
        s.deleteFinished(.noAccount, access: .refused)
        #expect(s.panel == .refused && s.problem == KitWords.nothingToDelete)
    }

    @Test func theTopBarSaysNothingAboutPointingWhenThePictureTakesNoTaps() {
        var s = Self.apple(); s.choose(.comment)
        #expect(s.tapHint == KitWords.pointHint)
        s.accessChanged(.join(apple: true))
        #expect(s.tapHint == nil && !s.showsBack)
        var idea = Self.apple(); idea.choose(.idea); idea.accessChanged(.join(apple: true))
        #expect(idea.title(appName: "Aware") == nil)
    }

    @Test func whileChoosingTheTopBarSaysThePictureCanBeTapped() {
        var s = Self.apple()
        #expect(s.panel == .choosing && s.takesTaps && s.tapHint == KitWords.pictureHint)
        s.tap(at: .init(x: 0.5, y: 0.5))
        #expect(s.step == .writing(.comment) && s.tapHint == KitWords.pointHint)
        s.back()
        #expect(s.tapHint == KitWords.pictureHint)
        s.openIdeas()
        #expect(s.tapHint == nil)
    }

    @Test(arguments: [KitAccess.join(apple: true), .refused])
    func thereIsNoHintWhenThePictureTakesNoTaps(access: KitAccess) {
        let s = Self.apple(access)
        #expect(!s.takesTaps && s.tapHint == nil)
        #expect(KitScreenState(signInWithApple: true).tapHint == nil)
    }
}
