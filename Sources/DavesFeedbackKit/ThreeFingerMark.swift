#if canImport(UIKit)
import SwiftUI

/// Three fingertips tapping, drawn from circles (no assets). Drawn on the mockup's 84 x 56 grid.
/// Hidden from VoiceOver; the words beside it say it all. Still when Reduce Motion is on.
struct ThreeFingerMark: View {
    var size: CGFloat
    var animated: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tapped = false

    private static let points = [CGPoint(x: 16, y: 36), CGPoint(x: 42, y: 20), CGPoint(x: 68, y: 36)]

    var body: some View {
        let scale = size / 84
        let pulses = animated && !reduceMotion
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let p = Self.points[i]
                Circle()
                    .stroke(animated ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: animated ? 2 * scale : 3 * scale)
                    .frame(width: 24 * scale, height: 24 * scale)
                    .scaleEffect(pulses ? (tapped ? 1.5 : 0.7) : 1)
                    // The large mark under Reduce Motion keeps its dots and hides the rings, as the mockup does.
                    .opacity(animated ? (pulses ? (tapped ? 0 : 0.9) : 0) : 1)
                    .position(x: p.x * scale, y: p.y * scale)
                Circle()
                    .fill(animated ? Color.accentColor : Color.secondary)
                    .frame(width: 18 * scale, height: 18 * scale)
                    .position(x: p.x * scale, y: p.y * scale)
            }
        }
        .frame(width: size, height: 56 * scale)
        .onAppear {
            guard pulses else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { tapped = true }
        }
        .accessibilityHidden(true)
    }
}
#endif
