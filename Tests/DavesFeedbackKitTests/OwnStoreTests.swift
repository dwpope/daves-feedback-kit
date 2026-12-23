import DavesFeedbackShared
import Foundation
import Security
import Testing
@testable import DavesFeedbackKit

struct OwnStoreTests {
    let sarah = KitAccount(token: "sarahs", personId: "sarah", name: "Sarah", appleUser: "a1")
    let first = UnfinishedJoin(appleUser: "a1", name: "Sarah", joinId: "j1")
    let second = UnfinishedJoin(appleUser: "a2", name: nil, joinId: "j2")

    /// Runs against the real Keychain under a service of its own, and leaves nothing behind.
    func withService(_ body: (String) -> Void) {
        let service = "com.dwpope.davesfeedbackkit.tests.\(UUID().uuidString)"
        defer {
            let box = KeychainBox(service: service, accessGroup: nil)
            for account in (try? box.accounts()) ?? [] { box.write(nil, account: account) }
        }
        body(service)
    }

    @Test func eachValueSurvivesANewKeychainStore() {
        withService { service in
            let store = KeychainOwnStore(service: service)
            #expect(try! store.account() == nil)
            #expect(store.endedTokens() == [])
            #expect(store.receipts() == [])
            #expect(store.setAccount(sarah))
            store.setUnfinished(first)
            store.addEndedToken("t1")
            store.addEndedToken("t2")
            store.addReceipt("r1")

            let next = KeychainOwnStore(service: service)
            #expect(try! next.account() == sarah)
            #expect(next.unfinished(appleUser: "a1") == first)
            #expect(next.endedTokens() == ["t1", "t2"])
            #expect(next.receipts() == ["r1"])

            #expect(next.setAccount(nil))
            next.clearUnfinished(appleUser: "a1")
            next.removeEndedToken("t1")
            next.removeEndedToken("t2")
            next.removeReceipt("r1")
            let last = KeychainOwnStore(service: service)
            #expect(try! last.account() == nil)
            #expect(last.unfinished(appleUser: "a1") == nil)
            #expect(last.endedTokens() == [])
            #expect(last.receipts() == [])
        }
    }

    @Test func unfinishedJoinsForTwoAppleIDsDoNotMix() {
        withService { service in
            for store in [KeychainOwnStore(service: service), MemoryOwnStore()] as [any OwnStoring] {
                store.setUnfinished(first)
                store.setUnfinished(second)
                #expect(store.unfinished(appleUser: "a1") == first)
                #expect(store.unfinished(appleUser: "a2") == second)
                store.clearUnfinished(appleUser: "a1")
                #expect(store.unfinished(appleUser: "a1") == nil)
                #expect(store.unfinished(appleUser: "a2") == second)
                store.clearUnfinished(appleUser: "a2")
            }
        }
    }

    @Test func addingAndRemovingChangesOneItemOnly() {
        withService { service in
            for store in [KeychainOwnStore(service: service), MemoryOwnStore()] as [any OwnStoring] {
                store.addEndedToken("t1")
                store.addEndedToken("t2")
                store.addEndedToken("t1")
                #expect(store.endedTokens() == ["t1", "t2"])
                store.removeEndedToken("t1")
                store.removeEndedToken("unknown")
                #expect(store.endedTokens() == ["t2"])
                store.addReceipt("r1")
                store.addReceipt("r2")
                store.removeReceipt("r2")
                #expect(store.receipts() == ["r1"])
                store.removeEndedToken("t2")
                store.removeReceipt("r1")
            }
        }
    }

    @Test func theAppsOwnGroupIsTheTeamAndTheBundleIdentifier() {
        #expect(KeychainOwnStore.accessGroup(bundleIdentifier: "com.dwpope.quant") == "FHC8TY7TG6.com.dwpope.quant")
        #expect(KeychainOwnStore.accessGroup(bundleIdentifier: nil) == nil)
        #expect(KeychainOwnStore.accessGroup(bundleIdentifier: "") == nil)
    }

    /// A Keychain that will not read while `locked`, as on a phone not yet unlocked since it started.
    final class LockableBytes: KeychainBytes, @unchecked Sendable {
        var locked = false
        var refusesWrites = false
        var items: [String: Data] = [:]
        func read(account: String) throws -> Data? {
            if locked { throw KeychainError(status: errSecInteractionNotAllowed) }
            return items[account]
        }
        func write(_ data: Data?, account: String) -> Bool {
            if refusesWrites { return false }
            items[account] = data
            return true
        }
    }

    @Test func aListThatCannotBeReadIsNeverWrittenOver() {
        let bytes = LockableBytes()
        let store = KeychainOwnStore(bytes: bytes)
        store.setUnfinished(first)
        store.addEndedToken("t1")
        store.addReceipt("r1")
        let before = bytes.items

        bytes.locked = true
        #expect(store.unfinished(appleUser: "a1") == nil)
        #expect(store.endedTokens() == [])
        #expect(store.receipts() == [])
        store.setUnfinished(second)
        store.clearUnfinished(appleUser: "a1")
        store.addEndedToken("t2")
        store.removeEndedToken("t1")
        store.addReceipt("r2")
        store.removeReceipt("r1")
        #expect(bytes.items == before)
        #expect(throws: KeychainError.self) { try store.account() }
    }

    @Test func setAccountSaysWhetherItWasKept() {
        let bytes = LockableBytes()
        let store = KeychainOwnStore(bytes: bytes)
        bytes.refusesWrites = true
        #expect(!store.setAccount(sarah))
        bytes.refusesWrites = false
        #expect(store.setAccount(sarah))
    }

    @Test func addingSaysWhetherItWasKept() {
        let bytes = LockableBytes()
        let store = KeychainOwnStore(bytes: bytes)
        #expect(store.addEndedToken("t1"))
        #expect(store.addReceipt("r1"))
        #expect(store.addReceipt("r1"))  // already there
        bytes.refusesWrites = true
        #expect(!store.addEndedToken("t2"))
        #expect(!store.addReceipt("r2"))
        bytes.refusesWrites = false
        bytes.locked = true
        #expect(!store.addEndedToken("t2"))
        #expect(!store.addReceipt("r2"))
    }
}
