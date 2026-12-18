#if canImport(UIKit)
import SwiftUI

/// What's new and what to try, on the first launch of a build or after the card changes.
/// The hint-only card is just the three-finger line.
struct WelcomeCard: View {
    let welcome: Welcome
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .full(let card) = welcome {
                        Text(card.note.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.body)
                        let asks = card.asks.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        if !asks.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(asks.enumerated()), id: \.offset) { _, ask in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("•").accessibilityHidden(true)
                                        Text(ask)
                                    }
                                }
                            }
                        }
                    }
                    Text(KitWords.hint)
                        .font(.body)
                        .foregroundStyle(isFull ? .secondary : .primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(action: done) {
                Text(KitWords.gotIt).bold().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
    }

    private var isFull: Bool {
        if case .full = welcome { return true }
        return false
    }
}
#endif
