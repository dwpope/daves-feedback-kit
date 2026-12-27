import Foundation

/// Every word the kit shows a guest. Dave's voice, plain English. `KitWordsTests` and `KitAppleWordsTests` pin them.
enum KitWords {
    // Writing a comment
    static let textPlaceholder = "What's on your mind?"
    static let pinLabel = "Your pin"
    static let picture = "Picture of the screen"
    static let send = "Send"
    static let cantCommentYet = "I can't take comments on this app yet."
    static let couldntSave = "I couldn't save that. Please try again."

    // A guest who hasn't joined
    static let joinFirst = "Join in Dave's Feedback first, so I know who it's from."
    static let openDavesFeedback = "Open Dave's Feedback"

    // The welcome card
    static let hint = "Tap with three fingers on the screen to tell me what you think."
    static let ok = "OK"
    static let whatToTry = "What to try"
    static let whatsNew = "What's new"

    // The three-finger screen
    static let comment = "Comment"
    // Used with String(format:) through ideaFor(_:); a property can't share the method's name.
    static let ideaForFormat = "Idea for %@"
    /// The app's name when the app gives none.
    static let thisApp = "this app"
    /// While choosing. Tapping the picture starts a comment there.
    static let pictureHint = "Tap the picture to comment"
    static let pointHint = "Tap to point at something"
    static let sent = "Sent, thanks"
    static let close = "Close"
    static let back = "Back"

    // Ideas: what Dave may build
    static let ideas = "Ideas"
    static let workingOn = "Working on"
    static let done = "Done"
    static let suggest = "Suggest something"
    static let vote = "Vote"
    static let voted = "Voted"
    static let ideasFailed = "I couldn't load the ideas. Check your connection and try again."
    static let tryAgain = "Try again"
    static let voteFailed = "I couldn't save that vote. Please try again."

    static func votes(_ count: Int) -> String { count == 1 ? "1 vote" : "\(count) votes" }

    // Leaving with words typed
    static let notSentYet = "It hasn't been sent."
    static let keepWriting = "Keep writing"

    static func discardQuestion(_ kind: KitComment.Kind) -> String {
        kind == .idea ? "Discard this idea?" : "Discard this comment?"
    }

    static func discard(_ kind: KitComment.Kind) -> String {
        kind == .idea ? "Discard idea" : "Discard comment"
    }

    static func ideaFor(_ appName: String) -> String {
        String(format: ideaForFormat, appName)
    }

    // VoiceOver's way in (VoiceOver takes three-finger taps for itself)
    static let commentAction = "Comment"

    // Sign in with Apple
    static let signInNote = "I'll see your name and what you send. I read comments with my AI assistant, Claude."
    static let signInOffline = "I couldn't sign you in. Check your connection and try again."
    static let signInFailed = "I couldn't sign you in. Please try again in a minute."
    /// Blocked, or no access to this app.
    static let noCommentingHere = "You can't comment on this app."
    static let signOut = "Sign out"
    static let deleteMyAccount = "Delete my account"
    static let deleteQuestion = "Delete your account?"
    static let cancel = "Cancel"
    static let deleteDetail = "I'll delete everything you've sent me, in all my apps, within 14 days. You can't undo this."
    static let accountDeleted = "Your account has been deleted"
    static let deleteFailed = "I couldn't do that. Check your connection and try again."
    static let nothingToDelete = "I can't find an account to delete."

    static func signedInAs(_ name: String) -> String {
        "Signed in as \(name)"
    }

    /// The day and month as "6 January", in the phone's time zone.
    static func deletionAsked(by date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: Calendar(identifier: .gregorian),
                                     timeZone: timeZone)
        return "You're signed out. I'll delete everything by \(date.formatted(style.day().month(.wide)))."
    }
}
