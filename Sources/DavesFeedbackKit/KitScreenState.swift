import Foundation

/// How a Send went, as the screen needs to know it.
enum SendOutcome: Sendable {
    /// Saved on the phone; the screen closes and sending carries on behind.
    case sent
    /// No pass, or the service will not take it.
    case needsJoin
    /// No build to file the comment under.
    case noBuild
    /// It could not be written to the phone. The screen stays open.
    case notSaved
    /// Dave has closed this app to them. Nothing was saved; the screen stays open with Send off.
    case refused
}

/// What the three-finger screen is doing: choosing Comment or Ideas, reading the ideas, writing, or joining first.
/// The words and the pin are kept going back and forth, so nothing typed is lost by a change of mind or by a join.
struct KitScreenState: Equatable, Sendable {
    enum Step: Equatable, Sendable { case choosing, ideas, writing(KitComment.Kind) }

    enum IdeasList: Equatable, Sendable { case loading, loaded(KitIdeas), failed }

    /// A vote on its way. `load` is the list it was made from.
    struct VoteTicket: Equatable, Sendable { let idea: String, on: Bool, load: Int }

    /// What the guest is told above the words they are writing.
    enum Note: Equatable, Sendable { case none, needsJoin, cantYet, notSaved }

    /// Something of theirs under way with Apple or the service. Only one at a time.
    enum Work: Equatable, Sendable { case askingApple, joining, deleting }

    let signInWithApple: Bool
    var step: Step = .choosing
    var text = "" {
        didSet {
            if !hasWords { writer = nil } else if writer == nil { writer = whoIsHere }
        }
    }
    var pin: KitComment.Pin?
    var sending = false
    /// What was chosen last, kept after going back, so "Discard this idea?" names the right thing.
    private(set) var kind: KitComment.Kind = .comment
    private(set) var note = Note.none
    /// Nil until it has been checked.
    private(set) var access: KitAccess?
    private(set) var work: Work?
    /// Why a join or a delete didn't work, in the kit's words.
    private(set) var problem: String?
    private(set) var deletesBy: Date?
    /// Whose sign-in the words were started under. Nil when there are none.
    private var writer: Writer?
    /// Counts the times Apple was asked, so an old wait never ends a newer one.
    private(set) var asks = 0
    private(set) var ideas = IdeasList.loading
    /// The ideas whose vote is on its way.
    private(set) var voting: Set<String> = []
    /// Counts the times the ideas were wanted, so an old answer never replaces a newer one.
    private var ideasLoad = 0
    private var wantsIdeas = false

    init(signInWithApple: Bool = false) { self.signInWithApple = signInWithApple }

    // MARK: Whose words they are

    private enum Writer: Equatable, Sendable { case person(String), sharedPass, nobody }

    private var whoIsHere: Writer {
        guard case .ready(_, let personId) = access else { return .nobody }
        return personId.map(Writer.person) ?? .sharedPass
    }

    /// The sign-in changed under words already written, perhaps to somebody else's. They are kept, but only go once
    /// the person joins from here, which makes the words theirs.
    private var needsOwner: Bool {
        guard signInWithApple, case .ready = access, let writer else { return false }
        return writer != whoIsHere
    }

    /// `access`, as far as the words on the screen are concerned.
    private var accessForWords: KitAccess? { needsOwner ? .join(apple: true) : access }

    // MARK: Choosing and writing

    mutating func choose(_ kind: KitComment.Kind) {
        guard canChoose else { return }
        self.kind = kind
        step = .writing(kind)
        note = .none
        problem = nil
    }

    /// Not while an account is being deleted: the comment would go with it.
    var canChoose: Bool { work == nil }

    /// Back to the ideas, if that is where they came from, or to the two choices. The words and the pin stay.
    mutating func back() {
        if step == .ideas { problem = nil }
        step = step == .writing(.idea) && hasIdeasToShow ? .ideas : .choosing
        note = .none
    }

    // MARK: Ideas

    mutating func openIdeas() {
        guard canChoose else { return }
        step = .ideas
        note = .none
        loadIdeasAgain()
    }

    mutating func loadIdeasAgain() {
        problem = nil
        wantIdeas()
        ideas = .loading
    }

    /// Whatever is showing stays until the answer comes. Asked for only while the list is on the screen.
    private mutating func wantIdeas() {
        ideasLoad += 1
        wantsIdeas = true
        voting = []
    }

    /// A number for `ideasLoaded` when the list should be fetched now, or nil.
    var ideasToLoad: Int? { wantsIdeas && panel == .ideas ? ideasLoad : nil }

