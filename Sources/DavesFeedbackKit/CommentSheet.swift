#if canImport(UIKit)
import SwiftUI
import UIKit

/// How a Send went, as the box needs to know it.
enum SendOutcome: Sendable {
    /// Saved on the phone; the box closes and sending carries on behind.
    case sent
    /// No pass, or the service will not take it.
    case needsJoin
    /// No build to file the comment under.
    case noBuild
    /// It could not be written to the phone. The box stays open.
    case notSaved
}

/// The comment box: the picture to pin on, the words, Send and Cancel. The words stay put until it is sent.
struct CommentSheet: View {
    let image: UIImage
    /// Whether there is a pass, checked as the box opens.
    let hasPass: @Sendable () async -> Bool
    let send: (_ text: String, _ pin: KitComment.Pin?, _ includePicture: Bool) async -> SendOutcome
    let cancel: () -> Void

    private enum Note { case none, needsJoin, cantYet, notSaved }

    @State private var text = ""
    @State private var pin: KitComment.Pin?
    @State private var includePicture = true
    @State private var sending = false
    @State private var note = Note.none
    @FocusState private var typing: Bool
    @Environment(\.openURL) private var openURL

    private var canSend: Bool { !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch note {
                    case .none: EmptyView()
                    case .needsJoin: joinPrompt
                    case .cantYet: Text(KitWords.cantCommentYet).foregroundStyle(.secondary)
                    case .notSaved: Text(KitWords.couldntSave).foregroundStyle(.secondary)
                    }
                    TextField(KitWords.textPlaceholder, text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($typing)
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                    Toggle(KitWords.includePicture, isOn: $includePicture)
                    if includePicture {
                        Text(KitWords.pinHint).font(.footnote).foregroundStyle(.secondary)
                        picture
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(KitWords.boxTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Not mid-send: a cancelled comment must not go anyway.
                    Button(KitWords.cancel, action: cancel).disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button(KitWords.send) { Task { await sendNow() } }
                            .bold()
                            .disabled(!canSend)
                    }
                }
            }
        }
        .task {
            if await !hasPass() { note = .needsJoin }
        }
    }

    private var joinPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(KitWords.joinFirst)
            Button(KitWords.openDavesFeedback) { openDavesFeedback() }
                .buttonStyle(.borderedProminent)
        }
    }

    /// The screenshot. Tap to put the pin down; tap again to move it.
    private var picture: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { at in
                                guard geo.size.width > 0, geo.size.height > 0 else { return }
                                pin = KitComment.Pin(x: min(max(at.x / geo.size.width, 0), 1),
                                                     y: min(max(at.y / geo.size.height, 0), 1))
                            }
                        if let pin {
                            KitPinDot()
                                .position(x: pin.x * geo.size.width, y: pin.y * geo.size.height)
                                .accessibilityLabel(KitWords.pinLabel)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(KitWords.picture)
    }

    private func sendNow() async {
        guard canSend else { return }
        typing = false
        sending = true
        let outcome = await send(text, includePicture ? pin : nil, includePicture)
        sending = false
        switch outcome {
        case .sent: break  // the box is closing
        case .needsJoin: note = .needsJoin
        case .noBuild: note = .cantYet
        case .notSaved: note = .notSaved
        }
    }

    /// Dave's Feedback by its own link; if it isn't on the phone, its TestFlight page.
    private func openDavesFeedback() {
        guard let app = URL(string: "davesfeedback://") else { return }
        openURL(app) { opened in
            if !opened, let testFlight = KitConfig.davesFeedbackTestFlight { openURL(testFlight) }
        }
    }
}

/// The pin: iOS's system blue with a white ring, as in Dave's Feedback.
struct KitPinDot: View {
    var body: some View {
        Circle()
            .fill(.blue)
            .stroke(.white, lineWidth: 3)
            .frame(width: 24, height: 24)
            .shadow(radius: 2)
            .allowsHitTesting(false)
    }
}
#endif
