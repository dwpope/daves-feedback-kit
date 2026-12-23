#if canImport(UIKit)
import AuthenticationServices
import DavesFeedbackShared
import SwiftUI
import UIKit
import os

public extension View {
    /// Lets guests comment from anywhere in the app (three-finger tap, shake, or VoiceOver's "Comment" action),
    /// and shows Dave's card on the first launch of a build or after the card changes.
    /// `siteId` is the site's id that `daves-feedback app add` prints (not a slug). Nothing here waits on the network.
    /// With `signInWithApple`, guests join with Apple's button instead of through Dave's Feedback. The app needs the
    /// Sign in with Apple capability.
    func davesFeedback(app siteId: String, signInWithApple: Bool = false) -> some View {
        modifier(DavesFeedbackModifier(siteId: siteId, signInWithApple: signInWithApple))
    }
}

struct DavesFeedbackModifier: ViewModifier {
    let siteId: String
    let signInWithApple: Bool

    func body(content: Content) -> some View {
        content
            .background(KitAnchor(kit: KitController.for(siteId, signInWithApple: signInWithApple)))
            .accessibilityAction(named: Text(KitWords.commentAction)) {
                KitController.for(siteId, signInWithApple: signInWithApple).trigger()
            }
    }
}

/// One per app: the gesture, the welcome card and the three-finger screen.
@MainActor
final class KitController {
    private static var all: [String: KitController] = [:]
    static func `for`(_ siteId: String, signInWithApple: Bool) -> KitController {
        if let kit = all[siteId] { return kit }
        let kit = KitController(siteId: siteId, signInWithApple: signInWithApple)
        all[siteId] = kit
        return kit
    }

    let siteId: String
    private let signInWithApple: Bool
    private let store: any SharedStoring
    /// The app's own sign-in. Only the session writes to it, and nothing reads it without `signInWithApple`.
    private let own: any OwnStoring
    private let session: KitSession
    private let client: KitClient
    private let outbox: KitOutbox
    private let log = Logger(subsystem: "DavesFeedbackKit", category: "kit")
    private var guardian = CaptureGuard() {
        didSet {
            if guardian.isSheetUp != oldValue.isSheetUp { SentNote.sheet(up: guardian.isSheetUp) }
        }
    }
    private var started = false
    private weak var window: UIWindow?
    /// The open three-finger screen's way of hearing the next three-finger tap; nil when it isn't open.
    private var leaveRequests: LeaveRequests?
    private let accessNews = AccessNews()
    /// Asked to take first responder again after a kit sheet closes, so shake keeps working.
    var reclaimFocus: (() -> Void)?

    private init(siteId: String, signInWithApple: Bool) {
        self.siteId = siteId
        self.signInWithApple = signInWithApple
        let store = KeychainSharedStore()
        self.store = store
        self.client = KitClient(pass: { store.pass() })
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let own = KeychainOwnStore()
        self.own = own
        let passes = KitPasses(own: own, shared: store, signInWithApple: signInWithApple)
        // Without the setting the outbox uses the client's own pass, as in kit 1.1.
        let token: (@Sendable (String?) -> String?)? = signInWithApple ? { @Sendable in passes.token(for: $0) } : nil
        let outbox = KitOutbox(folder: support.appending(path: "DavesFeedbackKit/outbox"), client: client, token: token)
        self.outbox = outbox
        self.session = KitSession(siteId: siteId, own: own, shared: store, client: client, outbox: outbox,
                                  signInWithApple: signInWithApple)
    }

    private static var installedBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    private var seenKey: String { "dfb.seen.\(siteId)" }

    // MARK: Launch

