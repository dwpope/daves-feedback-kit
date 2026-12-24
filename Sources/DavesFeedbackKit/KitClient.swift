import DavesFeedbackShared
import Foundation

public enum KitError: Error, Equatable, Sendable {
    /// There is no pass, or the service will not take it: the guest has to join through Dave's Feedback.
    case needsJoin
    /// No connection, or it dropped.
    case offline
    /// The service will never take this one (a 400 and the like). Retrying will not help.
    case rejected(status: Int)
    /// The service had a problem, or the answer was unreadable. Worth retrying later.
    case server(status: Int)
    /// Dave has not opened this app to them, or has taken it away.
    case noAccess
    /// Dave has blocked their Apple ID.
    case blocked
    /// There is no account to delete.
    case noAccount
}

/// A comment written inside a test app. Sent as Dave's Feedback's own `NewComment` with `element` and `askText` null.
public struct KitComment: Codable, Equatable, Sendable {
    public struct Pin: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }
    public struct Device: Codable, Equatable, Sendable {
        public var model: String
        public var os: String
        public init(model: String, os: String) { self.model = model; self.os = os }
    }

    /// A lower-case UUID, made on the phone, so a retry is the same comment.
    public var id: String
    public var siteId: String
    public var buildId: String
    public var appBuild: String
    public var text: String
    public var pin: Pin?
    public var device: Device
    /// ISO 8601 with milliseconds, in UTC.
    public var createdAt: String
    /// A comment on what is there, or an idea for the future.
    public var kind: Kind
    /// Whose sign-in it was written under: the person's id, or nil for the shared pass (and for anything kit 1.0
    /// or 1.1 queued). Kept on the phone, never sent.
    public var sender: String?

    public enum Kind: String, Codable, Sendable { case comment, idea }

    public init(id: String, siteId: String, buildId: String, appBuild: String, text: String, pin: Pin?,
                device: Device, createdAt: String, kind: Kind = .comment, sender: String? = nil) {
        self.id = id; self.siteId = siteId; self.buildId = buildId; self.appBuild = appBuild
        self.text = text; self.pin = pin; self.device = device; self.createdAt = createdAt; self.kind = kind; self.sender = sender
    }
}

extension KitComment {
    /// `kind` is absent in what kit 1.0 queued, and means a comment. A kind this version doesn't know also
    /// reads as a comment, so the outbox never drops a queued comment.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), siteId: try c.decode(String.self, forKey: .siteId),
                  buildId: try c.decode(String.self, forKey: .buildId), appBuild: try c.decode(String.self, forKey: .appBuild),
                  text: try c.decode(String.self, forKey: .text), pin: try c.decodeIfPresent(Pin.self, forKey: .pin),
                  device: try c.decode(Device.self, forKey: .device), createdAt: try c.decode(String.self, forKey: .createdAt),
                  kind: (try? c.decodeIfPresent(String.self, forKey: .kind)).flatMap(Kind.init(rawValue:)) ?? .comment,
                  sender: try c.decodeIfPresent(String.self, forKey: .sender))
    }
}

/// What a test app sends to join with an Apple ID. Apple was given the hash of `nonce`; `name` is only there the first time.
public struct AppleJoin: Encodable, Equatable, Sendable {
    public var identityToken: String
    public var nonce: String
    public var authorizationCode: String?
    public var name: String?
    public var deviceName: String
    public var joinId: String

    public init(identityToken: String, nonce: String, authorizationCode: String?, name: String?,
                deviceName: String, joinId: String) {
        self.identityToken = identityToken; self.nonce = nonce; self.authorizationCode = authorizationCode
        self.name = name; self.deviceName = deviceName; self.joinId = joinId
    }
}

/// The comment pass that joining gives a test app.
public struct JoinedApp: Decodable, Equatable, Sendable {
    public struct Person: Decodable, Equatable, Sendable {
        public var id: String
        public var name: String
    }

