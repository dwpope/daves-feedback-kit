/// What the three-finger screen is doing: choosing Comment or Idea, then writing one.
/// The words and the pin are kept going back and forth, so nothing typed is lost by a change of mind.
struct KitScreenState: Equatable, Sendable {
    enum Step: Equatable, Sendable { case choosing, writing(KitComment.Kind) }

    var step: Step = .choosing
    var text = ""
    var pin: KitComment.Pin?
    var sending = false

    mutating func choose(_ kind: KitComment.Kind) {
        step = .writing(kind)
    }

    /// Back to the two choices; the words and the pin stay.
    mutating func back() {
        step = .choosing
    }

    /// Drops or moves the pin. Only a comment points at something.
    mutating func tap(at pin: KitComment.Pin) {
        guard step == .writing(.comment) else { return }
        self.pin = pin
    }

    var canSend: Bool {
        guard case .writing = step, !sending else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
