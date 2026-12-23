/// Every word the kit shows a guest. Dave's voice, plain English. `KitWordsTests` pins them.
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
    static let idea = "Idea"
    // Used with String(format:) through ideaFor(_:); a property can't share the method's name.
    static let ideaForFormat = "Idea for %@"
    /// The app's name when the app gives none.
    static let thisApp = "this app"
    static let pointHint = "Tap to point at something"
    static let sent = "Sent, thanks"
    static let close = "Close"
    static let back = "Back"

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
}
