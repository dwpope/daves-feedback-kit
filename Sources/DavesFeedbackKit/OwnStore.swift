import DavesFeedbackShared
import Foundation

/// This app's own sign-in, made with Apple.
public struct KitAccount: Codable, Equatable, Sendable {
    public var token: String
    public var personId: String
    public var name: String
    public var appleUser: String

    public init(token: String, personId: String, name: String, appleUser: String) {
        self.token = token; self.personId = personId; self.name = name; self.appleUser = appleUser
    }
}

/// A join that may not have reached the service. Apple gives the name only once, so it is kept for the next try.
public struct UnfinishedJoin: Codable, Equatable, Sendable {
    public var appleUser: String
    public var name: String?
    public var joinId: String

    public init(appleUser: String, name: String?, joinId: String) {
        self.appleUser = appleUser; self.name = name; self.joinId = joinId
    }
}

/// What one app keeps about its own sign-in. None of it is shared with other apps.
public protocol OwnStoring: Sendable {
    func account() -> KitAccount?
    func setAccount(_ account: KitAccount?)
    func unfinished(appleUser: String) -> UnfinishedJoin?
    func setUnfinished(_ join: UnfinishedJoin)
    func clearUnfinished(appleUser: String)
    /// Sign-outs the service has not heard about yet.
    func endedTokens() -> [String]
    func setEndedTokens(_ tokens: [String])
    /// Deletions asked for and not yet done.
    func receipts() -> [String]
    func setReceipts(_ receipts: [String])
}

/// Keeps everything in memory. For tests and previews.
public final class MemoryOwnStore: OwnStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var accountValue: KitAccount?
    private var joins: [String: UnfinishedJoin] = [:]
    private var tokens: [String] = []
    private var receiptValues: [String] = []
    public init() {}

    public func account() -> KitAccount? { lock.withLock { accountValue } }
    public func setAccount(_ account: KitAccount?) { lock.withLock { accountValue = account } }
    public func unfinished(appleUser: String) -> UnfinishedJoin? { lock.withLock { joins[appleUser] } }
    public func setUnfinished(_ join: UnfinishedJoin) { lock.withLock { joins[join.appleUser] = join } }
    public func clearUnfinished(appleUser: String) { lock.withLock { joins[appleUser] = nil } }
    public func endedTokens() -> [String] { lock.withLock { tokens } }
    public func setEndedTokens(_ tokens: [String]) { lock.withLock { self.tokens = tokens } }
    public func receipts() -> [String] { lock.withLock { receiptValues } }
    public func setReceipts(_ receipts: [String]) { lock.withLock { receiptValues = receipts } }
}

/// The Keychain calls `KeychainOwnStore` makes, so a test can stand in a Keychain that is locked.
protocol KeychainBytes: Sendable {
    func read(account: String) throws -> Data?
    func write(_ data: Data?, account: String)
}

extension KeychainBox: KeychainBytes {}

/// Keeps everything in the app's own Keychain, as JSON. Never cached, so every read is what is there now.
public final class KeychainOwnStore: OwnStoring, @unchecked Sendable {
    private let bytes: any KeychainBytes
    private let lock = NSLock()

    public convenience init(service: String = "com.dwpope.davesfeedbackkit.own") {
        self.init(bytes: KeychainBox(service: service, accessGroup: nil))
    }

    init(bytes: any KeychainBytes) { self.bytes = bytes }

    public func account() -> KitAccount? { lock.withLock { try? read(KitAccount.self, "account") } }
    public func setAccount(_ account: KitAccount?) { lock.withLock { write(account, "account") } }

    public func unfinished(appleUser: String) -> UnfinishedJoin? { lock.withLock { (try? joins())?[appleUser] } }
    public func setUnfinished(_ join: UnfinishedJoin) { changeJoins { $0[join.appleUser] = join } }
    public func clearUnfinished(appleUser: String) { changeJoins { $0[appleUser] = nil } }

    public func endedTokens() -> [String] { list("endedTokens") }
    public func setEndedTokens(_ tokens: [String]) { setList(tokens, "endedTokens") }
    public func receipts() -> [String] { list("receipts") }
    public func setReceipts(_ receipts: [String]) { setList(receipts, "receipts") }

    private func list(_ account: String) -> [String] {
        lock.withLock { (try? read([String].self, account)) ?? [] }
    }

    // A list that can't be read just now looks empty to whoever asked, so it must not be written over.

    private func setList(_ values: [String], _ account: String) {
        lock.withLock {
            guard isReadable(account) else { return }
            write(values.isEmpty ? nil : values, account)
        }
    }

    private func changeJoins(_ change: (inout [String: UnfinishedJoin]) -> Void) {
        lock.withLock {
            guard var all = try? joins() else { return }
            change(&all)
            write(all.isEmpty ? nil : all, "unfinished")
        }
    }

    private func joins() throws -> [String: UnfinishedJoin] {
        try read([String: UnfinishedJoin].self, "unfinished") ?? [:]
    }

    private func isReadable(_ account: String) -> Bool {
        do { _ = try bytes.read(account: account); return true } catch { return false }
    }

    /// Nil when there is nothing there, or nothing that makes sense. Throws when the Keychain can't say.
    private func read<T: Decodable>(_ type: T.Type, _ account: String) throws -> T? {
        guard let data = try bytes.read(account: account) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T?, _ account: String) {
        guard let value else { bytes.write(nil, account: account); return }
        guard let data = try? JSONEncoder().encode(value) else { return }
        bytes.write(data, account: account)
    }
}
