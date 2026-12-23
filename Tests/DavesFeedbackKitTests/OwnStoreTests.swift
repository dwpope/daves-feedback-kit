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
            #expect(store.account() == nil)
            #expect(store.endedTokens() == [])
            #expect(store.receipts() == [])
            store.setAccount(sarah)
            store.setUnfinished(first)
            store.setEndedTokens(["t1", "t2"])
            store.setReceipts(["r1"])

            let next = KeychainOwnStore(service: service)
            #expect(next.account() == sarah)
            #expect(next.unfinished(appleUser: "a1") == first)
            #expect(next.endedTokens() == ["t1", "t2"])
            #expect(next.receipts() == ["r1"])

            next.setAccount(nil)
            next.clearUnfinished(appleUser: "a1")
            next.setEndedTokens([])
            next.setReceipts([])
            let last = KeychainOwnStore(service: service)
            #expect(last.account() == nil)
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

    /// A Keychain that will not read while `locked`, as on a phone not yet unlocked since it started.
    final class LockableBytes: KeychainBytes, @unchecked Sendable {
        var locked = false
        var items: [String: Data] = [:]
        func read(account: String) throws -> Data? {
            if locked { throw KeychainError(status: errSecInteractionNotAllowed) }
            return items[account]
        }
        func write(_ data: Data?, account: String) { items[account] = data }
    }

    @Test func aListThatCannotBeReadIsNeverWrittenOver() {
        let bytes = LockableBytes()
        let store = KeychainOwnStore(bytes: bytes)
        store.setUnfinished(first)
        store.setEndedTokens(["t1"])
        store.setReceipts(["r1"])
        let before = bytes.items

        bytes.locked = true
        #expect(store.unfinished(appleUser: "a1") == nil)
        #expect(store.endedTokens() == [])
        #expect(store.receipts() == [])
        store.setUnfinished(second)
        store.clearUnfinished(appleUser: "a1")
        store.setEndedTokens(["t2"])
        store.setEndedTokens([])
        store.setReceipts(["r2"])
        #expect(bytes.items == before)
    }
}
