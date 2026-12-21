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

    public enum Kind: String, Codable, Sendable { case comment, idea }

    public init(id: String, siteId: String, buildId: String, appBuild: String, text: String, pin: Pin?,
                device: Device, createdAt: String, kind: Kind = .comment) {
        self.id = id; self.siteId = siteId; self.buildId = buildId; self.appBuild = appBuild
        self.text = text; self.pin = pin; self.device = device; self.createdAt = createdAt; self.kind = kind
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
                  kind: (try? c.decodeIfPresent(String.self, forKey: .kind)).flatMap(Kind.init(rawValue:)) ?? .comment)
    }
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
        let data = try await perform("GET", "api/apps/\(siteId)/card")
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
        let body = try JSONEncoder().encode(Body(comment: comment))
        _ = try await perform("PUT", "api/comments/\(comment.id)", body: body, contentType: "application/json")
    }

    /// The service only takes a JPEG here, as it does from Dave's Feedback.
    public func sendScreenshot(id: String, jpeg: Data) async throws {
        _ = try await perform("PUT", "api/comments/\(id)/screenshot", body: jpeg, contentType: "image/jpeg")
    }

    private func perform(_ method: String, _ path: String, body: Data? = nil, contentType: String? = nil) async throws -> Data {
        guard let token = pass(), !token.isEmpty else { throw KitError.needsJoin }
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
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
        case 401, 403: throw KitError.needsJoin
        case 408, 429: throw KitError.server(status: http.statusCode)
        case 400..<500: throw KitError.rejected(status: http.statusCode)
        default: throw KitError.server(status: http.statusCode)
        }
    }
}
