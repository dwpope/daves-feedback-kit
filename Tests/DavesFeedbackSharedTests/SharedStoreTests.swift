import Foundation
import Testing
@testable import DavesFeedbackShared

struct SharedStoreTests {
    let card = SharedCard(note: "Try the new map", asks: ["Is it clear?"], updatedAt: "2026-12-18T10:00:00Z",
                          latestAppBuild: "12", latestBuildId: "b1", siteId: "s1")
    let installed = InstalledRecord(appBuild: "12", launchedAt: Date(timeIntervalSince1970: 1_000))

    @Test func passRoundTrips() {
        let store = MemorySharedStore()
        #expect(store.pass() == nil)
        store.setPass("abc")
        #expect(store.pass() == "abc")
        store.setPass(nil)
        #expect(store.pass() == nil)
    }
    @Test func cardRoundTripsPerSite() {
        let store = MemorySharedStore()
        store.setCard(card, siteId: "s1")
        #expect(store.card(siteId: "s1") == card)
        #expect(store.card(siteId: "s2") == nil)
        store.setCard(nil, siteId: "s1")
        #expect(store.card(siteId: "s1") == nil)
    }
    @Test func installedRoundTripsPerSite() {
        let store = MemorySharedStore()
        store.setInstalled(installed, siteId: "s1")
        #expect(store.installed(siteId: "s1") == installed)
        #expect(store.installed(siteId: "s2") == nil)
    }
    @Test func removeAllClearsPassAndCardsButKeepsInstalled() {
        let store = MemorySharedStore()
        store.setPass("abc")
        store.setCard(card, siteId: "s1")
        store.setCard(card, siteId: "s2")
        store.setInstalled(installed, siteId: "s1")
        store.removeAll()
        #expect(store.pass() == nil)
        #expect(store.card(siteId: "s1") == nil)
        #expect(store.card(siteId: "s2") == nil)
        #expect(store.installed(siteId: "s1") == installed)
    }
    @Test func cardEncodesAsJSON() throws {
        let data = try JSONEncoder().encode(card)
        #expect(try JSONDecoder().decode(SharedCard.self, from: data) == card)
    }
}
