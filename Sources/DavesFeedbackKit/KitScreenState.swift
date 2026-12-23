import Foundation

/// How a Send went, as the screen needs to know it.
enum SendOutcome: Sendable {
    /// Saved on the phone; the screen closes and sending carries on behind.
    case sent
    /// No pass, or the service will not take it.
    case needsJoin
    /// No build to file the comment under.
    case noBuild
    /// It could not be written to the phone. The screen stays open.
    case notSaved
}

/// What the three-finger screen is doing: choosing Comment or Idea, then writing one.
/// The words and the pin are kept going back and forth, so nothing typed is lost by a change of mind.
struct KitScreenState: Equatable, Sendable {
    enum Step: Equatable, Sendable { case choosing, writing(KitComment.Kind) }

    var step: Step = .choosing
    var text = ""
    var pin: KitComment.Pin?
    var sending = false
    /// What was chosen last, kept after going back, so "Discard this idea?" names the right thing.
    private(set) var kind: KitComment.Kind = .comment

    mutating func choose(_ kind: KitComment.Kind) {
        self.kind = kind
        step = .writing(kind)
    }

    /// Back to the two choices; the words and the pin stay.
    mutating func back() {
        step = .choosing
    }

    /// Drops or moves the pin. Tapping the picture before choosing starts a comment there.
    /// An idea points at nothing, and the pin stays put mid-send.
    mutating func tap(at pin: KitComment.Pin) {
        guard !sending else { return }
        if step == .choosing { choose(.comment) }
        guard step == .writing(.comment) else { return }
        self.pin = pin
    }

    var canSend: Bool {
        guard case .writing = step, !sending else { return false }
        return hasWords
    }

    private var hasWords: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    enum Leaving: Equatable, Sendable { case stay, ask, close }

    /// What ✕ or a three-finger tap does now. Typed words are never thrown away without asking;
    /// a pin alone is one tap to put back, so it goes quietly.
    var leaving: Leaving {
        guard canClose else { return .stay }
        return hasWords ? .ask : .close
    }

    /// Sent: the screen is closing, so Send, ✕ and ‹ stay off (a second tap must never send it twice).
    /// Anything else: the screen stays, and the guest can try again.
    mutating func sendFinished(_ outcome: SendOutcome) {
        if case .sent = outcome { return }
        sending = false
    }

    /// Not mid-send: a cancelled comment must never go anyway.
    var canClose: Bool { !sending }

    /// An idea is about the app, not a spot on the screen, so it never carries a pin.
    var pinToSend: KitComment.Pin? {
        step == .writing(.comment) ? pin : nil
    }

    func title(appName: String) -> String? {
        step == .writing(.idea) ? KitWords.ideaFor(appName) : nil
    }
}
