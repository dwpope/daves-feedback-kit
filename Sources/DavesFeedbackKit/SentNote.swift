import Foundation

/// Which note shows now and which waits. A note that is up finishes before a different one shows.
/// "Your account has been deleted" needs its full time in plain view: it waits for the kit's sheets to close and the app
/// to be active, and goes if that changes. It is put up once in a run, and told again at the next launch if cut short.
struct NoteLine: Sendable {
    struct Note: Equatable, Sendable {
        var text: String
        var shownFor: Duration

        static let sent = Note(text: KitWords.sent, shownFor: .seconds(1.2))
        static let accountDeleted = Note(text: KitWords.accountDeleted, shownFor: .seconds(4))
    }

    private var showing: Note?
    private var waiting: [Note] = []
    private var sheetUp = false
    private var active = true
    private var deletionAdded = false

    /// What to do about the note on the screen.
    enum Change: Equatable, Sendable { case none, show(Note), hide }

    /// The same note again replaces itself, except the deletion.
    mutating func add(_ note: Note) -> Change {
        if note == .accountDeleted {
            if deletionAdded { return .none }
            deletionAdded = true
        } else if showing == note {
            return .show(note)
        }
        waiting.append(note)
        return next()
    }

    /// The note that was up has had its time.
    mutating func finished() -> Change {
        showing = nil
        return next()
    }

    mutating func sheet(up: Bool) -> Change {
        sheetUp = up
        return inViewChanged()
    }

    mutating func app(active: Bool) -> Change {
        self.active = active
        return inViewChanged()
    }

    private var inView: Bool { !sheetUp && active }

    private mutating func inViewChanged() -> Change {
        guard showing == .accountDeleted, !inView else { return next() }
        showing = nil
        let after = next()
        return after == .none ? .hide : after
    }

    private mutating func next() -> Change {
        // Sent comes as its own screen is closing, so it never waits for a sheet.
        guard showing == nil, let at = waiting.firstIndex(where: { inView || $0 != .accountDeleted }) else { return .none }
        let note = waiting.remove(at: at)
        showing = note
        return .show(note)
    }
}

#if canImport(UIKit)
import UIKit

/// "Sent, thanks": a small capsule over the app for about a second after Send, then it fades.
/// "Your account has been deleted" shows the same way, for longer.
/// It lives in its own window that takes no taps and never becomes key, so it is never what
/// `KitController.keyWindow()` returns and never in a capture.
@MainActor
enum SentNote {
    private static let fade: TimeInterval = 0.3

    private static var window: UIWindow?
    private static var timer: Task<Void, Never>?
    private static var line = NoteLine()
    private static weak var lastScene: UIWindowScene?

    /// The same words again while they are up start afresh; different ones wait their turn.
    static func show(_ text: String = KitWords.sent, for shownFor: Duration = NoteLine.Note.sent.shownFor,
                     in scene: UIWindowScene?) {
        guard let scene else { return }
        lastScene = scene
        apply(line.add(.init(text: text, shownFor: shownFor)))
    }

    /// "Your account has been deleted". `told` runs once it has had its full time with the app active.
    /// Asked for again in the same run it only shows if it hasn't been put up yet, with the newer `told`.
    static func showDeleted(in scene: UIWindowScene?, told: @escaping () -> Void) {
        guard let scene else { return }
        deletionTold = told
        watch(scene)
        let note = NoteLine.Note.accountDeleted
        show(note.text, for: note.shownFor, in: scene)
    }

    private static var deletionTold: (() -> Void)?
    private static var watched: (scene: ObjectIdentifier, observers: [any NSObjectProtocol])?

