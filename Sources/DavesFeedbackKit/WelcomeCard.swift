#if canImport(UIKit)
import SwiftUI

/// The first-launch card. Hint only: a big tapping mark over the three-finger line. With a card: what to try
/// (or what's new), then a quiet reminder of the gesture. The sheet is as tall as this content; if the content
/// is taller than the sheet can be (big text), the scrolling copy takes over.
struct WelcomeCard: View {
    let welcome: Welcome
    let done: () -> Void

    var body: some View {
        // The plain content first, so a measurement of this view is its real height; the scrolling copy only
        // wins when the plain one doesn't fit.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private var text: WelcomeText { welcomeText(for: welcome) }

    private var content: some View {
        VStack(spacing: 16) {
            if text.note == nil {
                VStack(spacing: 12) {
                    ThreeFingerMark(size: 84, animated: true)
                    Text(KitWords.hint)
                        .font(.body)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let heading = text.heading {
                        Text(heading).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    }
                    if let note = text.note { Text(note).font(.body) }
                    if let tryThis = text.tryThis { Text(tryThis).font(.body) }
                    Divider()
                    HStack(spacing: 10) {
                        ThreeFingerMark(size: 30, animated: false)
                        Text(KitWords.hint).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: done) {
                Text(KitWords.ok).bold().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(KitScreen.blue)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
    }
}
#endif