    /// Called once the app's window is on screen. Never awaits the network or blocks the main thread.
    func start(in window: UIWindow) {
        self.window = window
        guard !started else { return }
        started = true
        if signInWithApple { watchSignIn() }
        let siteId = siteId, store = store, client = client, outbox = outbox
        let session = session, signInWithApple = signInWithApple
        let build = Self.installedBuild
        let seen = (UserDefaults.standard.data(forKey: seenKey)).flatMap { try? JSONDecoder().decode(SeenMark.self, from: $0) }
        Task.detached(priority: .utility) {
            store.setInstalled(InstalledRecord(appBuild: build, launchedAt: Date()), siteId: siteId)
            let card = store.card(siteId: siteId)
            if let welcome = welcomeToShow(card: card, installedBuild: build, seen: seen) {
                let mark = SeenMark(cardUpdatedAt: card?.updatedAt, appBuild: build)
                await self.showWelcome(welcome, mark: mark)
            }
            // A card that arrives now shows on the next launch.
            if signInWithApple {
                await self.finishWaiting()
                await session.check()
                await session.sendWaiting()
                await self.accessNews.changed()  // the service may have ended their sign-in
                return
            }
            do {
                let fresh = try await client.fetchCard(siteId: siteId)
                store.setCard(fresh, siteId: siteId)
            } catch {
                // Offline, no pass, or a service problem: keep what is stored.
            }
            await outbox.flush()
        }
    }

    // MARK: Sign in with Apple

    /// Tells the service of sign-outs and asks about deletions, behind everything else, so that a slow card or comment
    /// never holds back news of a deletion.
    private func finishWaiting() {
        let session = session
        Task.detached(priority: .utility) {
            let receipts = await session.finishWaiting()
            if !receipts.isEmpty { await self.tellOfDeletion(receipts) }
        }
    }

    /// The receipts are forgotten once the note has been seen; until then every return and launch asks again.
    private func tellOfDeletion(_ receipts: [String]) {
        let session = session
        SentNote.showDeleted(in: window?.windowScene) {
            Task { await session.forgetDeletions(receipts) }
        }
    }