    /// Whether the app is active. A note still waiting follows the app to a new scene.
    private static func watch(_ scene: UIWindowScene) {
        apply(line.app(active: scene.activationState == .foregroundActive))
        guard watched?.scene != ObjectIdentifier(scene) else { return }
        let center = NotificationCenter.default
        watched?.observers.forEach(center.removeObserver)
        let changes = [(UIScene.didActivateNotification, true), (UIScene.willDeactivateNotification, false)]
        watched = (ObjectIdentifier(scene), changes.map { name, active in
            center.addObserver(forName: name, object: scene, queue: .main) { _ in
                MainActor.assumeIsolated { apply(line.app(active: active)) }
            }
        })
    }

    /// One of the kit's sheets has opened or closed.
    static func sheet(up: Bool) { apply(line.sheet(up: up)) }

    private static func finish() {
        remove()
        apply(line.finished())
    }

    private static func apply(_ change: NoteLine.Change) {
        switch change {
        case .none: break
        case .show(let note): put(up: note)
        case .hide: remove()
        }
    }

    private static func put(up shown: NoteLine.Note) {
        remove()
        guard let scene = lastScene else { return apply(line.finished()) }

        let appWindow = scene.windows.first { $0.isKeyWindow && !($0 is PassthroughWindow) }
            ?? scene.windows.first { !($0 is PassthroughWindow) && !$0.isHidden }

        let note = PassthroughWindow(windowScene: scene)
        note.windowLevel = .alert + 1
        note.backgroundColor = .clear
        note.rootViewController = NoteController(text: shown.text, appWindow: appWindow)
        note.isHidden = false  // never makeKeyAndVisible: the note must not become key
        window = note

        // Spoken, not focused: the note is hidden from VoiceOver. A beat after the dismiss, so its screen change doesn't cut it off.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.3))
            guard window === note else { return }
            UIAccessibility.post(notification: .announcement, argument: shown.text)
        }

        timer = Task { @MainActor in
            try? await Task.sleep(for: shown.shownFor)
            guard !Task.isCancelled, window === note else { return }
            if shown == .accountDeleted { deletionTold?() }
            if UIAccessibility.isReduceMotionEnabled {
                finish()
            } else {
                UIView.animate(withDuration: fade, animations: { note.alpha = 0 }, completion: { _ in
                    MainActor.assumeIsolated { if window === note { finish() } }
                })
            }
        }
    }

    private static func remove() {
        timer?.cancel()
        timer = nil
        window?.isHidden = true
        window = nil
    }
}

private final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private final class NoteController: UIViewController {
    private let text: String
    private weak var appWindow: UIWindow?

    init(text: String, appWindow: UIWindow?) {
        self.text = text
        self.appWindow = appWindow
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The note leaves the status bar and rotation to the app: it asks what the app's top controller wants.
    private var appTop: UIViewController? {
        var top = appWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    override var prefersStatusBarHidden: Bool { appTop?.prefersStatusBarHidden ?? false }
    override var preferredStatusBarStyle: UIStatusBarStyle { appTop?.preferredStatusBarStyle ?? .default }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        appTop?.supportedInterfaceOrientations ?? .all
    }

    override func loadView() {
        let root = PassthroughView()
        root.accessibilityElementsHidden = true
        root.backgroundColor = .clear

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
        blur.clipsToBounds = true
        blur.isUserInteractionEnabled = false
        blur.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.isAccessibilityElement = false
        label.translatesAutoresizingMaskIntoConstraints = false

        blur.contentView.addSubview(label)
        root.addSubview(blur)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 22),
            label.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -22),
            blur.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            blur.bottomAnchor.constraint(equalTo: root.safeAreaLayoutGuide.bottomAnchor, constant: -48),
            blur.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 16),
            blur.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
        ])
        view = root
        self.blur = blur
        self.label = label
    }

    private var blur: UIVisualEffectView?
    private var label: UILabel?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A capsule for one line; with more, the ends keep that curve, so they never cut into the words.
        if let blur, let label {
            blur.layer.cornerRadius = min(blur.bounds.height, label.font.lineHeight.rounded(.up) + 24) / 2
        }
    }
}

private final class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
