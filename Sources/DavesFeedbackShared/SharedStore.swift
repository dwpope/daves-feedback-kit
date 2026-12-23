import Foundation

/// Everything the apps and Dave's Feedback share on one phone.
public protocol SharedStoring: Sendable {
    func pass() -> String?
    func setPass(_ pass: String?)
    func card(siteId: String) -> SharedCard?
    func setCard(_ card: SharedCard?, siteId: String)
    func installed(siteId: String) -> InstalledRecord?
    func setInstalled(_ record: InstalledRecord?, siteId: String)
    /// Removes the pass and every card. Installed records stay.
    func removeAll()
}

/// Keeps everything in memory. For tests and previews.
public final class MemorySharedStore: SharedStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var passValue: String?
    private var cards: [String: SharedCard] = [:]
    private var records: [String: InstalledRecord] = [:]
    public init() {}

    public func pass() -> String? { lock.withLock { passValue } }
    public func setPass(_ pass: String?) { lock.withLock { passValue = pass } }
    public func card(siteId: String) -> SharedCard? { lock.withLock { cards[siteId] } }
    public func setCard(_ card: SharedCard?, siteId: String) { lock.withLock { cards[siteId] = card } }
    public func installed(siteId: String) -> InstalledRecord? { lock.withLock { records[siteId] } }
    public func setInstalled(_ record: InstalledRecord?, siteId: String) { lock.withLock { records[siteId] = record } }
    public func removeAll() { lock.withLock { passValue = nil; cards = [:] } }
}

/// Keeps everything in the Keychain, as JSON, in one access group shared by the apps.
public final class KeychainSharedStore: SharedStoring, @unchecked Sendable {
    public static let teamGroup = "FHC8TY7TG6.com.dwpope.shared"
    static let service = "com.dwpope.shared"

    private let box: KeychainBox
    private let lock = NSLock()
    /// Nil means no access group attribute, which is what tests on the Mac use.
    public init(accessGroup: String? = KeychainSharedStore.teamGroup) {
        box = KeychainBox(service: Self.service, accessGroup: accessGroup)
    }

    public func pass() -> String? { lock.withLock { read(String.self, account: "pass") } }
    public func setPass(_ pass: String?) { lock.withLock { write(pass, account: "pass") } }
    public func card(siteId: String) -> SharedCard? { lock.withLock { read(SharedCard.self, account: "card.\(siteId)") } }
    public func setCard(_ card: SharedCard?, siteId: String) { lock.withLock { write(card, account: "card.\(siteId)") } }
    public func installed(siteId: String) -> InstalledRecord? { lock.withLock { read(InstalledRecord.self, account: "installed.\(siteId)") } }
    public func setInstalled(_ record: InstalledRecord?, siteId: String) { lock.withLock { write(record, account: "installed.\(siteId)") } }

    public func removeAll() {
        lock.withLock {
            for account in (try? box.accounts()) ?? [] where account == "pass" || account.hasPrefix("card.") {
                box.write(nil, account: account)
            }
        }
    }

    private func read<T: Decodable>(_ type: T.Type, account: String) -> T? {
        guard let data = try? box.read(account: account) else { return nil }
        return try? Self.decoder.decode(T.self, from: data)
    }

    /// Deletes for nil.
    private func write<T: Encodable>(_ value: T?, account: String) {
        guard let value else { box.write(nil, account: account); return }
        guard let data = try? Self.encoder.encode(value) else { return }
        box.write(data, account: account)
    }

    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
