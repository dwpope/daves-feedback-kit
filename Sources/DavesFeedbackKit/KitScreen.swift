#if canImport(UIKit)
import SwiftUI
import UIKit

/// The three-finger screen: the app's screen steps back into a framed picture, with Comment and Idea below it.
/// Comment points at something on the picture; Idea is a wish for the app. The picture always goes with it.
struct KitScreen: View {
    let image: UIImage
    /// Where in the window the picture was taken from, so its first frame sits exactly there.
    let takenFrom: CGRect
    let appName: String
    /// Whether there is a pass, checked as the screen opens.
    let hasPass: @Sendable () async -> Bool
    let send: (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?) async -> SendOutcome
    let close: () -> Void
    /// The screen's own corner radius, if it has a curve.
    let screenCorner: CGFloat?
    /// The picture's own colours, tiny, for behind it.
    let glow: UIImage?
    /// Three-finger taps made while this is open.
    let leaveRequests: LeaveRequests
    /// Reduce Motion: the screen just appears, already framed (no shrink).
    let startsFramed: Bool

    private enum Note { case none, needsJoin, cantYet, notSaved }

    @State private var state = KitScreenState()
    /// Nil until the pass has been checked.
    @State private var joined: Bool?
    @State private var note = Note.none
    /// "Discard this comment?" is up.
    @State private var asking = false
    /// The shrink into the frame has finished; until then nothing leaves and no pin drops.
    @State private var opened = false
    /// The whole screen's size when it opened, and now (it changes on rotation).
    @State private var openingSize: CGSize?
    @State private var size = CGSize.zero
    /// On the way out: the picture is growing back into the app.
    @State private var leaving = false
    /// The picture covers the app again: the backdrop goes first, so the last fade never dims the app.
    @State private var grownBack = false
    @FocusState private var typing: Bool
    /// Shown once the screen's size is known; until then the app itself shows through, unchanged.
    @State private var ready: Bool
    /// False: the picture covers the screen exactly as the app looked. True: stepped back into its frame.
    @State private var framed: Bool
    /// Where the picture may go, in window points.
    @State private var area = CGRect.zero
    @Environment(\.openURL) private var openURL
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Short screens (an iPhone on its side): the picture on the leading side, everything else beside it,
    /// so the picture, the top bar and Send all stay in view with the keyboard up.
    private var sideBySide: Bool { verticalSizeClass == .compact }

    private static let backdrop = Color(red: KitGlow.backdrop.red, green: KitGlow.backdrop.green, blue: KitGlow.backdrop.blue)
    private static let raised = Color(red: 0.165, green: 0.173, blue: 0.192)
    private static let panel = Color(red: 0.11, green: 0.114, blue: 0.129)
    /// iOS's system blue, not the app's accent colour: white words on it always read clearly.
    static let blue = Color(uiColor: .systemBlue)

    init(image: UIImage, takenFrom: CGRect, appName: String, hasPass: @escaping @Sendable () async -> Bool,
         send: @escaping (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?) async -> SendOutcome,
         close: @escaping () -> Void, screenCorner: CGFloat?, glow: UIImage?, leaveRequests: LeaveRequests,
         startsFramed: Bool) {
        self.image = image
        self.takenFrom = takenFrom
        self.appName = appName
        self.hasPass = hasPass
        self.send = send
        self.close = close
        self.screenCorner = screenCorner
        self.glow = glow
        self.leaveRequests = leaveRequests
        self.startsFramed = startsFramed
        _ready = State(initialValue: startsFramed)
        _framed = State(initialValue: startsFramed)
    }

