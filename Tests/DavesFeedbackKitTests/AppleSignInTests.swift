import AuthenticationServices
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

    @Test func eachRequestFindsItsOwnNonceOnce() {
        var requests = AppleRequests()
        let first = requests.begin(), second = requests.begin()
        #expect(first.state != second.state && first.nonce != second.nonce)
        #expect(requests.answered(state: first.state) == first.nonce)
        #expect(requests.answered(state: first.state) == nil)
        #expect(requests.answered(state: "other") == nil && requests.answered(state: nil) == nil)
        #expect(requests.answered(state: second.state) == second.nonce)
    }

    @Test func onlyRevokedEndsASignIn() {
        #expect(endsSignIn(.revoked))
        for state in [ASAuthorizationAppleIDProvider.CredentialState.authorized, .notFound, .transferred] {
            #expect(!endsSignIn(state))
        }
    }

    @Test func cancellingSaysNothingAndAnythingElseDoes() {
        #expect(appleProblem(ASAuthorizationError(.canceled), otherwise: "No") == nil)
        #expect(appleProblem(ASAuthorizationError(.unknown), otherwise: "No") == "No")
        #expect(appleProblem(URLError(.notConnectedToInternet), otherwise: "No") == "No")
    }
}
