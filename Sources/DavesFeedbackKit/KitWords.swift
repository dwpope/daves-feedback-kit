/// Every word the kit shows a guest. Dave's voice, plain English. `KitWordsTests` pins them.
enum KitWords {
    // The comment box
    static let boxTitle = "Tell me what you think"
    static let textPlaceholder = "What's on your mind?"
    static let pinHint = "Tap the picture to point at something."
    static let pinLabel = "Your pin"
    static let picture = "Picture of the screen"
    static let includePicture = "Include picture"
    static let send = "Send"
    static let cancel = "Cancel"
    static let cantCommentYet = "I can't take comments on this app yet."
    static let couldntSave = "I couldn't save that. Please try again."

    // A guest who hasn't joined
    static let joinFirst = "Join in Dave's Feedback first, so I know who it's from."
    static let openDavesFeedback = "Open Dave's Feedback"

    // The welcome card
    static let hint = "Tap with three fingers on the screen to tell me what you think."
    static let gotIt = "Got it"
    static let ok = "OK"
    static let whatToTry = "What to try"
    static let whatsNew = "What's new"

    // The three-finger screen
    static let comment = "Comment"
    static let idea = "Idea"
    // Used with String(format:) through ideaFor(_:); a property can't share the method's name.
    static let ideaForFormat = "Idea for %@"
    static let pointHint = "Tap to point at something"
    static let sent = "Sent, thanks"
    static let close = "Close"
    static let back = "Back"

    static func ideaFor(_ appName: String) -> String {
        String(format: ideaForFormat, appName)
    }

    // VoiceOver's way in (VoiceOver takes three-finger taps for itself)
    static let commentAction = "Comment"
}
