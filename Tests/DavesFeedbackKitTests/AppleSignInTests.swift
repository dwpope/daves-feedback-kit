import CryptoKit
import Foundation
import Testing
@testable import DavesFeedbackKit

struct AppleSignInTests {
    @Test func aNonceIsThirtyTwoRandomBytesAndItsHash() {
        let nonce = AppleNonce()
        #expect(nonce.raw.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        #expect(nonce.hashed.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        // Of the text, not the bytes it spells: that is what the service hashes.
        #expect(nonce.hashed == SHA256.hash(data: Data(nonce.raw.utf8)).map { String(format: "%02x", $0) }.joined())
        #expect(AppleNonce().raw != nonce.raw)
    }

    @Test func aBlankNameIsNoName() {
        #expect(appleName(nil) == nil)
        #expect(appleName(PersonNameComponents()) == nil)
        #expect(appleName(PersonNameComponents(givenName: "  ", familyName: "")) == nil)
        #expect(appleName(PersonNameComponents(givenName: "Sarah")) == "Sarah")
        let both = appleName(PersonNameComponents(givenName: "Sarah", familyName: "Jones"))
        #expect(both?.contains("Sarah") == true && both?.contains("Jones") == true)
    }
}
