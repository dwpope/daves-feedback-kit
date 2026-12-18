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
