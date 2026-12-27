#if canImport(UIKit)
import AuthenticationServices
import SwiftUI
import UIKit

/// The three-finger screen: the app's screen steps back into a framed picture, with Comment and Ideas below it.
/// Comment points at something on the picture. Ideas lists what Dave may build, to vote on, and a guest can suggest
/// something there. The picture always goes with what they write.
struct KitScreen: View {
    let image: UIImage
    /// Where in the window the picture was taken from, so its first frame sits exactly there.
    let takenFrom: CGRect
    let appName: String
    /// What the guest can do here, checked as the screen opens.
    let session: KitSession
    let signInWithApple: Bool
    /// `showing` is what they could do, and as whom, when they tapped Send.
    let send: (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?, _ showing: KitAccess?) async -> SendOutcome
    let close: () -> Void
    /// The screen's own corner radius, if it has a curve.
    let screenCorner: CGFloat?
    /// The picture's own colours, tiny, for behind it.
    let glow: UIImage?
    /// Three-finger taps made while this is open.
    let leaveRequests: LeaveRequests
    /// Changes to what the guest can do that didn't start on this screen.
    let accessNews: AccessNews
    /// Reduce Motion: the screen just appears, already framed (no shrink).
    let startsFramed: Bool

    @State private var state: KitScreenState
    @State private var appleRequests = AppleRequests()
    /// "Discard this comment?" is up.
    @State private var asking = false
    /// "Signed in as …", with Sign out and Delete my account, is up.
    @State private var showingAccount = false
    /// "Delete your account?" is up.
    @State private var confirmingDelete = false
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
    /// Apple's button sizes its words from its height, so the height follows the text size.
    @ScaledMetric private var appleButtonHeight: CGFloat = 50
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