    /// Nil when they couldn't be had. With none yet, there is only something to suggest.
    mutating func ideasLoaded(_ list: KitIdeas?, for load: Int) {
        guard load == ideasToLoad else { return }
        wantsIdeas = false
        ideas = list.map(IdeasList.loaded) ?? .failed
        if list?.isEmpty == true { suggest() }
    }

    /// Suggest something: a comment marked as an idea, which only Dave puts in the list.
    mutating func suggest() { choose(.idea) }

    private var hasIdeasToShow: Bool {
        switch ideas {
        case .loading: false
        case .loaded(let list): !list.isEmpty
        case .failed: true
        }
    }

    /// Votes, or takes their vote back. Nil when that can't be done now.
    mutating func startVote(_ id: String) -> VoteTicket? {
        guard panel == .ideas, case .loaded(let list) = ideas, !voting.contains(id),
              let idea = list.asked.first(where: { $0.id == id }) else { return nil }
        problem = nil
        voting.insert(id)
        return VoteTicket(idea: id, on: !idea.iVoted, load: ideasLoad)
    }

    mutating func voteFinished(_ result: VoteResult, ticket: VoteTicket) {
        guard ticket.load == ideasLoad, case .loaded(var list) = ideas else { return }
        voting.remove(ticket.idea)
        switch result {
        case .saved(let idea):
            guard let at = list.asked.firstIndex(where: { $0.id == idea.id }) else { return }
            list.asked[at] = idea
            ideas = .loaded(list)
        case .moved: wantIdeas()
        case .failed: if step == .ideas { problem = KitWords.voteFailed }
        }
    }

    /// Drops or moves the pin. Tapping the picture before choosing starts a comment there.
    /// An idea points at nothing, and the pin stays put mid-send.
    mutating func tap(at pin: KitComment.Pin) {
        guard !sending else { return }
        if step == .choosing { choose(.comment) }
        guard step == .writing(.comment) else { return }
        self.pin = pin
    }

    var canSend: Bool {
        guard case .writing = step, !sending, work == nil else { return false }
        switch accessForWords {
        case .refused, .join(apple: true): return false
        case .join(apple: false), .ready, nil: return hasWords
        }
    }

    private var hasWords: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // MARK: Leaving

    enum Leaving: Equatable, Sendable { case stay, ask, close }

    /// What ✕ or a three-finger tap does now. Typed words are never thrown away without asking;
    /// a pin alone is one tap to put back, so it goes quietly. Once their account is to be deleted, words can't be sent.
    var leaving: Leaving {
        guard canClose else { return .stay }
        return hasWords && deletesBy == nil ? .ask : .close
    }

    /// Not mid-send: a cancelled comment must never go anyway. Nor while Apple's sheet is up, or its answer would be lost,
    /// nor during a delete, whose answer they must see. A join already on its way finishes without the screen.
    var canClose: Bool { !sending && work != .askingApple && work != .deleting }

    /// ✕ steps back while a deletion is asked for, which can take a while and which it can't stop.
    var dimsClose: Bool { work == .deleting }

    // MARK: Sending

    /// Sent: the screen is closing, so Send, ✕ and ‹ stay off (a second tap must never send it twice).
    /// Anything else: the screen stays, and the guest can try again unless they are refused.
    /// With Sign in with Apple, `now` is what they can do since.
    mutating func sendFinished(_ outcome: SendOutcome, access now: KitAccess? = nil) {
        if case .sent = outcome { return }
        sending = false
        if let now { accessChanged(now) } else if case .refused = outcome { access = .refused }
        switch outcome {
        case .sent: break
        case .noBuild: note = .cantYet
        case .notSaved: note = .notSaved
        case .needsJoin where !signInWithApple: note = .needsJoin
        case .needsJoin, .refused:
            // Usually there is a panel to say why. When there isn't, Send must not seem to have done nothing.
            if case .ready = accessForWords { note = .notSaved } else { note = .none }
        }
    }

    // MARK: Whether they can comment

    /// With Sign in with Apple it holds still while something is under way, so that Apple's button is never taken away
    /// before its answer; whatever finishes brings what is true by then.
    mutating func accessChanged(_ now: KitAccess) {
        if signInWithApple, sending || work != nil { return }
        if access != now {
            problem = nil
            // Which votes are theirs depends on who they are.
            wantIdeas()
            ideas = .loading
        }
        access = now
        if case .ready = now, note == .needsJoin { note = .none }
    }

    var isRefused: Bool { access == .refused }

    // MARK: Apple, joining and deleting

