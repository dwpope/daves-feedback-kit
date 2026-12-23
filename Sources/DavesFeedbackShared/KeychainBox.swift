import Foundation
import Security

/// What the Keychain said when it would not answer, such as `errSecInteractionNotAllowed` on a phone
/// not yet unlocked since it started.
public struct KeychainError: Error, Equatable, Sendable {
    public var status: OSStatus
    public init(status: OSStatus) { self.status = status }
}

/// The Keychain items of one service: a few bytes under each account name.
public struct KeychainBox: Sendable {
    private let service: String
    private let accessGroup: String?

    /// Nil means no access group attribute: iOS then uses the app's own, and so do tests on the Mac.
    public init(service: String, accessGroup: String?) {
        self.service = service
        self.accessGroup = accessGroup
    }

    /// Nil when there is nothing there. Throws when the Keychain can't say.
    public func read(account: String) throws -> Data? {
        var request = query(account: account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        return try copy(request) as? Data
    }

    /// Updates in place, adds when missing, and deletes for nil.
    public func write(_ data: Data?, account: String) {
        guard let data else { SecItemDelete(query(account: account) as CFDictionary); return }
        let changes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(query(account: account) as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var request = query(account: account)
        request.merge(changes) { _, new in new }
        SecItemAdd(request as CFDictionary, nil)
    }

    /// Every account with an item.
    public func accounts() throws -> [String] {
        var request = baseQuery()
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        let items = try copy(request) as? [[String: Any]] ?? []
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    private func copy(_ request: [String: Any]) throws -> CFTypeRef? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &found)
        switch status {
        case errSecSuccess: return found
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    private func baseQuery() -> [String: Any] {
        var request: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let accessGroup { request[kSecAttrAccessGroup as String] = accessGroup }
        return request
    }

    private func query(account: String) -> [String: Any] {
        var request = baseQuery()
        request[kSecAttrAccount as String] = account
        return request
    }
}