    init(image: UIImage, takenFrom: CGRect, appName: String, session: KitSession, signInWithApple: Bool,
         send: @escaping (_ kind: KitComment.Kind, _ text: String, _ pin: KitComment.Pin?, _ showing: KitAccess?) async
            -> SendOutcome,
         close: @escaping () -> Void, screenCorner: CGFloat?, glow: UIImage?, leaveRequests: LeaveRequests,
         accessNews: AccessNews, startsFramed: Bool) {
        self.image = image
        self.takenFrom = takenFrom
        self.appName = appName
        self.session = session
        self.signInWithApple = signInWithApple
        self.send = send
        self.close = close
        self.screenCorner = screenCorner
        self.glow = glow
        self.leaveRequests = leaveRequests
        self.accessNews = accessNews
        self.startsFramed = startsFramed
        _state = State(initialValue: KitScreenState(signInWithApple: signInWithApple))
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
                    .layoutPriority(needsRoom ? 1 : 0)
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
            await checkAccess()
            askService()
        }
        .task {
            // Back from joining in Dave's Feedback: the pass is there now. (A notification, not scenePhase,
            // which a hosting controller outside a SwiftUI scene doesn't reliably update.)
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                await checkAccess()
                askService()
                letGoOfApple()
            }
        }
        .task(id: state.ideasToLoad) { await loadIdeas() }
        .onChange(of: accessNews.count) { Task { await checkAccess() } }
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
        .alert(KitWords.deleteQuestion, isPresented: $confirmingDelete) {
            Button(KitWords.deleteMyAccount, role: .destructive) { deleteAccount() }
            Button(KitWords.cancel, role: .cancel) {}
        } message: {
            Text(KitWords.deleteDetail)
        }
        .onChange(of: state.step) { _, step in
            // Straight to writing: the keyboard comes up and the writing area rises.
            if case .writing = step { typing = true }
        }
        .onChange(of: state.panel) { before, now in panelChanged(from: before, to: now) }
        .onChange(of: state.isRefused) { _, refused in
            guard refused else { return }
            // Nothing more to write; without the keyboard there is room to say why.
            typing = false
            announce(KitWords.noCommentingHere)
        }
        .onChange(of: state.problem) { _, problem in
            if let problem { announce(problem) }
        }
    }

    /// Refused while writing: at the largest text, why and the words both need the picture's room. The ideas need it too,
    /// and keep some for the picture themselves.
    private var needsRoom: Bool {
        !sideBySide && (state.panel == .ideas || state.panel == .writing && state.isRefused)
    }

    // MARK: Leaving

    /// ✕ or a three-finger tap. Not before the screen has finished opening, nor twice, nor under a question.
    private func leave() {
        guard opened, leaveRequests.shown, !leaving, !asking, !showingAccount, !confirmingDelete else { return }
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
    /// (so what goes below it, Comment and Ideas or the join panel, is settled), everything steps back together.
    private func stepBack() {
        guard area.width > 0 else { return }
        if !ready { ready = true }
        guard !framed, !leaving, state.access != nil else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.35)) { framed = true }
        }
    }

    /// From what is on the phone, so nothing waits for the network.
    private func checkAccess() async {
        let now = await session.access()
        change { $0.accessChanged(now) }
        stepBack()
    }

    /// Asks the service too, and shows the answer when it comes. Not without the setting: kit 1.1 doesn't ask here.
    private func askService() {
        guard signInWithApple else { return }
        Task {
            let now = await session.check()
            change { $0.accessChanged(now) }
        }
    }

    /// Already framed (back from joining, say): a new panel cross-fades, or under Reduce Motion simply appears.
    /// Not yet framed: it goes with the step back.
    private func change(_ change: (inout KitScreenState) -> Void) {
        var next = state
        change(&next)
        if framed, !reduceMotion, next.panel != state.panel {
            withAnimation(.easeOut(duration: 0.3)) { state = next }
        } else {
            state = next
        }
    }

    private func panelChanged(from before: KitScreenState.Panel, to now: KitScreenState.Panel) {
        switch now {
        // Joined: back to the words, unless they are on the way out.
        case .writing where before == .join(apple: true) && !leaving && !asking: typing = true
        case .deletionAsked(let date): announce(KitWords.deletionAsked(by: date))
        case .join(apple: true): if let words = state.saidOverADraft { announce(words) }
        default: break
        }
    }

    /// Said aloud too, for someone who can't see the panel change.
    private func announce(_ words: String) {
        AccessibilityNotification.Announcement(words).post()
    }

    // MARK: Apple

    private var joinWithApple: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                // Always the same button in the same style, hidden and not removed while joining: a new one would never
                // hear the answer to the old one's request, and Apple gives the name only once.
                SignInWithAppleButton(.signIn) { request in
                    askedApple()
                    let started = appleRequests.begin()
                    request.requestedScopes = [.fullName]
                    request.state = started.state
                    request.nonce = started.nonce.hashed
                } onCompletion: { appleAnswered($0) }
                    .signInWithAppleButtonStyle(.white)
                    // Apple's button goes no wider than this.
                    .frame(maxWidth: 375)
                    .opacity(state.work == .joining ? 0 : 1)
                    .disabled(state.work == .joining || state.work == .deleting)
                    .allowsHitTesting(state.work == nil)
                    .accessibilityHidden(state.work == .joining)
                if state.work == .joining { ProgressView().tint(.white) }
            }
            .frame(height: min(max(appleButtonHeight, 44), 88))
            .frame(maxWidth: .infinity)
            problemWords
            Text(KitWords.signInNote)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func askedApple() { _ = state.askApple() }

    /// Back in the app, Apple's answer comes at once or not at all. Without one, ✕ and the button must work again.
    private func letGoOfApple() {
        guard state.work == .askingApple else { return }
        let ask = state.asks
        Task {
            try? await Task.sleep(for: .seconds(2))
            state.stopWaitingForApple(ask)
            await checkAccess()
        }
    }

    private func appleAnswered(_ result: Result<ASAuthorization, any Error>) {
        let credential = (try? result.get())?.credential as? ASAuthorizationAppleIDCredential
        let nonce = appleRequests.answered(state: credential?.state)
        guard let credential else {
            var problem: String? = KitWords.signInFailed
            if case .failure(let error) = result { problem = appleProblem(error, otherwise: KitWords.signInFailed) }
            state.appleAnswered(problem: problem)
            Task { await checkAccess() }  // anything that changed under Apple's sheet
            return
        }
        guard let proof = nonce.flatMap({ AppleProof(credential, nonce: $0) }), state.startJoining() else {
            state.appleAnswered(problem: KitWords.signInFailed)
            let (name, user) = (appleName(credential.fullName), credential.user)
            Task { await session.keepName(name, appleUser: user) }
            return
        }
        // Carries on if the screen is closed meanwhile.
        Task { [session, accessNews] in
            let result = await session.join(proof, deviceName: UIDevice.current.name)
            let now = await session.access()
            change { $0.joinFinished(result, access: now) }
            accessNews.changed()
            await session.sendWaiting()
        }
    }

    // MARK: Refused, signed in, and deleting

    private var refused: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(KitWords.noCommentingHere)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if state.work == nil {
                Button { confirmingDelete = true } label: {
                    Text(KitWords.deleteMyAccount)
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            } else {
                ProgressView().tint(.white).frame(minWidth: 44, minHeight: 44)
            }
            problemWords
        }
    }

    /// Under Comment and Ideas. White, not blue: it sits on the glow, which can be any colour.
    private func signedIn(as name: String?) -> some View {
        VStack(spacing: 4) {
            if state.work != nil {
                ProgressView().tint(.white).frame(minHeight: 44)
            } else if let name {
                Button { showingAccount = true } label: {
                    HStack(spacing: 4) {
                        Text(KitWords.signedInAs(name)).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .confirmationDialog(KitWords.signedInAs(name), isPresented: $showingAccount, titleVisibility: .visible) {
                    Button(KitWords.signOut) { signOut() }
                    Button(KitWords.deleteMyAccount, role: .destructive) { confirmingDelete = true }
                }
                .onDisappear { showingAccount = false }
            }
            problemWords.multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var problemWords: some View {
        if let problem = state.problem {
            Text(problem).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func signOut() {
        Task {
            // The service is told behind this.
            await session.startSigningOut()
            await checkAccess()
        }
    }

    private func deleteAccount() {
        if state.deletesWithOwnSignIn {
            delete { await $0.delete() }
        } else if let window = KitController.keyWindow(), state.askApple() != nil {
            AppleAsk.run(over: window) { answer in
                switch answer {
                case .success(let proof):
                    delete { await $0.delete(with: proof) }
                case .failure(let error):
                    state.appleAnswered(problem: appleProblem(error, otherwise: KitWords.deleteFailed))
                    Task { await checkAccess() }
                }
            }
        }
    }

    /// The screen stays until this is answered, but it finishes even if the app takes the screen away.
    private func delete(_ ask: @escaping @Sendable (KitSession) async -> DeleteResult) {
        guard state.startDeleting() else { return }
        Task { [session, accessNews] in
            let result = await ask(session)
            let now = await session.access()
            change { $0.deleteFinished(result, access: now) }
            accessNews.changed()
        }
    }

    // MARK: Top bar

    /// Choosing, or not joined: ✕ on the left. Writing: ‹ on the left and ✕ still on the right.
    private var topBar: some View {
        let writing = state.showsBack
        return HStack(spacing: 8) {
            if writing {
                roundButton("chevron.left", label: KitWords.back) {
                    typing = false
                    state.back()
                }
                .disabled(state.sending)
            } else {
                closeButton
            }
            Spacer(minLength: 0)
            if let title = state.title(appName: appName) {
                Text(title).font(.headline).lineLimit(1).foregroundStyle(.white)
            } else if let hint = state.tapHint {
                Text(hint).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.3)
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
            .opacity(state.dimsClose ? 0.4 : 1)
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
                        if opened, !leaving, state.takesTaps {
                            PictureTap { at in
                                guard let pin = KitGeometry.pin(at: at, in: geo.size) else { return }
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
            .opacity(state.dimsPicture && framed ? 0.55 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(KitWords.picture)
    }

    // MARK: Below the picture

    @ViewBuilder
    private var controls: some View {
        switch state.panel {
        case .join(apple: false):
            panel { joinPrompt }
        case .join(apple: true):
            panel { FitOrScroll { joinWithApple } }
        case .refused:
            panel { FitOrScroll { refused } }
        case .deletionAsked(let date):
            panel {
                FitOrScroll {
                    Text(KitWords.deletionAsked(by: date))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .waiting, .choosing:
            VStack(spacing: 4) {
                choices
                    .opacity(state.access == nil ? 0 : 1)
                    .disabled(state.access == nil || !state.canChoose)
                    .accessibilityHidden(state.access == nil)
                if state.signedInAs != nil || state.problem != nil {
                    FitOrScroll { signedIn(as: state.signedInAs) }
                }
            }
            .padding(.bottom, 12)
        case .ideas:
            panel {
                KitIdeasPanel(ideas: state.ideas, voting: state.voting, problem: state.problem,
                              listHeight: sideBySide ? .infinity : size.height * 0.4,
                              vote: vote, tryAgain: { state.loadIdeasAgain() }, suggest: { change { $0.suggest() } })
            }
        case .writing:
            panel { compose }
        }
    }

    private var choices: some View {
        HStack(spacing: 28) {
            choice(KitWords.comment, symbol: "bubble.left.fill", prominent: true) { state.choose(.comment) }
            choice(KitWords.ideas, symbol: "lightbulb.fill", prominent: false) { change { $0.openIdeas() } }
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
        if state.isRefused { FitOrScroll { refused } }
        switch state.note {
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

    // MARK: Ideas

    /// Cancelled when they leave the list; a cancelled answer isn't one.
    private func loadIdeas() async {
        guard let load = state.ideasToLoad else { return }
        let ideas = await session.ideas()
        let now = await session.access()  // a refusal can have ended their sign-in
        guard !Task.isCancelled else { return }
        change {
            $0.accessChanged(now)
            $0.ideasLoaded(ideas, for: load)
        }
    }

    /// Carries on if they leave the list, or the screen, meanwhile.
    private func vote(_ id: String) {
        let showing = state.access
        guard let ticket = state.startVote(id) else { return }
        Task {
            let result = await session.vote(ticket.on, idea: id, showing: showing)
            let now = await session.access()
            change {
                $0.accessChanged(now)
                $0.voteFinished(result, ticket: ticket)
            }
        }
    }

    // MARK: Sending

    private func sendNow() async {
        guard state.canSend, case .writing(let kind) = state.step else { return }
        typing = false
        state.sending = true
        let outcome = await send(kind, state.text, state.pinToSend, state.access)
        guard signInWithApple else { return state.sendFinished(outcome) }
        let now = await session.access()
        change { $0.sendFinished(outcome, access: now) }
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

/// Tells the open screen to look again at what the guest can do: they came back to the app, a join they left running
/// has finished, or iOS or the service has ended their sign-in.
@MainActor
@Observable
final class AccessNews {
    private(set) var count = 0
    func changed() { count += 1 }
}

/// As tall as its content. Where there is less room than that (the largest text), it scrolls.
struct FitOrScroll<Content: View>: View {
    /// However much there is, no taller than this.
    var limit = CGFloat.infinity
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: min(height, limit))
    }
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
