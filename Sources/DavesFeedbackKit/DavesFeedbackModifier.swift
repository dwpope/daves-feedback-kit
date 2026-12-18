#if canImport(UIKit)
import DavesFeedbackShared
import SwiftUI
import UIKit
import os

public extension View {
    /// Lets guests comment from anywhere in the app (three-finger tap, shake, or VoiceOver's "Comment" action),
    /// and shows Dave's card on the first launch of a build or after the card changes.
    /// `siteId` is the app's slug in Dave's Feedback. Nothing here waits on the network.
    func davesFeedback(app siteId: String) -> some View {
        modifier(DavesFeedbackModifier(siteId: siteId))
    }
}

struct DavesFeedbackModifier: ViewModifier {
    let siteId: String

    func body(content: Content) -> some View {
        content
            .background(KitAnchor(kit: KitController.for(siteId)))
            .accessibilityAction(named: Text(KitWords.commentAction)) {
                KitController.for(siteId).trigger()
            }
    }
}

/// One per app: the gesture, the welcome card and the comment box.
@MainActor
final class KitController {
    private static var all: [String: KitController] = [:]
    static func `for`(_ siteId: String) -> KitController {
        if let kit = all[siteId] { return kit }
        let kit = KitController(siteId: siteId)
        all[siteId] = kit
        return kit
    }

    let siteId: String
    private let store: any SharedStoring
    private let client: KitClient
    private let outbox: KitOutbox
    private let log = Logger(subsystem: "DavesFeedbackKit", category: "kit")
    private var guardian = CaptureGuard()
    private var started = false
    private weak var window: UIWindow?
    /// The kit shows one sheet at a time (the guard sees to it).
    private var watcher: DismissWatcher?
    /// Asked to take first responder again after a kit sheet closes, so shake keeps working.
    var reclaimFocus: (() -> Void)?

    private init(siteId: String) {
        self.siteId = siteId
        let store = KeychainSharedStore()
        self.store = store
        self.client = KitClient(pass: { store.pass() })
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.outbox = KitOutbox(folder: support.appending(path: "DavesFeedbackKit/outbox"), client: client)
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
        let siteId = siteId, store = store, client = client, outbox = outbox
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
            do {
                let fresh = try await client.fetchCard(siteId: siteId)
                store.setCard(fresh, siteId: siteId)
            } catch {
                // Offline, no pass, or a service problem: keep what is stored.
            }
            await outbox.flush()
        }
    }

    private func showWelcome(_ welcome: Welcome, mark: SeenMark) {
        // With the comment box already up, the card waits for the next launch (it isn't marked seen).
        guard let window, !guardian.isSheetUp else { return }
        guardian.sheetOpened()
        var host: UIViewController?
        let card = WelcomeCard(welcome: welcome) { [weak self] in
            host?.dismiss(animated: true) { self?.sheetClosed() }
        }
        let hosting = UIHostingController(rootView: card)
        host = hosting
        if let sheet = hosting.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        guard present(hosting, in: window) else { return }
        // Seen as soon as it shows, however it goes away (Got it, a swipe, the app closing): never twice.
        if let data = try? JSONEncoder().encode(mark) { UserDefaults.standard.set(data, forKey: seenKey) }
    }

    // MARK: Comments

    /// A three-finger tap, a shake or the VoiceOver action.
    func trigger() {
        guard let window = window ?? Self.keyWindow() else { return }
        guard guardian.take(at: Date()) else { return }
        // The picture is taken before anything of the kit's is on screen.
        guard let image = CaptureWindow.capture(window) else { guardian.sheetClosed(); return }
        var host: UIViewController?
        let store = store
        let box = CommentSheet(
            image: image,
            hasPass: { await Task.detached { store.pass() != nil }.value },
            send: { [weak self] text, pin, includePicture in
                guard let self else { return .noBuild }
                let outcome = await self.send(text: text, pin: pin, image: includePicture ? image : nil)
                if case .sent = outcome { host?.dismiss(animated: true) { self.sheetClosed() } }
                return outcome
            },
            cancel: { [weak self] in host?.dismiss(animated: true) { self?.sheetClosed() } }
        )
        let hosting = UIHostingController(rootView: box)
        // Only Cancel closes it, so a stray swipe never loses the words.
        hosting.isModalInPresentation = true
        host = hosting
        present(hosting, in: window)
    }

    private func send(text: String, pin: KitComment.Pin?, image: UIImage?) async -> SendOutcome {
        let store = store, client = client, siteId = siteId
        guard await Task.detached(operation: { store.pass() != nil }).value else { return .needsJoin }
        var buildId = await Task.detached(operation: { store.card(siteId: siteId)?.latestBuildId }).value
        if buildId == nil {
            switch await Self.fetchCard(client, siteId: siteId, within: 10) {
            case .success(let card)?:
                if let card { await Task.detached { store.setCard(card, siteId: siteId) }.value }
                buildId = card?.latestBuildId
            case .failure(KitError.needsJoin)?: return .needsJoin
            case .failure, nil: break
            }
        }
        guard let buildId else { return .noBuild }
        let comment = KitComment(
            id: UUID().uuidString.lowercased(), siteId: siteId, buildId: buildId, appBuild: Self.installedBuild,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines), pin: pin, device: Self.device,
            createdAt: Self.timestamp(Date()))
        let jpeg = image.flatMap(CaptureWindow.jpeg)
        let outbox = outbox
        // On disk first; the box closes; sending carries on behind it.
        if await !outbox.save(comment, jpeg: jpeg) { log.error("A comment could not be saved") }
        Task.detached(priority: .utility) { await outbox.flush() }
        return .sent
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

    private func sheetClosed() {
        guardian.sheetClosed()
        reclaimFocus?()
    }

    /// Over whatever is on top, so it works while the app has its own sheet up.
    /// False when UIKit would not show it (the app mid-transition, say); the guard is then let go.
    @discardableResult
    private func present(_ controller: UIViewController, in window: UIWindow) -> Bool {
        var top = window.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        guard let top else { sheetClosed(); return false }
        watcher = DismissWatcher { [weak self] in self?.sheetClosed() }
        controller.presentationController?.delegate = watcher
        top.present(controller, animated: true)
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

/// Tells the kit when a sheet was swiped away (a programmatic dismiss has its own completion).
private final class DismissWatcher: NSObject, UIAdaptivePresentationControllerDelegate {
    let closed: () -> Void
    init(closed: @escaping () -> Void) { self.closed = closed }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { closed() }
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
        if recognizer.state == .ended { kit.trigger() }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: Shake

    override var canBecomeFirstResponder: Bool { true }

    /// Only while no keyboard is up, so it never takes focus from the app's text fields.
    private func claimFocus() {
        guard !keyboardUp, view.window != nil, presentedViewController == nil else { return }
        becomeFirstResponder()
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { kit.trigger() } else { super.motionEnded(motion, with: event) }
    }
}
#endif