    var body: some View {
        // One layout that changes shape, so nothing (the words being typed, the keyboard) is lost on rotation.
        let layout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 12))
        VStack(spacing: 12) {
            topBar
                .opacity(framed ? 1 : 0)
                .allowsHitTesting(framed)
                .accessibilityHidden(!framed)
            layout {
                picture
                    .scaleEffect(framed ? 1 : fullBleed.scale)
                    .offset(framed ? .zero : fullBleed.offset)
                    .opacity(ready ? 1 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { measured($0) }
                    .padding(sideBySide ? .leading : .horizontal, 16)
                    .padding(.bottom, sideBySide ? 12 : 0)
                    .zIndex(1)
                controls
                    .frame(maxWidth: .infinity)
                    .opacity(framed ? 1 : 0)
                    .offset(y: framed ? 0 : 24)
                    .allowsHitTesting(framed)
                    .accessibilityHidden(!framed)
                    .zIndex(2)
            }
        }
        .padding(.top, 8)
        .background {
            ZStack {
                Self.backdrop
                if let glow {
                    Image(uiImage: glow)
                        .resizable()
                        .interpolation(.high)
                        .blur(radius: 40, opaque: true)
                        .opacity(framed ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea()
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                size = $0
                if openingSize == nil { openingSize = $0 }
            }
            .opacity(ready && !grownBack ? 1 : 0)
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
        .task(id: framed) {
            guard framed, !opened else { return }
            if !startsFramed { try? await Task.sleep(for: .seconds(0.35)) }
            opened = true
        }
        .onChange(of: leaveRequests.count) { leave() }
        .alert(KitWords.discardQuestion(state.kind), isPresented: $asking) {
            Button(KitWords.keepWriting, role: .cancel) {
                if case .writing = state.step { typing = true }
            }
            Button(KitWords.discard(state.kind), role: .destructive) { growBack() }
        } message: {
            Text(KitWords.notSentYet)
        }
        .onChange(of: state.step) { _, step in
            // Straight to writing: the keyboard comes up and the writing area rises.
            if case .writing = step { typing = true }
        }
    }

    // MARK: Leaving

    /// ✕ or a three-finger tap. Not before the screen has finished opening, nor twice.
    private func leave() {
        guard opened, leaveRequests.shown, !leaving, !asking else { return }
        switch state.leaving {
        case .stay: break
        case .ask: asking = true
        case .close: growBack()
        }
    }

    /// The picture grows back over the app, then the screen fades off it. Only the fade under Reduce Motion, or when
    /// the phone was turned meanwhile and the picture no longer has the app's shape.
    private func growBack() {
        leaving = true
        typing = false
        guard !reduceMotion, size == openingSize else { return close() }
        withAnimation(.easeOut(duration: 0.3)) { framed = false }
        // Timed, not the animation's completion: on iOS 17 that never comes if the keyboard moves the picture meanwhile.
        Task {
            try? await Task.sleep(for: .seconds(0.35))
            withAnimation(.easeOut(duration: 0.12)) { grownBack = true }
            try? await Task.sleep(for: .seconds(0.12))
            close()
        }
    }

    // MARK: Stepping back

    private func measured(_ space: CGRect) {
        // On the way out the keyboard is going too: keep heading for where the picture came from.
        if leaving {
            withAnimation(.easeOut(duration: 0.3)) { area = space }
        } else {
            area = space
            stepBack()
        }
    }

    private var corner: CGFloat {
        guard framed else { return 0 }
        return KitGeometry.frameCorner(screenCorner: screenCorner, fittedWidth: KitGeometry.fit(image.size, in: area).width,
                                       screenWidth: takenFrom.width)
    }

    /// The scale and shift that put the fitted picture back where it was taken from, as the app looked.
    private var fullBleed: (scale: CGFloat, offset: CGSize) {
        KitGeometry.fullBleed(from: KitGeometry.fit(image.size, in: area), to: takenFrom)
    }

    /// Once the picture's space is known it shows, covering the app exactly. Once the pass has been checked too
    /// (so what goes below it, Comment and Idea or the join panel, is settled), everything steps back together.
    private func stepBack() {
        guard area.width > 0 else { return }
        if !ready { ready = true }
        guard !framed, !leaving, joined != nil else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.35)) { framed = true }
        }
    }

    private func checkPass() async {
        let has = await hasPass()
        let settle = {
            joined = has
            if has, note == .needsJoin { note = .none }
        }
        // Already framed (back from joining, say): the change cross-fades, or under Reduce Motion simply appears.
        // Not yet framed: it goes with the step back.
        if framed, !reduceMotion, joined != has {
            withAnimation(.easeOut(duration: 0.3), settle)
        } else {
            settle()
        }
        stepBack()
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
                Text(KitWords.pointHint).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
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
        roundButton("xmark", label: KitWords.close, action: leave)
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

    /// The screenshot. Tap it to comment on that spot; tap again to move the pin.
    private var picture: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(Color.white.opacity(framed ? 0.3 : 0), lineWidth: 1.5)
            }
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if opened, !leaving, joined == true, state.step != .writing(.idea) {
                            PictureTap { at in
                                guard let pin = KitGeometry.pin(at: at, in: geo.size) else { return }
                                note = state.step == .choosing ? .none : note
                                state.tap(at: pin)
                            }
                        }
                        if let pin = state.pinToSend {
                            KitPinRing()
                                .position(x: pin.x * geo.size.width, y: pin.y * geo.size.height)
                                .opacity(framed ? 1 : 0)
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
        // Side by side (a short screen): Send beside the words, which stay short, so both fit above the keyboard.
        let row = sideBySide
            ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
            : AnyLayout(VStackLayout(alignment: .trailing, spacing: 10))
        row {
            TextField(KitWords.textPlaceholder, text: $state.text, axis: .vertical)
                .lineLimit(sideBySide ? 1...3 : 2...6)
                .focused($typing)
                .padding(12)
                .background(Self.raised, in: RoundedRectangle(cornerRadius: 12))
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

/// Counts three-finger taps made while the screen is open; the screen decides what each one does.
@MainActor
@Observable
final class LeaveRequests {
    private(set) var count = 0
    /// UIKit has finished presenting the screen. A dismissal asked for sooner could be ignored, and never asked again.
    @ObservationIgnored var shown = false
    func add() { count += 1 }
}

/// A one-finger tap that gives way to the kit's three-finger tap, so leaving never drops or moves the pin.
/// (UIKit, because a SwiftUI tap can't wait for a recogniser on the window.)
private struct PictureTap: UIViewRepresentable {
    let tapped: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(tapped: tapped) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        view.isAccessibilityElement = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.tapped = tapped }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var tapped: (CGPoint) -> Void
        init(tapped: @escaping (CGPoint) -> Void) { self.tapped = tapped }

        @objc func tap(_ recognizer: UITapGestureRecognizer) { tapped(recognizer.location(in: recognizer.view)) }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other.name == KitAnchorController.tapName
        }
    }
}

/// The pin: a small ring of iOS's system blue, centred on the tapped spot. Its middle is clear, so what it points
/// at still shows; thin white edges and a soft dark shadow keep it readable on light and dark pictures alike.
struct KitPinRing: View {
    static let diameter: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().stroke(.white, lineWidth: 5)
            Circle().stroke(KitScreen.blue, lineWidth: 2.5)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .shadow(color: .black.opacity(0.6), radius: 1.5)
        .allowsHitTesting(false)
    }
}
#endif
