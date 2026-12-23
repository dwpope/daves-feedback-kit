import Foundation
import Testing
@testable import DavesFeedbackShared

struct KeychainBoxTests {
    @Test func writesReadsListsAndDeletes() throws {
        let box = KeychainBox(service: "com.dwpope.davesfeedbackkit.tests.\(UUID().uuidString)", accessGroup: nil)
        defer { for account in ["a", "b"] { box.write(nil, account: account) } }
        #expect(try box.read(account: "a") == nil)
        #expect(try box.accounts() == [])
        box.write(Data("one".utf8), account: "a")
        box.write(Data("two".utf8), account: "a")
        box.write(Data("three".utf8), account: "b")
        #expect(try box.read(account: "a") == Data("two".utf8))
        #expect(try box.accounts().sorted() == ["a", "b"])
        box.write(nil, account: "a")
        #expect(try box.read(account: "a") == nil)
        #expect(try box.accounts() == ["b"])
    }
}
