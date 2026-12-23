import DavesFeedbackShared

/// Which sign-in to use: the app's own, made with Apple, or else the pass Dave's Feedback shares.
/// Reads the stores every time, so a sign-out takes effect at once.
public struct KitPasses: Sendable {
    public struct Pass: Equatable, Sendable {
        public var token: String
        /// The person's id for the app's own sign-in, or nil for the shared pass.
        public var sender: String?
        public init(token: String, sender: String?) { self.token = token; self.sender = sender }
    }

    private let own: any OwnStoring
    private let shared: any SharedStoring
    private let signInWithApple: Bool

    public init(own: any OwnStoring, shared: any SharedStoring, signInWithApple: Bool) {
        self.own = own
        self.shared = shared
        self.signInWithApple = signInWithApple
    }

    /// Nil when there is none, and when the app's own sign-in can't be read: someone may be signed in,
    /// so the shared pass must not stand in.
    public func current() -> Pass? {
        do {
            if let account = try account() { return Pass(token: account.token, sender: account.personId) }
        } catch {
            return nil
        }
        return shared.pass().map { Pass(token: $0, sender: nil) }
    }

    /// The sign-in a comment by this sender may be sent with, and no other.
    public func token(for sender: String?) -> String? {
        // The shared pass can pass to someone else while a comment waits, as in kit 1.1.
        guard let sender else { return shared.pass() }
        guard let account = try? account(), account.personId == sender else { return nil }
        return account.token
    }

    private func account() throws -> KitAccount? { signInWithApple ? try own.account() : nil }
}
