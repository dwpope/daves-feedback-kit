import Foundation
import Security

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

    private let accessGroup: String?
    private let lock = NSLock()
    /// Nil means no access group attribute, which is what tests on the Mac use.
    public init(accessGroup: String? = KeychainSharedStore.teamGroup) { self.accessGroup = accessGroup }

    public func pass() -> String? { lock.withLock { read(String.self, account: "pass") } }
    public func setPass(_ pass: String?) { lock.withLock { write(pass, account: "pass") } }
    public func card(siteId: String) -> SharedCard? { lock.withLock { read(SharedCard.self, account: "card.\(siteId)") } }
    public func setCard(_ card: SharedCard?, siteId: String) { lock.withLock { write(card, account: "card.\(siteId)") } }
    public func installed(siteId: String) -> InstalledRecord? { lock.withLock { read(InstalledRecord.self, account: "installed.\(siteId)") } }
    public func setInstalled(_ record: InstalledRecord?, siteId: String) { lock.withLock { write(record, account: "installed.\(siteId)") } }

    public func removeAll() {
        lock.withLock {
            var request = baseQuery()
            request[kSecReturnAttributes as String] = true
            request[kSecMatchLimit as String] = kSecMatchLimitAll
            var found: CFTypeRef?
            guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess,
                  let items = found as? [[String: Any]] else { return }
            for account in items.compactMap({ $0[kSecAttrAccount as String] as? String })
            where account == "pass" || account.hasPrefix("card.") {
                SecItemDelete(query(account: account) as CFDictionary)
            }
        }
    }

    private func baseQuery() -> [String: Any] {
        var request: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service]
        if let accessGroup { request[kSecAttrAccessGroup as String] = accessGroup }
        return request
    }

    private func query(account: String) -> [String: Any] {
        var request = baseQuery()
        request[kSecAttrAccount as String] = account
        return request
    }

    private func read<T: Decodable>(_ type: T.Type, account: String) -> T? {
        var request = query(account: account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? Self.decoder.decode(T.self, from: data)
    }

    /// Updates in place, adds when missing, and deletes for nil.
    private func write<T: Encodable>(_ value: T?, account: String) {
        guard let value else { SecItemDelete(query(account: account) as CFDictionary); return }
        guard let data = try? Self.encoder.encode(value) else { return }
        let changes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(query(account: account) as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var request = query(account: account)
        request.merge(changes) { _, new in new }
        SecItemAdd(request as CFDictionary, nil)
    }

    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