    /// Hears that the app has been opened again, and that someone has stopped using their Apple ID with it.
    private func watchSignIn() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appleRevoked),
                           name: ASAuthorizationAppleIDProvider.credentialRevokedNotification, object: nil)
        askWhetherRevoked()
    }

    /// An app can stay open for weeks, so this takes up what was left waiting just as a launch does.
    @objc private func cameBack() {
        let session = session, accessNews = accessNews
        Task {
            await session.cameBack()
            accessNews.changed()
            finishWaiting()
            await session.sendWaiting()
            accessNews.changed()  // the service may have ended their sign-in
        }
    }

    /// iOS may post it from any thread.
    @objc private nonisolated func appleRevoked() {
        Task { @MainActor in askWhetherRevoked() }
    }

    private func askWhetherRevoked() {
        let own = own, session = session
        Task.detached(priority: .utility) {
            guard let account = try? own.account(),
                  let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: account.appleUser),
                  endsSignIn(state) else { return }
            await session.appleRevoked(appleUser: account.appleUser)
            await self.accessNews.changed()
        }
    }

    // MARK: The welcome card

    private func showWelcome(_ welcome: Welcome, mark: SeenMark) {
        // With the three-finger screen already up, the card waits for the next launch (it isn't marked seen).
        guard let window, !guardian.isSheetUp else { return }
        guardian.sheetOpened()
        let link = SheetLink()
        let card = WelcomeCard(welcome: welcome) { link.controller?.dismiss(animated: true) }
        let hosting = KitSheetController(rootView: card) { [weak self] in self?.sheetClosed() }
        link.controller = hosting
        if let sheet = hosting.sheetPresentationController {
            // As tall as the card needs (measured at the window's width), never taller than a sheet can be.
            let width = window.bounds.width
            let height = hosting.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
            sheet.detents = [.custom(identifier: .init("welcome")) { context in
                min(height, context.maximumDetentValue)
            }]
            sheet.prefersGrabberVisible = true
        }
        guard present(hosting, in: window) else { return }
        // Seen as soon as it shows, however it goes away (OK, a swipe, the app closing): never twice.
        if let data = try? JSONEncoder().encode(mark) { UserDefaults.standard.set(data, forKey: seenKey) }
    }

    // MARK: Comments

    /// Opens the screen or, when it is open, asks it to leave. Only this gesture does both: a stray shake never closes it.
    func threeFingerTap() {
        guard let leaveRequests else { return trigger() }
        // iOS answers the same tap in a text field with its undo and copy bar; with nothing being typed in, it doesn't.
        window?.endEditing(true)
        leaveRequests.add()
    }

    /// A three-finger tap, a shake or the VoiceOver action.
    func trigger() {
        guard let window = window ?? Self.keyWindow() else { return }
        guard guardian.take(at: Date()) else { return }
        // The picture is taken before anything of the kit's is on screen.
        guard let capture = CaptureWindow.capture(window) else { guardian.sheetClosed(); return }
        let image = capture.image
        let link = SheetLink()
        // Reduce Motion: no shrink; the framed screen fades in.
        let stillScreen = UIAccessibility.isReduceMotionEnabled
        let insets = window.safeAreaInsets
        let requests = LeaveRequests()
        let screen = KitScreen(
            image: image,
            takenFrom: capture.frame,
            appName: Self.appName,
            session: session,
            signInWithApple: signInWithApple,
            send: { [weak self] kind, text, pin, showing in
                guard let self else { return .noBuild }
                let outcome = await self.send(kind: kind, text: text, pin: pin, image: image, showing: showing)
                if case .sent = outcome {
                    // Saved on the phone (sent now or queued offline): say so once the screen has gone.
                    let scene = window.windowScene
                    if let controller = link.controller {
                        controller.dismiss(animated: true) { SentNote.show(in: scene) }
                    } else {
                        SentNote.show(in: scene)
                    }
                }
                return outcome
            },
            close: { [weak self] in
                guard let controller = link.controller else { return }
                // From the presenter, so "Discard this comment?" goes too if it is still on its way out.
                (controller.presentingViewController ?? controller).dismiss(animated: true) { self?.sheetClosed() }
            },
            screenCorner: KitGeometry.screenCorner(largestInset: max(insets.top, insets.bottom, insets.left, insets.right)),
            glow: KitGlow.image(from: image),
            leaveRequests: requests,
            accessNews: accessNews,
            startsFramed: stillScreen
        )
        let hosting = KitSheetController(rootView: screen) { [weak self] in self?.sheetClosed() }
        // Over the whole app, which shows through only as the picture. ✕ and a three-finger tap close it, and both ask
        // before any words are lost.
        // It opens without a slide: its first frame is the picture covering the screen exactly as the app looked,
        // which then shrinks into the frame. Closing, it grows back and then fades. Clear until the picture is in place.
        hosting.modalPresentationStyle = .overFullScreen
        hosting.modalTransitionStyle = .crossDissolve
        hosting.modalPresentationCapturesStatusBarAppearance = true
        hosting.overrideUserInterfaceStyle = .dark
        hosting.isModalInPresentation = true
        hosting.view.backgroundColor = .clear
        // VoiceOver stays on the kit's screen, never the app underneath it.
        hosting.modalForVoiceOver = true
        hosting.shown = { requests.shown = true }
        link.controller = hosting
        if present(hosting, in: window, animated: stillScreen) { leaveRequests = requests }
    }

    /// The name on the guest's Home Screen, for "Idea for …".
    private static var appName: String {
        let info = Bundle.main
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = info.object(forInfoDictionaryKey: key) as? String, !name.isEmpty { return name }
        }
        return KitWords.thisApp
    }

    /// The picture always goes with it.
    private func send(kind: KitComment.Kind, text: String, pin: KitComment.Pin?, image: UIImage,
                      showing: KitAccess?) async -> SendOutcome {
        if signInWithApple { return await send(kind: kind, text: text, pin: pin, image: image, as: showing) }
        let store = store, client = client, siteId = siteId
        guard await Task.detached(operation: { store.pass() != nil }).value else { return .needsJoin }
        var buildId = await Task.detached(operation: { store.card(siteId: siteId)?.latestBuildId }).value
        if buildId == nil {
            switch await Self.fetchCard(client, siteId: siteId, within: 10) {
            case .success(let card)?:
                if let card { await Task.detached { store.setCard(card, siteId: siteId) }.value }
                buildId = card?.latestBuildId
            case .failure(KitError.needsJoin)?, .failure(KitError.noAccess)?, .failure(KitError.blocked)?: return .needsJoin
            case .failure, nil: break
            }
        }
        guard let buildId else { return .noBuild }
        let comment = comment(kind: kind, text: text, pin: pin, buildId: buildId, sender: nil)
        let jpeg = await Task.detached { CaptureWindow.jpeg(image) }.value
        let outbox = outbox
        // On disk first; the screen closes; sending carries on behind it. Not saved: the screen stays, words and all.
        guard await outbox.save(comment, jpeg: jpeg) else {
            log.error("A comment could not be saved")
            return .notSaved
        }
        Task.detached(priority: .utility) { await outbox.flush() }
        return .sent
    }

    /// The same with Sign in with Apple: the service is asked first, and the comment is marked with who wrote it.
    private func send(kind: KitComment.Kind, text: String, pin: KitComment.Pin?, image: UIImage,
                      as showing: KitAccess?) async -> SendOutcome {
        guard let showing else { return .needsJoin }
        // Made first, so the comment is saved the moment it may be.
        let jpeg = await Task.detached { CaptureWindow.jpeg(image) }.value
        switch await session.readyToSend(showing: showing) {
        case .refused: return .refused
        case .needsJoin: return .needsJoin
        case .noBuild: return .noBuild
        case .ready(let sender, let buildId):
            let comment = comment(kind: kind, text: text, pin: pin, buildId: buildId, sender: sender)
            guard await outbox.save(comment, jpeg: jpeg) else {
                log.error("A comment could not be saved")
                return .notSaved
            }
            let session = session, accessNews = accessNews
            Task.detached(priority: .utility) {
                await session.sendWaiting()
                await accessNews.changed()
            }
            return .sent
        }
    }

    private func comment(kind: KitComment.Kind, text: String, pin: KitComment.Pin?, buildId: String,
                         sender: String?) -> KitComment {
        KitComment(
            id: UUID().uuidString.lowercased(), siteId: siteId, buildId: buildId, appBuild: Self.installedBuild,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines), pin: pin, device: Self.device,
            createdAt: Self.timestamp(Date()), kind: kind, sender: sender)
    }

    /// The card, or nil after `seconds` (the result is then nil, not a failure).
    private nonisolated static func fetchCard(_ client: KitClient, siteId: String, within seconds: Double)
        async -> Result<SharedCard?, any Error>? {
        await withTaskGroup(of: Result<SharedCard?, any Error>?.self) { group in
            group.addTask {
                do { return .success(try await client.fetchCard(siteId: siteId)) } catch { return .failure(error) }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: Presenting

    /// Safe to call more than once.
    private func sheetClosed() {
        leaveRequests = nil
        guardian.sheetClosed()
        reclaimFocus?()
    }

    /// Over whatever is on top, so it works while the app has its own sheet up.
    /// False when UIKit would not show it (the app mid-transition, say); the guard is then let go.
    @discardableResult
    private func present(_ controller: UIViewController, in window: UIWindow, animated: Bool = true) -> Bool {
        var top = window.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        guard let top else { sheetClosed(); return false }
        top.present(controller, animated: animated)
        guard controller.presentingViewController != nil else { sheetClosed(); return false }
        return true
    }

    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow
    }

    /// Exactly as Dave's Feedback's `DeviceInfo` sends it (bare iOS version), so app and site comments read alike.
    private static var device: KitComment.Device {
        KitComment.Device(model: modelIdentifier, os: UIDevice.current.systemVersion)
    }

    private static var modelIdentifier: String {
        // In the simulator the machine field says "arm64"; the simulated model is in the environment.
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated
        }
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        return machine.isEmpty ? UIDevice.current.model : machine
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}

/// Lets a sheet's buttons reach the controller showing it without holding it (no retain cycle).
@MainActor
private final class SheetLink {
    weak var controller: UIViewController?
}

/// A kit sheet that tells the kit when it has gone, however it went: its own buttons, a swipe, or the app
/// dismissing the sheet underneath it in code. Only the kit's own questions ("Discard this comment?", "Signed in as …",
/// "Delete your account?") are ever presented over a kit sheet, all of them alerts, and they leave the sheet on screen,
/// so going off screen means gone. Apple's sign-in sheet is drawn by iOS outside the app.
private final class KitSheetController<Content: View>: UIHostingController<Content> {
    private var gone: (() -> Void)?
    /// Over the whole app (which stays on screen underneath): VoiceOver must not reach the app.
    var modalForVoiceOver = false
    var shown: (() -> Void)?

    init(rootView: Content, gone: @escaping () -> Void) {
        self.gone = gone
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        markModal()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        shown?()
        markModal()  // by now the view is surely in the presentation's container
    }

    /// The app's views are siblings of the presentation's container, not of this view, so both are marked.
    private func markModal() {
        guard modalForVoiceOver else { return }
        view.accessibilityViewIsModal = true
        view.superview?.accessibilityViewIsModal = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard presentedViewController == nil || presentedViewController is UIAlertController, let gone else { return }
        self.gone = nil
        gone()
    }
}

// MARK: The hidden anchor

/// An invisible view behind the app's root view. It finds the window, puts the three-finger tap on it,
/// and hears shakes while nothing else (a text field, say) is first responder.
struct KitAnchor: UIViewControllerRepresentable {
    let kit: KitController
    func makeUIViewController(context: Context) -> KitAnchorController { KitAnchorController(kit: kit) }
    func updateUIViewController(_ controller: KitAnchorController, context: Context) {}
}

final class KitAnchorController: UIViewController, UIGestureRecognizerDelegate {
    static let tapName = "DavesFeedbackKit.threeFingerTap"
    private let kit: KitController
    private var keyboardUp = false

    init(kit: KitController) {
        self.kit = kit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardDidHide), name: UIResponder.keyboardDidHideNotification, object: nil)
        center.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func keyboardWillShow() { keyboardUp = true }
    @objc private func keyboardDidHide() { keyboardUp = false; claimFocus() }
    @objc private func becameActive() { claimFocus() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let window = view.window ?? KitController.keyWindow() else { return }
        installTap(on: window)
        kit.reclaimFocus = { [weak self] in self?.claimFocus() }
        claimFocus()
        kit.start(in: window)
    }

    /// One per window (a new anchor replaces the last one's). It never cancels or delays the app's own touches.
    private func installTap(on window: UIWindow) {
        if let old = window.gestureRecognizers?.first(where: { $0.name == Self.tapName }) {
            if old.delegate === self { return }
            window.removeGestureRecognizer(old)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(threeFingerTap))
        tap.name = Self.tapName
        tap.numberOfTouchesRequired = 3
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    @objc private func threeFingerTap(_ recognizer: UITapGestureRecognizer) {
        if recognizer.state == .ended { kit.threeFingerTap() }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: Shake

    override var canBecomeFirstResponder: Bool { true }

    /// Only while no keyboard is up and nothing else is first responder (a hardware keyboard shows no
    /// keyboard), so it never takes focus from the app.
    private func claimFocus() {
        guard !keyboardUp, let window = view.window, presentedViewController == nil, !isFirstResponder,
              !Self.holdsFirstResponder(window) else { return }
        becomeFirstResponder()
    }

    private static func holdsFirstResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains(where: holdsFirstResponder)
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { kit.trigger() } else { super.motionEnded(motion, with: event) }
    }
}
#endif
