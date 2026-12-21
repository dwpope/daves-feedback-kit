#if canImport(UIKit)
import UIKit

/// "Sent, thanks": a small capsule over the app for about a second after Send, then it fades.
/// It lives in its own window that takes no taps and never becomes key, so it is never what
/// `KitController.keyWindow()` returns and never in a capture.
@MainActor
enum SentNote {
    static let shownFor: Duration = .seconds(1.2)
    private static let fade: TimeInterval = 0.3

    private static var window: UIWindow?
    private static var timer: Task<Void, Never>?

    /// A second `show` while one is up replaces it.
    static func show(in scene: UIWindowScene?) {
        guard let scene else { return }
        remove()

        let note = PassthroughWindow(windowScene: scene)
        note.windowLevel = .alert + 1
        note.backgroundColor = .clear
        note.rootViewController = NoteController()
        note.isHidden = false  // never makeKeyAndVisible: the note must not become key
        window = note

        UIAccessibility.post(notification: .announcement, argument: KitWords.sent)

        timer = Task { @MainActor in
            try? await Task.sleep(for: shownFor)
            guard !Task.isCancelled, window === note else { return }
            if UIAccessibility.isReduceMotionEnabled {
                remove()
            } else {
                UIView.animate(withDuration: fade, animations: { note.alpha = 0 }, completion: { _ in
                    MainActor.assumeIsolated { if window === note { remove() } }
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
    override func loadView() {
        let root = PassthroughView()
        root.backgroundColor = .clear

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
        blur.clipsToBounds = true
        blur.isUserInteractionEnabled = false
        blur.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = KitWords.sent
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.isAccessibilityElement = true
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
    }

    private var blur: UIVisualEffectView?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let blur { blur.layer.cornerRadius = blur.bounds.height / 2 }
    }
}

private final class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
