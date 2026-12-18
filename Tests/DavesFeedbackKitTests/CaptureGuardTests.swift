import Foundation
import Testing
@testable import DavesFeedbackKit

struct CaptureGuardTests {
    let start = Date(timeIntervalSince1970: 1_000)

    func take(_ guardian: inout CaptureGuard, _ at: Date) -> Bool { guardian.take(at: at) }

    @Test func firstTriggerIsTaken() {
        var guardian = CaptureGuard()
        #expect(take(&guardian, start) == true)
    }

    @Test func aSecondTriggerWithinOneSecondIsIgnored() {
        var guardian = CaptureGuard()
        #expect(take(&guardian, start) == true)
        guardian.sheetClosed()
        #expect(take(&guardian, start.addingTimeInterval(0.5)) == false)
        #expect(take(&guardian, start.addingTimeInterval(0.99)) == false)
    }

    @Test func aTriggerAfterOneSecondIsTaken() {
        var guardian = CaptureGuard()
        #expect(take(&guardian, start) == true)
        guardian.sheetClosed()
        #expect(take(&guardian, start.addingTimeInterval(1.0)) == true)
    }

    @Test func aTriggerWhileTheBoxIsUpIsIgnored() {
        var guardian = CaptureGuard()
        #expect(take(&guardian, start) == true)
        // The box is still up, long after the tap: a tap or shake inside it must not make a second box.
        #expect(take(&guardian, start.addingTimeInterval(30)) == false)
        guardian.sheetClosed()
        #expect(!guardian.isSheetUp)
        #expect(take(&guardian, start.addingTimeInterval(31)) == true)
    }

    @Test func aTriggerWhileAnotherSheetIsUpIsIgnored() {
        var guardian = CaptureGuard()
        guardian.sheetOpened()  // the welcome card
        #expect(guardian.isSheetUp)
        #expect(take(&guardian, start) == false)
        guardian.sheetClosed()
        #expect(take(&guardian, start.addingTimeInterval(0.1)) == true)
    }

    @Test func ignoredTriggersDoNotPushTheWaitBack() {
        var guardian = CaptureGuard()
        #expect(take(&guardian, start) == true)
        guardian.sheetClosed()
        #expect(take(&guardian, start.addingTimeInterval(0.9)) == false)
        #expect(take(&guardian, start.addingTimeInterval(1.1)) == true)
    }
}
