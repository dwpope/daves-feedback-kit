import Foundation

/// Decides whether a three-finger tap, shake or VoiceOver action opens the comment box.
/// Ignored while one of the kit's sheets is up (so the box is never in its own picture and never opens twice),
/// and within a second of the last trigger it took.
public struct CaptureGuard: Sendable {
    public static let wait: TimeInterval = 1

    private var sheetUp = false
    private var lastTaken: Date?

    public init() {}

    public var isSheetUp: Bool { sheetUp }

    /// True means capture now. Taking a trigger counts the comment box as up until `sheetClosed()`.
    public mutating func take(at now: Date) -> Bool {
        if sheetUp { return false }
        if let lastTaken, now.timeIntervalSince(lastTaken) < Self.wait { return false }
        lastTaken = now
        sheetUp = true
        return true
    }

    /// Another kit sheet (the welcome card) is up.
    public mutating func sheetOpened() { sheetUp = true }
    public mutating func sheetClosed() { sheetUp = false }
}

#if canImport(UIKit)
import UIKit

/// A picture of the window as it is now, taken before the kit shows anything of its own.
@MainActor
enum CaptureWindow {
    /// The longest side of the picture, in pixels. Keeps it well under the service's 3 MB.
    static let longestSide: CGFloat = 2000
    /// R13: the service takes only JPEG.
    static let quality: CGFloat = 0.8

    static func capture(_ window: UIWindow) -> UIImage? {
        let bounds = window.bounds
        let longest = max(bounds.width, bounds.height)
        guard longest > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.traitCollection.displayScale, longestSide / longest)
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
    }

    static func jpeg(_ image: UIImage) -> Data? {
        image.jpegData(compressionQuality: quality)
    }
}
#endif
