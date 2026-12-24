import Foundation

/// Something Dave may build, as the kit shows it. The service gives no names to a test app.
struct KitIdea: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    /// A super vote, cast in Dave's Feedback, counts three.
    var votes: Int
    var iVoted: Bool
}

/// This app's backlog, in Dave's order.
struct KitIdeas: Decodable, Equatable, Sendable {
    /// Open for votes.
    var asked: [KitIdea]
    var working: [KitIdea]
    var done: [KitIdea]

    var isEmpty: Bool { asked.isEmpty && working.isEmpty && done.isEmpty }
}

enum VoteResult: Equatable, Sendable {
    /// The idea as it is now, everyone's votes counted.
    case saved(KitIdea)
    /// Dave has started on it or removed it, so the list on the screen is out of date.
    case moved
    case failed
}
