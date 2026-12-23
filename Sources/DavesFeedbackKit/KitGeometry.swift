import CoreGraphics

/// The three-finger screen's picture arithmetic, apart from the views so it can be tested.
/// All rectangles are in window points.
enum KitGeometry {
    /// The part of the window the picture keeps: everything below the top safe-area inset. A capture of the
    /// window leaves the status bar out (it is drawn elsewhere), so that band would only be empty.
    /// The picture that is shown is the picture that is sent, so a pin on one is a pin on the other.
    static func contentFrame(of bounds: CGRect, topInset: CGFloat) -> CGRect {
        guard topInset > 0, topInset < bounds.height else { return bounds }
        return CGRect(x: bounds.minX, y: bounds.minY + topInset, width: bounds.width, height: bounds.height - topInset)
    }

    /// Where a picture of `size` sits when scaled to fit `rect`, centred.
    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return .zero }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }

    /// The scale (about its centre) and shift that put the fitted picture back exactly where it was taken from,
    /// so the screen's first frame looks just like the app.
    static func fullBleed(from fitted: CGRect, to source: CGRect) -> (scale: CGFloat, offset: CGSize) {
        guard fitted.width > 0, fitted.height > 0, source.width > 0, source.height > 0 else { return (1, .zero) }
        let scale = max(source.width / fitted.width, source.height / fitted.height)
        return (scale, CGSize(width: source.midX - fitted.midX, height: source.midY - fitted.midY))
    }

    /// The radius of the screen's own corners, in points; nil for a screen without a phone's curve (a Home button,
    /// an iPad). iOS has no public way to ask on every version the kit supports, but the largest safe-area inset
    /// tells the phone families apart. A phone it has never seen gets the curve of the nearest family.
    static func screenCorner(largestInset: CGFloat) -> CGFloat? {
        switch largestInset {
        case ..<40: nil
        case ..<47: 39
        case ..<59: 47
        case ..<62: 55
        default: 62
        }
    }

    /// The frame's corner: the screen's own, shrunk as much as the picture is.
    static func frameCorner(screenCorner: CGFloat?, fittedWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        guard let screenCorner, fittedWidth > 0, screenWidth > 0 else { return 18 }
        return screenCorner * fittedWidth / screenWidth
    }

    /// A tap on the picture as a share of its width and height, kept on the picture.
    static func pin(at point: CGPoint, in size: CGSize) -> KitComment.Pin? {
        guard size.width > 0, size.height > 0 else { return nil }
        return KitComment.Pin(x: min(max(point.x / size.width, 0), 1), y: min(max(point.y / size.height, 0), 1))
    }
}