    public var token: String
    public var person: Person
    public var siteId: String
}

/// The service's word that an account will be deleted. The receipt has no name in it.
public struct DeletionAsked: Codable, Equatable, Sendable {
    public var receipt: String
    public var deletesBy: String
}

/// Talks to the Dave's Feedback service with the guest's comment pass. Plain Foundation, so it also runs on the Mac.
public struct KitClient: Sendable {
    private let session: URLSession
    private let pass: @Sendable () -> String?
    private let base: URL

    public init(session: URLSession = .shared, pass: @escaping @Sendable () -> String?, base: URL = KitConfig.serviceURL) {
        self.session = session
        self.pass = pass
        self.base = base
    }

    /// The wire shape: every field `NewComment` has, with nulls written out.
    private struct Body: Encodable {
        let comment: KitComment
        enum Keys: String, CodingKey { case siteId, buildId, text, pin, element, askText, device, createdAt, appBuild, kind }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(comment.siteId, forKey: .siteId)
            try c.encode(comment.buildId, forKey: .buildId)
            try c.encode(comment.text, forKey: .text)
            try c.encode(comment.pin, forKey: .pin)
            try c.encodeNil(forKey: .element)
            try c.encodeNil(forKey: .askText)
            try c.encode(comment.device, forKey: .device)
            try c.encode(comment.createdAt, forKey: .createdAt)
            try c.encode(comment.appBuild, forKey: .appBuild)
            try c.encode(comment.kind, forKey: .kind)
        }
    }

    private struct CardAnswer: Decodable {
        struct Card: Decodable { let note: String; let asks: [String]; let updatedAt: String }
        struct Latest: Decodable { let buildId: String; let appBuild: String }
        let siteId: String
        let card: Card?
        let latest: Latest?
        let currentBuildId: String?
    }

    /// The card Dave wrote for this app. With no card but a build, a note-less card, so the app can still comment.
    /// Nil only when there is neither a card nor any build.
    public func fetchCard(siteId: String) async throws -> SharedCard? {
        try await fetchCard(siteId: siteId, token: signedIn(pass()))
    }

    /// The same, with this sign-in in place of the shared pass.
    public func fetchCard(siteId: String, token: String) async throws -> SharedCard? {
        let data = try await perform("GET", "api/apps/\(siteId)/card", token: signedIn(token))
        guard let answer = try? JSONDecoder().decode(CardAnswer.self, from: data) else { throw KitError.server(status: 200) }
        let buildId = answer.latest?.buildId ?? answer.currentBuildId
        guard let card = answer.card else {
            guard buildId != nil else { return nil }
            return SharedCard(note: "", asks: [], updatedAt: "", latestAppBuild: answer.latest?.appBuild,
                              latestBuildId: buildId, siteId: answer.siteId)
        }
        return SharedCard(note: card.note, asks: card.asks, updatedAt: card.updatedAt,
                          latestAppBuild: answer.latest?.appBuild, latestBuildId: buildId, siteId: answer.siteId)
    }

    /// 201 (new), 200 (already there) and 200 `{deleted:true}` (the guest deleted it meanwhile) all mean it is done.
    public func sendComment(_ comment: KitComment) async throws {
        try await sendComment(comment, token: signedIn(pass()))
    }

    public func sendComment(_ comment: KitComment, token: String) async throws {
        let body = try JSONEncoder().encode(Body(comment: comment))
        _ = try await perform("PUT", "api/comments/\(comment.id)", token: signedIn(token),
                              body: body, contentType: "application/json")
    }

    /// The service only takes a JPEG here, as it does from Dave's Feedback.
    public func sendScreenshot(id: String, jpeg: Data) async throws {
        try await sendScreenshot(id: id, jpeg: jpeg, token: signedIn(pass()))
    }

    public func sendScreenshot(id: String, jpeg: Data, token: String) async throws {
        _ = try await perform("PUT", "api/comments/\(id)/screenshot", token: signedIn(token),
                              body: jpeg, contentType: "image/jpeg")
    }

    // MARK: Ideas

    /// The backlog this app uses. Votes marked as theirs are those of the sign-in's person.
    func fetchIdeas(siteId: String, token: String) async throws -> KitIdeas {
        try read(KitIdeas.self, from: await perform("GET", "api/sites/\(siteId)/backlog", token: signedIn(token)))
    }

    /// Votes, or takes the vote back. Doing either twice changes nothing.
    func setVote(_ on: Bool, idea: String, token: String) async throws -> KitIdea {
        struct Answer: Decodable { let idea: KitIdea }
        let data = try await perform(on ? "PUT" : "DELETE", "api/ideas/\(idea)/vote", token: signedIn(token))
        return try read(Answer.self, from: data).idea
    }

    // MARK: Sign in with Apple

    private struct KindAnswer: Decodable { let kind: String }

    /// Never sends a pass. Only a comment pass will do: a session here would be far more than a test app may hold.
    public func join(_ body: AppleJoin) async throws -> JoinedApp {
        let data = try await perform("POST", "api/join/apple", token: nil,
                                     body: JSONEncoder().encode(body), contentType: "application/json")
        guard try read(KindAnswer.self, from: data).kind == "pass" else { throw KitError.server(status: 200) }
        return try read(JoinedApp.self, from: data)
    }

    public func signOut(token: String) async throws {
        _ = try await perform("POST", "api/sign-out", token: signedIn(token))
    }

    public func askToDelete(token: String) async throws -> DeletionAsked {
        let data = try await perform("POST", "api/my/account/delete", token: signedIn(token))
        return try read(DeletionAsked.self, from: data)
    }

    /// For someone with no sign-in to ask with, such as someone blocked.
    public func askToDelete(identityToken: String, nonce: String) async throws -> DeletionAsked {
        let body = try JSONEncoder().encode(["identityToken": identityToken, "nonce": nonce])
        let data = try await perform("POST", "api/account/delete/apple", token: nil,
                                     body: body, contentType: "application/json")
        return try read(DeletionAsked.self, from: data)
    }

    public func isDeleted(receipt: String) async throws -> Bool {
        struct Status: Decodable { let done: Bool }
        let data = try await perform("GET", "api/deletions/\(receipt)", token: nil)
        return try read(Status.self, from: data).done
    }

    // MARK: Requests

    private func signedIn(_ token: String?) throws -> String {
        guard let token, !token.isEmpty else { throw KitError.needsJoin }
        return token
    }

    private func read<Answer: Decodable>(_ type: Answer.Type, from data: Data) throws -> Answer {
        guard let answer = try? JSONDecoder().decode(type, from: data) else { throw KitError.server(status: 200) }
        return answer
    }

    /// With no token, nothing says who is asking.
    private func perform(_ method: String, _ path: String, token: String?, body: Data? = nil,
                         contentType: String? = nil) async throws -> Data {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is URLError {
            throw KitError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw KitError.server(status: 0) }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw KitError.needsJoin
        case 403:
            switch Self.errorCode(data) {
            case "no_access": throw KitError.noAccess
            case "blocked": throw KitError.blocked
            default: throw KitError.needsJoin
            }
        case 404 where Self.errorCode(data) == "no_account": throw KitError.noAccount
        case 408, 429: throw KitError.server(status: http.statusCode)
        case 400..<500: throw KitError.rejected(status: http.statusCode)
        default: throw KitError.server(status: http.statusCode)
        }
    }

    /// The `code` in `{"error":{"code":…}}`, if the answer has one.
    private static func errorCode(_ data: Data) -> String? {
        struct Refusal: Decodable {
            struct Reason: Decodable { let code: String }
            let error: Reason
        }
        return (try? JSONDecoder().decode(Refusal.self, from: data))?.error.code
    }
}