    /// Apple's sheet is on its way. Nil when something else is under way; otherwise a number for `stopWaitingForApple`.
    mutating func askApple() -> Int? {
        guard work == nil, !sending else { return nil }
        work = .askingApple
        problem = nil
        asks += 1
        return asks
    }

    /// The guest is back in the app and Apple has said nothing: ✕ and the button must work again.
    mutating func stopWaitingForApple(_ ask: Int) {
        if ask == asks, work == .askingApple { work = nil }
    }

    /// Apple gave no sign-in.
    mutating func appleAnswered(problem: String?) {
        guard work == nil || work == .askingApple else { return }
        work = nil
        self.problem = problem
    }

    /// False when it must not start, because another is under way.
    mutating func startJoining() -> Bool { start(.joining) }
    mutating func startDeleting() -> Bool { start(.deleting) }

    private mutating func start(_ new: Work) -> Bool {
        guard !sending, work == nil || work == .askingApple else { return false }
        work = new
        problem = nil
        return true
    }

    /// `now` is what they can do since: a join can count although its answer was lost.
    mutating func joinFinished(_ result: JoinResult, access now: KitAccess) {
        work = nil
        accessChanged(now)
        // Only to somebody signed in here. The shared pass may be in use again by now, and it may be anybody's.
        if result == .joined, case .ready(_, _?) = now, writer != nil { writer = whoIsHere }
        guard case .join = accessForWords else { return }
        switch result {
        case .joined: break
        case .refused: problem = KitWords.noCommentingHere
        case .offline: problem = KitWords.signInOffline
        case .failed: problem = KitWords.signInFailed
        }
    }

    mutating func deleteFinished(_ result: DeleteResult, access now: KitAccess) {
        work = nil
        accessChanged(now)
        switch result {
        case .asked(let date): deletesBy = date
        case .noAccount: problem = KitWords.nothingToDelete
        case .failed: problem = KitWords.deleteFailed
        }
    }

    /// Someone signed in here deletes with that sign-in; anyone else has to show Apple who they are.
    var deletesWithOwnSignIn: Bool {
        if case .ready(_, _?) = access { true } else { false }
    }

    // MARK: What shows

    enum Panel: Equatable, Sendable {
        /// Not known yet.
        case waiting
        /// Refused while writing stays here, so the words stay in view.
        case choosing, ideas, writing
        case join(apple: Bool)
        case refused
        case deletionAsked(by: Date)
    }

    var panel: Panel {
        if let deletesBy { return .deletionAsked(by: deletesBy) }
        switch accessForWords {
        case .join(let apple): return .join(apple: apple)
        case .refused: return isWriting ? .writing : .refused
        case .ready:
            return switch step {
            case .choosing: .choosing
            case .ideas: .ideas
            case .writing: .writing
            }
        case nil: return isWriting ? .writing : .waiting
        }
    }

    private var isWriting: Bool { if case .writing = step { true } else { false } }

    /// Said aloud when Apple's panel takes the place of a draft: what the panel says. A problem is said by itself.
    var saidOverADraft: String? {
        hasWords && problem == nil && panel == .join(apple: true) ? KitWords.signInNote : nil
    }

    /// The name for "Signed in as", which only shows while choosing.
    var signedInAs: String? {
        guard panel == .choosing, case .ready(let name, _) = access else { return nil }
        return name
    }

    /// ‹, one step back. Someone refused has nothing to go back to.
    var showsBack: Bool { panel == .ideas || panel == .writing && !isRefused }

    var takesTaps: Bool {
        guard case .ready = accessForWords, work == nil, deletesBy == nil else { return false }
        return step != .ideas && step != .writing(.idea)
    }

    /// With nothing to point at it on, the picture steps back.
    var dimsPicture: Bool {
        switch panel {
        case .join, .refused, .deletionAsked: true
        case .waiting, .choosing, .ideas, .writing: isRefused
        }
    }

    /// An idea is about the app, not a spot on the screen, so it never carries a pin.
    var pinToSend: KitComment.Pin? {
        step == .writing(.comment) ? pin : nil
    }

    func title(appName: String) -> String? {
        if panel == .ideas { return KitWords.ideas }
        return step == .writing(.idea) && !hidesTopWords ? KitWords.ideaFor(appName) : nil
    }

    /// What a tap on the picture does, said in the top bar.
    var tapHint: String? {
        if panel == .choosing { return takesTaps ? KitWords.pictureHint : nil }
        return step == .writing(.comment) && !hidesTopWords && !isRefused ? KitWords.pointHint : nil
    }

    /// The Apple and deletion panels take over the screen; the words wait behind them.
    private var hidesTopWords: Bool { deletesBy != nil || accessForWords == .join(apple: true) }
}
