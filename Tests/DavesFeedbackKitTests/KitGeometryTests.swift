import CoreGraphics
import Testing
@testable import DavesFeedbackKit

struct KitGeometryTests {
    // MARK: What the picture keeps

    @Test func thePictureStartsBelowTheStatusBar() {
        let bounds = CGRect(x: 0, y: 0, width: 393, height: 852)
        #expect(KitGeometry.contentFrame(of: bounds, topInset: 59) == CGRect(x: 0, y: 59, width: 393, height: 793))
    }

    @Test func withNoTopInsetTheWholeWindowIsKept() {
        // Landscape on an iPhone: the status bar is hidden.
        let bounds = CGRect(x: 0, y: 0, width: 852, height: 393)
        #expect(KitGeometry.contentFrame(of: bounds, topInset: 0) == bounds)
    }

    @Test func anInsetThatLeavesNothingKeepsTheWholeWindow() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(KitGeometry.contentFrame(of: bounds, topInset: 50) == bounds)
        #expect(KitGeometry.contentFrame(of: bounds, topInset: 80) == bounds)
        #expect(KitGeometry.contentFrame(of: bounds, topInset: -10) == bounds)
    }

    // MARK: Fitting and stepping back

    @Test func aPictureFitsCentredInItsSpace() {
        let fitted = KitGeometry.fit(CGSize(width: 100, height: 200), in: CGRect(x: 10, y: 20, width: 300, height: 300))
        #expect(fitted == CGRect(x: 85, y: 20, width: 150, height: 300))
    }

    @Test func nothingFitsInNoSpace() {
        #expect(KitGeometry.fit(CGSize(width: 100, height: 200), in: .zero) == .zero)
        #expect(KitGeometry.fit(.zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)) == .zero)
    }

    @Test func theFirstFrameCoversExactlyWhereThePictureWasTaken() {
        // A cropped capture (below a 59-point status bar) shown fitted in a smaller frame.
        let source = CGRect(x: 0, y: 59, width: 393, height: 793)
        let fitted = CGRect(x: 100, y: 120, width: 196.5, height: 396.5)
        let step = KitGeometry.fullBleed(from: fitted, to: source)
        #expect(abs(step.scale - 2) < 0.0001)
        // Scaled about its centre, then moved: its centre lands on the source's centre.
        #expect(abs((fitted.midX + step.offset.width) - source.midX) < 0.0001)
        #expect(abs((fitted.midY + step.offset.height) - source.midY) < 0.0001)
    }

    @Test func withNothingMeasuredThereIsNoStepBack() {
        let step = KitGeometry.fullBleed(from: .zero, to: CGRect(x: 0, y: 0, width: 393, height: 852))
        #expect(step.scale == 1 && step.offset == .zero)
    }

    // MARK: Pins

    @Test func aTapBecomesAPinAsAShareOfThePicture() {
        let pin = KitGeometry.pin(at: CGPoint(x: 50, y: 150), in: CGSize(width: 200, height: 300))
        #expect(pin == KitComment.Pin(x: 0.25, y: 0.5))
    }

    @Test func aTapAtTheEdgeStaysOnThePicture() {
        let pin = KitGeometry.pin(at: CGPoint(x: -4, y: 310), in: CGSize(width: 200, height: 300))
        #expect(pin == KitComment.Pin(x: 0, y: 1))
    }

    @Test func noPinOnAPictureWithNoSize() {
        #expect(KitGeometry.pin(at: CGPoint(x: 1, y: 1), in: .zero) == nil)
    }

    // MARK: Corners

    @Test func theScreensCurveIsReadFromItsLargestInset() {
        #expect(KitGeometry.screenCorner(largestInset: 20) == nil)  // a Home button
        #expect(KitGeometry.screenCorner(largestInset: 32) == nil)  // an iPad
        #expect(KitGeometry.screenCorner(largestInset: 44) == 39)
        #expect(KitGeometry.screenCorner(largestInset: 47) == 47)
        #expect(KitGeometry.screenCorner(largestInset: 59) == 55)
        #expect(KitGeometry.screenCorner(largestInset: 62) == 62)
        #expect(KitGeometry.screenCorner(largestInset: 68) == 62)
    }

    @Test func theFramesCornersShrinkWithThePicture() {
        #expect(KitGeometry.frameCorner(screenCorner: 62, fittedWidth: 200, screenWidth: 400) == 31)
        #expect(KitGeometry.frameCorner(screenCorner: nil, fittedWidth: 200, screenWidth: 400) == 18)
        #expect(KitGeometry.frameCorner(screenCorner: 62, fittedWidth: 0, screenWidth: 400) == 18)
        #expect(KitGeometry.frameCorner(screenCorner: 62, fittedWidth: 200, screenWidth: 0) == 18)
    }
}
