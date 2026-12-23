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
