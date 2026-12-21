#if canImport(UIKit)
import SwiftUI
import UIKit

/// The three-finger screen: the app's screen steps back into a framed picture, with Comment and Idea below it.
/// Comment points at something on the picture; Idea is a wish for the app. The picture always goes with it.
struct KitScreen: View {
    let image: UIImage
    let appName: String
    /// Whether there is a pass, checked as the screen opens.
    let hasPass: @Sendable () async -> Bool
    let send: (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?) async -> SendOutcome
    let close: () -> Void
    /// Reduce Motion: the screen just appears, already framed (no shrink).
    let startsFramed: Bool

    private enum Note { case none, needsJoin, cantYet, notSaved }

    @State private var state = KitScreenState()
    /// Nil until the pass has been checked.
    @State private var joined: Bool?
    @State private var note = Note.none
    @FocusState private var typing: Bool
    /// Shown once the screen's size is known; until then the app itself shows through, unchanged.
    @State private var ready: Bool
    /// False: the picture covers the screen exactly as the app looked. True: stepped back into its frame.
    @State private var framed: Bool
    /// Where the picture may go, and the whole screen, both in window points.
    @State private var area = CGRect.zero
    @State private var screen = CGRect.zero
    @Environment(\.openURL) private var openURL

    private static let backdrop = Color(red: 0.063, green: 0.067, blue: 0.078)
    private static let raised = Color(red: 0.165, green: 0.173, blue: 0.192)
    private static let panel = Color(red: 0.11, green: 0.114, blue: 0.129)
    /// iOS's system blue, not the app's accent colour: white words on it always read clearly.
    static let blue = Color(uiColor: .systemBlue)

    init(image: UIImage, appName: String, hasPass: @escaping @Sendable () async -> Bool,
         send: @escaping (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?) async -> SendOutcome,
         close: @escaping () -> Void, startsFramed: Bool) {
        self.image = image
        self.appName = appName
        self.hasPass = hasPass
        self.send = send
        self.close = close
        self.startsFramed = startsFramed
        _ready = State(initialValue: startsFramed)
        _framed = State(initialValue: startsFramed)
    }

