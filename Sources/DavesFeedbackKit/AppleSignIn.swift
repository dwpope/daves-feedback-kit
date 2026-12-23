import AuthenticationServices
import CryptoKit
import Foundation

// What the kit needs around Apple's own button, with no UI in it, so it also runs on the Mac.

/// A new random value for one Apple sign-in: `hashed` goes to Apple, `raw` to the service.
struct AppleNonce: Equatable, Sendable {
    let raw: String
    let hashed: String

    init() {
        let raw = Self.hex((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        self.raw = raw
        hashed = Self.hex(SHA256.hash(data: Data(raw.utf8)))
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// What a finished Apple sign-in hands over. `nonce` is the raw one, and `name` is only there the first time.
struct AppleProof: Sendable {
    var identityToken: String
    var nonce: String
    var appleUser: String
    var authorizationCode: String?
    var name: String?
}

/// The name Apple gave, written out. Nil when there is none.
func appleName(_ parts: PersonNameComponents?) -> String? {
    guard let parts else { return nil }
    return notBlank(PersonNameComponentsFormatter().string(from: parts))
}

/// Trimmed, or nil when nothing is left.
func notBlank(_ text: String?) -> String? {
    guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    return text
}

/// The nonce of each Apple request still open. Apple's button makes a request at every tap and hands them all to the
/// same closure, so a nonce is found again by the `state` its answer brings back: a second tap never spoils the first.
struct AppleRequests: Sendable {
    private var nonces: [String: AppleNonce] = [:]

    mutating func begin() -> (state: String, nonce: AppleNonce) {
        let (state, nonce) = (UUID().uuidString, AppleNonce())
        nonces[state] = nonce
        return (state, nonce)
    }

    mutating func answered(state: String?) -> AppleNonce? {
        state.flatMap { nonces.removeValue(forKey: $0) }
    }
}

/// iOS also answers "not found" for harmless reasons, such as signing out of iCloud, so only revoked counts.
func endsSignIn(_ state: ASAuthorizationAppleIDProvider.CredentialState) -> Bool { state == .revoked }

/// What to say when Apple gives no sign-in: nothing if they closed the sheet themselves.
func appleProblem(_ error: any Error, otherwise words: String) -> String? {
    (error as? ASAuthorizationError)?.code == .canceled ? nil : words
}
