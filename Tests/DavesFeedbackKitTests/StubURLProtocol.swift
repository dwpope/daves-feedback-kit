import Foundation

/// A request as the stub saw it.
struct SeenRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

/// Answers every request from a queue of canned replies, and records what was asked. Each test makes its own
/// `StubNetwork`, whose session is the only way to reach it, so tests can run side by side.
final class StubNetwork: @unchecked Sendable {
    enum Reply {
        case status(Int, String)
        case failure(URLError.Code)
    }

    private let lock = NSLock()
    private var replies: [Reply] = []
    private var seenRequests: [SeenRequest] = []
    private let key = UUID().uuidString

    /// Runs on the loading thread before a request is answered, so a test can act while it is in flight.
    var whileInFlight: (@Sendable (SeenRequest) -> Void)? {
        get { lock.withLock { hook } }
        set { lock.withLock { hook = newValue } }
    }
    private var hook: (@Sendable (SeenRequest) -> Void)?

    /// Runs `work` to its end while the next request to `path` is in flight. It may make requests of its own, whose
    /// replies are then queued first. (`whileInFlight` can't: it holds up every request.)
    func during(_ path: String, _ work: @escaping @Sendable () async -> Void) {
        lock.withLock { meanwhile = (path, work) }
    }
    private var meanwhile: (path: String, work: @Sendable () async -> Void)?

    fileprivate func workDuring(_ path: String?) -> (@Sendable () async -> Void)? {
        lock.withLock {
            guard let found = meanwhile, found.path == path else { return nil }
            meanwhile = nil
            return found.work
        }
    }

    var seen: [SeenRequest] { lock.withLock { seenRequests } }

    func queue(_ reply: Reply...) { lock.withLock { replies.append(contentsOf: reply) } }

    var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Stub": key]
        StubURLProtocol.register(key, self)
        return URLSession(configuration: config)
    }

    fileprivate func answer(_ request: URLRequest) -> Reply {
        let seenRequest = SeenRequest(
            method: request.httpMethod ?? "",
            path: request.url?.path ?? "",
            headers: request.allHTTPHeaderFields ?? [:],
            body: StubURLProtocol.body(of: request))
        whileInFlight?(seenRequest)
        return lock.withLock {
            seenRequests.append(seenRequest)
            return replies.isEmpty ? .status(500, "{}") : replies.removeFirst()
        }
    }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var networks: [String: StubNetwork] = [:]

    static func register(_ key: String, _ network: StubNetwork) { lock.withLock { networks[key] = network } }

    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "X-Stub") ?? ""
        guard let network = Self.lock.withLock({ Self.networks[key] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        guard let work = network.workDuring(request.url?.path) else { return reply(from: network) }
        // Answered from this thread's run loop, as a URLProtocol must, but without blocking it meanwhile.
        let loop = LoadingLoop(loop: CFRunLoopGetCurrent())
        Task.detached { @Sendable in
            await work()
            loop.perform { self.reply(from: network) }
        }
    }

    /// Run loops may be used from any thread, though the compiler can't know it.
    private struct LoadingLoop: @unchecked Sendable {
        let loop: CFRunLoop
        func perform(_ block: @escaping @Sendable () -> Void) {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, block)
            CFRunLoopWakeUp(loop)
        }
    }

    private func reply(from network: StubNetwork) {
        switch network.answer(request) {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .status(let status, let body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
