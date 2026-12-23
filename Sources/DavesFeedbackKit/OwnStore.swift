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
    /// Nil when there is none. Throws when it can't be read just now, which is not the same thing.
    func account() throws -> KitAccount?
    /// False when it was not kept.
    @discardableResult
    func setAccount(_ account: KitAccount?) -> Bool
    func unfinished(appleUser: String) -> UnfinishedJoin?
    func setUnfinished(_ join: UnfinishedJoin)
    func clearUnfinished(appleUser: String)
    /// Sign-outs the service has not heard about yet.
    func endedTokens() -> [String]
    /// False when it was not kept.
    @discardableResult
    func addEndedToken(_ token: String) -> Bool
    func removeEndedToken(_ token: String)
    /// Deletions asked for and not yet done.
    func receipts() -> [String]
    /// False when it was not kept.
    @discardableResult
    func addReceipt(_ receipt: String) -> Bool
    func removeReceipt(_ receipt: String)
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
    @discardableResult
    public func setAccount(_ account: KitAccount?) -> Bool { lock.withLock { accountValue = account; return true } }
    public func unfinished(appleUser: String) -> UnfinishedJoin? { lock.withLock { joins[appleUser] } }
    public func setUnfinished(_ join: UnfinishedJoin) { lock.withLock { joins[join.appleUser] = join } }
    public func clearUnfinished(appleUser: String) { lock.withLock { joins[appleUser] = nil } }
    public func endedTokens() -> [String] { lock.withLock { tokens } }
    @discardableResult
    public func addEndedToken(_ token: String) -> Bool {
        lock.withLock { if !tokens.contains(token) { tokens.append(token) } }
        return true
    }
    public func removeEndedToken(_ token: String) { lock.withLock { tokens.removeAll { $0 == token } } }
    public func receipts() -> [String] { lock.withLock { receiptValues } }
    @discardableResult
    public func addReceipt(_ receipt: String) -> Bool {
        lock.withLock { if !receiptValues.contains(receipt) { receiptValues.append(receipt) } }
        return true
    }
    public func removeReceipt(_ receipt: String) { lock.withLock { receiptValues.removeAll { $0 == receipt } } }
}

/// The Keychain calls `KeychainOwnStore` makes, so a test can stand in a Keychain that is locked.
protocol KeychainBytes: Sendable {
    func read(account: String) throws -> Data?
    @discardableResult
    func write(_ data: Data?, account: String) -> Bool
}

extension KeychainBox: KeychainBytes {}

/// Keeps everything in the app's own Keychain, as JSON. Never cached, so every read is what is there now.
public final class KeychainOwnStore: OwnStoring, @unchecked Sendable {
    private let bytes: any KeychainBytes
    private let lock = NSLock()

    public convenience init(service: String = "com.dwpope.davesfeedbackkit.own") {
        #if os(iOS)
        let group = Self.accessGroup(bundleIdentifier: Bundle.main.bundleIdentifier)
        #else
        let group: String? = nil
        #endif
        self.init(bytes: KeychainBox(service: service, accessGroup: group))
    }

    /// The app's own group, named so that it never depends on the order of the app's Keychain groups.
    static func accessGroup(bundleIdentifier: String?) -> String? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        let team = KeychainSharedStore.teamGroup.prefix { $0 != "." }
        return "\(team).\(bundleIdentifier)"
    }

    init(bytes: any KeychainBytes) { self.bytes = bytes }

    public func account() throws -> KitAccount? { try lock.withLock { try read(KitAccount.self, "account") } }
    @discardableResult
    public func setAccount(_ account: KitAccount?) -> Bool { lock.withLock { write(account, "account") } }

    public func unfinished(appleUser: String) -> UnfinishedJoin? { lock.withLock { (try? joins())?[appleUser] } }
    public func setUnfinished(_ join: UnfinishedJoin) { changeJoins { $0[join.appleUser] = join } }
    public func clearUnfinished(appleUser: String) { changeJoins { $0[appleUser] = nil } }

    public func endedTokens() -> [String] { list("endedTokens") }
    @discardableResult
    public func addEndedToken(_ token: String) -> Bool {
        changeList("endedTokens") { if !$0.contains(token) { $0.append(token) } }
    }
    public func removeEndedToken(_ token: String) { changeList("endedTokens") { $0.removeAll { $0 == token } } }
    public func receipts() -> [String] { list("receipts") }
    @discardableResult
    public func addReceipt(_ receipt: String) -> Bool {
        changeList("receipts") { if !$0.contains(receipt) { $0.append(receipt) } }
    }
    public func removeReceipt(_ receipt: String) { changeList("receipts") { $0.removeAll { $0 == receipt } } }

    private func list(_ account: String) -> [String] {
        lock.withLock { (try? read([String].self, account)) ?? [] }
    }

    // A list that can't be read just now looks empty to whoever asked, so it must not be written over.

    /// False when the change was not kept.
    @discardableResult
    private func changeList(_ account: String, _ change: (inout [String]) -> Void) -> Bool {
        lock.withLock {
            guard var values = try? read([String].self, account) ?? [] else { return false }
            change(&values)
            return write(values.isEmpty ? nil : values, account)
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

    /// Nil when there is nothing there, or nothing that makes sense. Throws when the Keychain can't say.
    private func read<T: Decodable>(_ type: T.Type, _ account: String) throws -> T? {
        guard let data = try bytes.read(account: account) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    private func write<T: Encodable>(_ value: T?, _ account: String) -> Bool {
        guard let value else { return bytes.write(nil, account: account) }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return bytes.write(data, account: account)
    }
}
