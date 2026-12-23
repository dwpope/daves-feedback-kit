import DavesFeedbackShared
import Testing
@testable import DavesFeedbackKit

struct KitPassesTests {
    let sarah = KitAccount(token: "sarahs", personId: "sarah", name: "Sarah", appleUser: "a1")
    let tom = KitAccount(token: "toms", personId: "tom", name: "Tom", appleUser: "a2")

    func stores() -> (MemoryOwnStore, MemorySharedStore) {
        let own = MemoryOwnStore()
        let shared = MemorySharedStore()
        shared.setPass("shared")
        return (own, shared)
    }

    @Test func theAppsOwnSignInBeatsTheSharedPass() {
        let (own, shared) = stores()
        own.setAccount(sarah)
        let passes = KitPasses(own: own, shared: shared, signInWithApple: true)
        #expect(passes.current() == .init(token: "sarahs", sender: "sarah"))
    }

    @Test func withNoSignInOfItsOwnTheSharedPassIsUsed() {
        let (own, shared) = stores()
        let passes = KitPasses(own: own, shared: shared, signInWithApple: true)
        #expect(passes.current() == .init(token: "shared", sender: nil))
        shared.setPass(nil)
        #expect(passes.current() == nil)
    }

    @Test func withTheSettingOffTheAppsOwnSignInIsIgnored() {
        let (own, shared) = stores()
        own.setAccount(sarah)
        let passes = KitPasses(own: own, shared: shared, signInWithApple: false)
        #expect(passes.current() == .init(token: "shared", sender: nil))
        #expect(passes.token(for: "sarah") == nil)
        #expect(passes.token(for: nil) == "shared")
    }

    @Test func anAccountThatCannotBeReadGivesNoPassRatherThanTheSharedOne() {
        let bytes = OwnStoreTests.LockableBytes()
        let shared = MemorySharedStore()
        shared.setPass("shared")
        let passes = KitPasses(own: KeychainOwnStore(bytes: bytes), shared: shared, signInWithApple: true)
        #expect(passes.current() == .init(token: "shared", sender: nil))
        bytes.locked = true
        #expect(passes.current() == nil)
        #expect(passes.token(for: "sarah") == nil)
        #expect(passes.token(for: nil) == "shared")
        let off = KitPasses(own: KeychainOwnStore(bytes: bytes), shared: shared, signInWithApple: false)
        #expect(off.current() == .init(token: "shared", sender: nil))
    }

    @Test func aTokenIsOnlyEverItsOwnSenders() {
        let (own, shared) = stores()
        let passes = KitPasses(own: own, shared: shared, signInWithApple: true)
        own.setAccount(sarah)
        #expect(passes.token(for: "sarah") == "sarahs")
        #expect(passes.token(for: nil) == "shared")
        own.setAccount(tom)
        #expect(passes.token(for: "sarah") == nil)
        #expect(passes.token(for: "tom") == "toms")
        #expect(passes.token(for: nil) == "shared")
        shared.setPass(nil)
        #expect(passes.token(for: nil) == nil)
    }
}
