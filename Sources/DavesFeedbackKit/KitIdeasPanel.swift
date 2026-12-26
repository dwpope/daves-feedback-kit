#if canImport(UIKit)
import SwiftUI

/// Ideas, under the picture: what Dave may build, is building and has built. Suggest something stays in view below them.
struct KitIdeasPanel: View {
    let ideas: KitScreenState.IdeasList
    /// The ideas whose vote is on its way.
    let voting: Set<String>
    let problem: String?
    /// How tall the list may be, which leaves the picture its place.
    let listHeight: CGFloat
    let vote: (String) -> Void
    let tryAgain: () -> Void
    let suggest: () -> Void

    private static let fade: CGFloat = 16

    var body: some View {
        switch ideas {
        case .loading:
            ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 88)
        case .failed:
            FitOrScroll(limit: listHeight) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(KitWords.ideasFailed).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Button(action: tryAgain) {
                        Text(KitWords.tryAgain).frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            suggestButton
        case .loaded(let list):
            FitOrScroll(limit: listHeight) {
                VStack(alignment: .leading, spacing: 14) {
                    // The screen is already called Ideas.
                    if !list.asked.isEmpty { rows(list.asked, open: true) }
                    group(KitWords.workingOn, list.working)
                    group(KitWords.done, list.done)
                }
                .padding(.bottom, Self.fade)
            }
            // It fades out at the bottom, so a list cut off there reads as one that carries on.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
            .scrollIndicatorsFlash(onAppear: true)
            if let problem {
                Text(problem).font(.subheadline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            suggestButton
        }
    }

    private var suggestButton: some View {
        Button(action: suggest) {
            Text(KitWords.suggest).bold().multilineTextAlignment(.center).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    @ViewBuilder
    private func group(_ title: String, _ ideas: [KitIdea]) -> some View {
        if !ideas.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .accessibilityAddTraits(.isHeader)
                rows(ideas, open: false)
            }
        }
    }

    private func rows(_ ideas: [KitIdea], open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(ideas) { idea in
                HStack(alignment: .top, spacing: 10) {
                    if open { voteButton(idea) } else { count(idea) }
                    Text(idea.title)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func voteButton(_ idea: KitIdea) -> some View {
        Button { vote(idea.id) } label: {
            VStack(spacing: 0) {
                Image(systemName: idea.iVoted ? "arrowshape.up.fill" : "arrowshape.up").imageScale(.large)
                Text(idea.votes, format: .number).font(.subheadline.monospacedDigit())
            }
            .foregroundStyle(idea.iVoted ? KitScreen.blue : .white.opacity(0.85))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(voting.contains(idea.id) ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(voting.contains(idea.id))
        // Which idea, too: the button is read before the words beside it.
        .accessibilityLabel("\(idea.iVoted ? KitWords.voted : KitWords.vote), \(idea.title)")
        .accessibilityValue(KitWords.votes(idea.votes))
    }

    private func count(_ idea: KitIdea) -> some View {
        Text(idea.votes, format: .number)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(KitWords.votes(idea.votes))
    }
}
#endif
