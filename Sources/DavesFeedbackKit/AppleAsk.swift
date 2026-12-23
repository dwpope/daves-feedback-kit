#if canImport(UIKit)
import AuthenticationServices
import UIKit

/// Asks Apple who they are without Apple's button, for deleting an account from a phone with no sign-in.
/// No name is asked for: only the join has a use for it.
@MainActor
final class AppleAsk: NSObject {
    private let nonce = AppleNonce()
    private weak var window: UIWindow?
    private var answered: ((Result<AppleProof, any Error>) -> Void)?
    /// Apple's controller doesn't keep its delegate, so this keeps itself until the answer.
    private var held: AppleAsk?

    static func run(over window: UIWindow, answered: @escaping (Result<AppleProof, any Error>) -> Void) {
        let ask = AppleAsk()
        ask.window = window
        ask.answered = answered
        ask.held = ask
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.nonce = ask.nonce.hashed
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = ask
        controller.presentationContextProvider = ask
        controller.performRequests()
    }

    private func finish(_ result: Result<AppleProof, any Error>) {
        answered?(result)
        answered = nil
        held = nil
    }
}

extension AppleAsk: ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window ?? UIWindow() }

    func authorizationController(controller: ASAuthorizationController,
                                 didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let proof = AppleProof(credential, nonce: nonce) else {
            return finish(.failure(ASAuthorizationError(.invalidResponse)))
        }
        finish(.success(proof))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        finish(.failure(error))
    }
}

extension AppleProof {
    /// Nil when Apple left out the token.
    init?(_ credential: ASAuthorizationAppleIDCredential, nonce: AppleNonce) {
        guard let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        self.init(identityToken: token, nonce: nonce.raw, appleUser: credential.user,
                  authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) },
                  name: appleName(credential.fullName))
    }
}
#endif
