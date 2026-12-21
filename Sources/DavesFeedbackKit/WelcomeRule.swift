import DavesFeedbackShared
import Foundation

/// What the app last showed on its welcome card. Kept in the app's own UserDefaults, never shared.
public struct SeenMark: Codable, Equatable, Sendable {
    /// The card's `updatedAt` as given (empty for a build with no note), or nil when there was no card at all.
    public var cardUpdatedAt: String?
    public var appBuild: String

    public init(cardUpdatedAt: String?, appBuild: String) {
        self.cardUpdatedAt = cardUpdatedAt
        self.appBuild = appBuild
    }
}

public enum Welcome: Equatable, Sendable {
    case full(SharedCard)
    case hintOnly
}

/// Decides, from what is already on the phone, whether the welcome shows now. Never waits on the network.
/// A card with no note (after trimming) counts as no card for display, so it can only give `.hintOnly`.
public func welcomeToShow(card: SharedCard?, installedBuild: String, seen: SeenMark?) -> Welcome? {
    let due: Bool
    if let seen {
        due = seen.appBuild != installedBuild || card?.updatedAt != seen.cardUpdatedAt
    } else {
        due = true
    }
    guard due else { return nil }
    if let card, !card.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .full(card) }
    return .hintOnly
}

/// The words on the welcome card, worked out from what it shows. Plain Swift so it is testable on the Mac.
public struct WelcomeText: Equatable, Sendable {
    public let heading: String?
    public let note: String?
    public let tryThis: String?
}

/// A hint-only card has no heading or note. A card with a thing to try is "What to try" and shows the first
/// non-blank ask; one with only a note is "What's new".
public func welcomeText(for welcome: Welcome) -> WelcomeText {
    guard case .full(let card) = welcome else { return WelcomeText(heading: nil, note: nil, tryThis: nil) }
    let note = card.note.trimmingCharacters(in: .whitespacesAndNewlines)
    let ask = card.asks
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }
    return WelcomeText(
        heading: ask == nil ? KitWords.whatsNew : KitWords.whatToTry,
        note: note,
        tryThis: ask
    )
}
