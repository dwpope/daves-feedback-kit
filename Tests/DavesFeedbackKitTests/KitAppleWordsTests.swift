import Foundation
import Testing
@testable import DavesFeedbackKit

struct KitAppleWordsTests {
    @Test func signInWords() {
        #expect(KitWords.signInNote == "I'll see your name and what you send. I read comments with my AI assistant, Claude.")
        #expect(KitWords.signInOffline == "I couldn't sign you in. Check your connection and try again.")
        #expect(KitWords.signInFailed == "I couldn't sign you in. Please try again in a minute.")
        #expect(KitWords.noCommentingHere == "You can't comment on this app.")
        #expect(KitWords.signedInAs("Sarah") == "Signed in as Sarah")
    }

    @Test func accountWords() {
        #expect(KitWords.signOut == "Sign out")
        #expect(KitWords.deleteMyAccount == "Delete my account")
        #expect(KitWords.deleteQuestion == "Delete your account?")
        #expect(KitWords.deleteDetail
            == "I'll delete everything you've sent me, in all my apps, within 14 days. You can't undo this.")
        #expect(KitWords.accountDeleted == "Your account has been deleted")
        #expect(KitWords.deleteFailed == "I couldn't do that. Check your connection and try again.")
        #expect(KitWords.nothingToDelete == "I can't find an account to delete.")
    }

    @Test func askedNamesTheDayAndMonth() throws {
        let day = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 12)))
        #expect(KitWords.deletionAsked(by: day, locale: Locale(identifier: "en_GB"))
            == "You're signed out. I'll delete everything by 6 January.")
        #expect(KitWords.deletionAsked(by: day, locale: Locale(identifier: "en_US"))
            == "You're signed out. I'll delete everything by January 6.")
    }
}
