import Foundation

/// Decides whether a three-finger tap, shake or VoiceOver action opens the comment box.
/// Ignored while one of the kit's sheets is up (so the box is never in its own picture and never opens twice),
/// and within a second of the last trigger it took.
struct CaptureGuard: Sendable {
    static let wait: TimeInterval = 1

    private var sheetUp = false
    private var lastTaken: Date?

    init() {}

    var isSheetUp: Bool { sheetUp }

    /// True means capture now. Taking a trigger counts the comment box as up until `sheetClosed()`.
    mutating func take(at now: Date) -> Bool {
        if sheetUp { return false }
        if let lastTaken, now.timeIntervalSince(lastTaken) < Self.wait { return false }
        lastTaken = now
        sheetUp = true
        return true
    }

    /// Another kit sheet (the welcome card) is up.
    mutating func sheetOpened() { sheetUp = true }
    mutating func sheetClosed() { sheetUp = false }
}

#if canImport(UIKit)
import UIKit

/// A picture of the window as it is now, taken before the kit shows anything of its own.
@MainActor
enum CaptureWindow {
    /// The longest side of the picture, in pixels. Keeps it well under the service's 3 MB.
    static let longestSide: CGFloat = 2000
    /// R13: the service takes only JPEG.
    nonisolated static let quality: CGFloat = 0.8

    /// The picture, and where in the window it was taken from (below the status bar: see `KitGeometry.contentFrame`).
    struct Capture {
        let image: UIImage
        let frame: CGRect
    }

    static func capture(_ window: UIWindow) -> Capture? {
        let bounds = window.bounds
        // With the status bar hidden, what is under it is the app's own and stays in the picture.
        let statusBarShown = !(window.windowScene?.statusBarManager?.isStatusBarHidden ?? false)
        let frame = KitGeometry.contentFrame(of: bounds, topInset: statusBarShown ? window.safeAreaInsets.top : 0)
        let longest = max(frame.width, frame.height)
        guard longest > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.traitCollection.displayScale, longestSide / longest)
        format.opaque = true
        // The renderer's bounds pick out the frame; the whole window is drawn into it at its own place.
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        return Capture(image: image, frame: frame)
    }

    nonisolated static func jpeg(_ image: UIImage) -> Data? {
        image.jpegData(compressionQuality: quality)
    }
}
#endif