    var body: some View {
        VStack(spacing: 12) {
            topBar
                .opacity(framed ? 1 : 0)
                .allowsHitTesting(framed)
                .accessibilityHidden(!framed)
            picture
                .scaleEffect(framed ? 1 : fullBleed.scale)
                .offset(framed ? .zero : fullBleed.offset)
                .opacity(ready ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0; stepBack() }
                .padding(.horizontal, 16)
                .zIndex(1)
            controls
                .opacity(framed ? 1 : 0)
                .offset(y: framed ? 0 : 24)
                .allowsHitTesting(framed)
                .accessibilityHidden(!framed)
                .zIndex(2)
        }
        .padding(.top, 8)
        .background {
            Self.backdrop
                .ignoresSafeArea()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screen = $0; stepBack() }
                .opacity(ready ? 1 : 0)
        }
        .tint(Self.blue)
        .environment(\.colorScheme, .dark)
        .task {
            await checkPass()
        }
        .task {
            // Back from joining in Dave's Feedback: the pass is there now. (A notification, not scenePhase,
            // which a hosting controller outside a SwiftUI scene doesn't reliably update.)
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                await checkPass()
            }
        }
        .onChange(of: state.step) { _, step in
            // Straight to writing: the keyboard comes up and the writing area rises.
            if case .writing = step { typing = true }
        }
    }

    // MARK: Stepping back

    /// The scale and shift that make the fitted picture cover the whole screen, as the app looked.
    private var fullBleed: (scale: CGFloat, offset: CGSize) {
        let fitted = Self.fit(image.size, in: area)
        guard fitted.width > 0, fitted.height > 0, screen.width > 0 else { return (1, .zero) }
        let scale = max(screen.width / fitted.width, screen.height / fitted.height)
        return (scale, CGSize(width: screen.midX - fitted.midX, height: screen.midY - fitted.midY))
    }

    /// Where a picture of `size` sits when scaled to fit `rect`, centred.
    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return .zero }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }

    /// Once both sizes are known: one frame of the full-screen picture (it looks just like the app), then the shrink.
    private func stepBack() {
        guard !ready, area.width > 0, screen.width > 0 else { return }
        ready = true
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.35)) { framed = true }
        }
    }

    private func checkPass() async {
        let has = await hasPass()
        joined = has
        if has, note == .needsJoin { note = .none }
    }

    // MARK: Top bar

    /// Choosing, or not joined: ✕ on the left. Writing: ‹ on the left and ✕ still on the right.
    private var topBar: some View {
        let writing = joined != false && state.step != .choosing
        return HStack(spacing: 8) {
            if writing {
                roundButton("chevron.left", label: KitWords.back) {
                    typing = false
                    note = .none
                    state.back()
                }
                .disabled(state.sending)
            } else {
                closeButton
            }
            Spacer(minLength: 0)
            if let title = state.title(appName: appName) {
                Text(title).font(.headline).lineLimit(1).foregroundStyle(.white)
            } else if state.step == .writing(.comment) {
                Text(KitWords.pointHint).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if writing {
                closeButton
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
    }

    /// Not mid-send: a cancelled comment must never go anyway.
    private var closeButton: some View {
        roundButton("xmark", label: KitWords.close, action: close)
            .disabled(!state.canClose)
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Self.raised, in: Circle())
        }
        .accessibilityLabel(label)
    }

    // MARK: The picture

    /// The screenshot. While writing a comment, tap to put the pin down; tap again to move it.
    private var picture: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: framed ? 18 : 0))
            .overlay {
                RoundedRectangle(cornerRadius: framed ? 18 : 0)
                    .stroke(Color.white.opacity(framed ? 0.3 : 0), lineWidth: 1.5)
            }
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if state.step == .writing(.comment) {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { at in
                                    guard geo.size.width > 0, geo.size.height > 0 else { return }
                                    state.tap(at: KitComment.Pin(x: min(max(at.x / geo.size.width, 0), 1),
                                                                 y: min(max(at.y / geo.size.height, 0), 1)))
                                }
                        }
                        if let pin = state.pinToSend {
                            KitPinDot()
                                .position(x: pin.x * geo.size.width, y: pin.y * geo.size.height)
                                .accessibilityLabel(KitWords.pinLabel)
                        }
                    }
                }
            }
            .shadow(color: .black.opacity(framed ? 0.5 : 0), radius: 20, y: 12)
            .opacity(joined == false && framed ? 0.55 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(KitWords.picture)
    }

    // MARK: Below the picture

    @ViewBuilder
    private var controls: some View {
        switch (joined, state.step) {
        case (false, _):
            panel { joinPrompt }
        case (_, .choosing):
            choices
                .opacity(joined == nil ? 0 : 1)
                .disabled(joined == nil)
                .accessibilityHidden(joined == nil)
                .padding(.bottom, 12)
        case (_, .writing):
            panel { compose }
        }
    }

    private var choices: some View {
        HStack(spacing: 28) {
            choice(KitWords.comment, symbol: "bubble.left.fill", prominent: true) { start(.comment) }
            choice(KitWords.idea, symbol: "lightbulb.fill", prominent: false) { start(.idea) }
        }
        .frame(maxWidth: .infinity)
    }

    private func choice(_ title: String, symbol: String, prominent: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(prominent ? Self.blue : Self.raised, in: Circle())
                    .accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }

    private func start(_ kind: KitComment.Kind) {
        note = .none
        state.choose(kind)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The panel's colour runs on under the home indicator; its contents stay clear of it.
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                    .fill(Self.panel)
                    .ignoresSafeArea(.container, edges: .bottom)
            }
    }

    @ViewBuilder
    private var compose: some View {
        switch note {
        case .none: EmptyView()
        case .needsJoin: joinPrompt
        case .cantYet: Text(KitWords.cantCommentYet).foregroundStyle(.secondary)
        case .notSaved: Text(KitWords.couldntSave).foregroundStyle(.secondary)
        }
        TextField(KitWords.textPlaceholder, text: $state.text, axis: .vertical)
            .lineLimit(2...6)
            .focused($typing)
            .padding(12)
            .background(Self.raised, in: RoundedRectangle(cornerRadius: 12))
        HStack {
            Spacer()
            if state.sending {
                ProgressView().frame(height: 36)
            } else {
                Button(KitWords.send) { Task { await sendNow() } }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .bold()
                    .disabled(!state.canSend)
            }
        }
    }

    private var joinPrompt: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(KitWords.joinFirst).foregroundStyle(.white)
            Button(KitWords.openDavesFeedback) { openDavesFeedback() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Sending

    private func sendNow() async {
        guard state.canSend, case .writing(let kind) = state.step else { return }
        typing = false
        state.sending = true
        let outcome = await send(kind, state.text, state.pinToSend)
        state.sendFinished(outcome)
        switch outcome {
        case .sent: break  // the screen is closing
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
