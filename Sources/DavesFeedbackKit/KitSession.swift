import DavesFeedbackShared
import Foundation

/// What the guest can do in this app just now.
enum KitAccess: Equatable, Sendable {
    /// They can comment. The name and the person's id are there only for the app's own sign-in, not for the shared pass.
    case ready(signedInAs: String?, personId: String? = nil)
    /// They have to join: with Apple's button, or in Dave's Feedback.
    case join(apple: Bool)
    /// Dave has closed this app to them. Holds until the app is next opened.
    case refused
}

enum JoinResult: Equatable, Sendable { case joined, refused, offline, failed }

enum DeleteResult: Equatable, Sendable { case asked(by: Date), noAccount, failed }

/// Who is using this app: joining with Apple, signing out, deleting, and what the service last said about each sign-in.
/// The only writer of the app's own store. The guest, or a second request, can change the sign-in while one waits for
/// the network, so an answer is only ever acted on for the token it was about.
///
/// Without `signInWithApple` it never touches the app's own store and behaves as kit 1.1 does.
actor KitSession {
    private let siteId: String
    private let own: any OwnStoring
    private let shared: any SharedStoring
    private let client: KitClient
    private let outbox: KitOutbox
    private let signInWithApple: Bool
    private let wait: @Sendable (Duration) async -> Void
    private let passes: KitPasses

    /// Set by a refusal, and cleared by a join that works or by the app coming back.
    private var refused = false
    /// The shared pass the service would not take for this app.
    private var refusedShared: String?
    /// For when the app's own sign-in can't be read just now.
    private var lastKnown: KitAccess?
    private var joining = false
    private var deleting = false
    private var finishing = false
    private var finishAgain = false
    /// The sign-outs on their way to the service, by token.
    private var telling: [String: Task<Void, Never>] = [:]
    private var checking: (number: Int, token: String, task: Task<Void, Never>)?
    private var checks = 0

    /// How long Send, or a join that has worked, waits for the service to say whether this app is open to them.
    private static let patience = Duration.seconds(2)
    /// How long Send waits when the phone doesn't know which build a comment is about, without which it can't go.
    private static let patienceForABuild = Duration.seconds(10)

    /// How long a delete may take. The screen waits for it.
    private static let patienceForADelete = Duration.seconds(15)

    /// `outbox` must take its tokens from the same `own` store. `wait` is there for tests.
    init(siteId: String, own: any OwnStoring, shared: any SharedStoring, client: KitClient, outbox: KitOutbox,
         signInWithApple: Bool, wait: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.siteId = siteId
        self.own = own
        self.shared = shared
        self.client = client
        self.outbox = outbox
        self.signInWithApple = signInWithApple
        self.wait = wait
        passes = KitPasses(own: own, shared: shared, signInWithApple: signInWithApple)
    }

    // MARK: Whether they can comment

    /// From what is on the phone. Never waits on the network.
    func access() -> KitAccess {
        guard signInWithApple else { return shared.pass() == nil ? .join(apple: false) : .ready(signedInAs: nil) }
        if refused { return .refused }
        let found: KitAccess
        do {
            if let account = try own.account() {
                found = .ready(signedInAs: account.name, personId: account.personId)
            } else if let pass = shared.pass(), pass != refusedShared {
                found = .ready(signedInAs: nil)
            } else {
                found = .join(apple: true)
            }
        } catch {
            // Someone may be signed in, so neither the shared pass nor "nobody" is a safe answer.
            return lastKnown ?? .join(apple: true)
        }
        lastKnown = found
        return found
    }

    /// Asks the service for the card with the sign-in in use, and keeps the card. If that sign-in is refused,
    /// the next one, if any, is asked about too.
    @discardableResult
    func check() async -> KitAccess {
        while !refused, let pass = usablePass() {
            await asking(with: pass).value
            guard let next = usablePass(), next.token != pass.token else { break }
        }
        return access()
    }

    /// Whether a comment written now has a sign-in to go with. Asks the service, but not for long:
    /// with no answer it is yes, and the comment waits on the phone. No while their account is being deleted.
    func maySend() async -> Bool {
        if signInWithApple, !deleting, usablePass() != nil { await checkBriefly() }
        return !refused && !deleting && usablePass() != nil
    }

    /// What a comment being sent should do.
    enum Readiness: Equatable, Sendable {
        /// `sender` is nil for the shared pass.
        case ready(sender: String?, buildId: String)
        case refused, needsJoin, noBuild
    }

    /// Asks the service first. `showing` is what the guest saw as they tapped Send: a comment never goes under
    /// anyone else's sign-in than that.
    func readyToSend(showing: KitAccess) async -> Readiness {
        guard await maySend(), let pass = usablePass(), access() == showing else { return refused ? .refused : .needsJoin }
        if buildId == nil {
            await checkBriefly(for: Self.patienceForABuild)
            // They can also have asked, meanwhile, for everything of theirs to be deleted.
            guard !deleting, access() == showing else { return refused ? .refused : .needsJoin }
        }
        guard let buildId else { return .noBuild }
        return .ready(sender: pass.sender, buildId: buildId)
    }

    private var buildId: String? { shared.card(siteId: siteId)?.latestBuildId }

    /// The app has been opened again, so someone refused may try again.
    func cameBack() { refused = false }

    private func usablePass() -> KitPasses.Pass? {
        guard let pass = passes.current() else { return nil }
        if signInWithApple, pass.sender == nil, pass.token == refusedShared { return nil }
        return pass
    }

    private func checkBriefly(for limit: Duration = patience) async {
        // Whichever comes first. A task group would wait for both.
        let (first, done) = AsyncStream.makeStream(of: Void.self)
        Task { await check(); done.finish() }
        let wait = wait
        let timer = Task { await wait(limit); done.finish() }
        for await _ in first {}
        timer.cancel()
    }

    /// The question already on its way for this sign-in, or a new one.
    private func asking(with pass: KitPasses.Pass) -> Task<Void, Never> {
        if let checking, checking.token == pass.token { return checking.task }
        checks += 1
        let number = checks
        let task = Task {
            await ask(with: pass)
            if checking?.number == number { checking = nil }
        }
        checking = (number, pass.token, task)
        return task
    }

    private func ask(with pass: KitPasses.Pass) async {
        do {
            let card = try await client.fetchCard(siteId: siteId, token: pass.token)
            if passes.current() == pass { shared.setCard(card, siteId: siteId) }
        } catch KitError.noAccess {
            await serviceRefused(pass.token, of: pass.sender, noAccess: true)
        } catch KitError.needsJoin, KitError.blocked {
            await serviceRefused(pass.token, of: pass.sender, noAccess: false)
        } catch KitError.rejected(status: 404) where pass.sender == nil {
            await serviceRefused(pass.token, of: nil, noAccess: true)
        } catch {
            // Offline, or a problem at the service: nothing is known, so nothing changes.
        }
    }

    /// `sender` is nil for the shared pass, which is not the kit's to remove: it is only left alone from now on.
    private func serviceRefused(_ token: String, of sender: String?, noAccess: Bool) async {
        guard signInWithApple else { return }
        guard let sender else {
            if shared.pass() == token { refusedShared = token }
            return
        }
        guard isInUse(token) else { return }
        dropAccount()
        guard noAccess else { return }
        refused = true
        await outbox.discard(sender: sender)
    }

    private func isInUse(_ token: String) -> Bool { (try? own.account())?.token == token }

    private func dropAccount() {
        own.setAccount(nil)
        lastKnown = nil
    }

    // MARK: Joining

    /// Once Apple has said who they are. Only one at a time, and never during a delete: a second is `.failed` without
    /// asking, though the name it brought is kept.
    func join(_ proof: AppleProof, deviceName: String) async -> JoinResult {
        guard !joining, !deleting else {
            keepName(proof.name, appleUser: proof.appleUser)
            return .failed
        }
        guard signInWithApple else { return .failed }
        joining = true
        defer { joining = false }

        // Written down first: Apple won't give the name again, and the same joinId makes a retry the same join.
        let unfinished = writeDown(proof.name, appleUser: proof.appleUser)

        let joined: JoinedApp
        do {
            joined = try await client.join(AppleJoin(
                identityToken: proof.identityToken, nonce: proof.nonce, authorizationCode: proof.authorizationCode,
                name: unfinished.name, deviceName: deviceName, joinId: unfinished.joinId))
        } catch KitError.blocked, KitError.noAccess {
            refused = true
            return .refused
        } catch KitError.offline {
            return .offline
        } catch {
            return .failed
        }

        let account = KitAccount(token: joined.token, personId: joined.person.id, name: joined.person.name,
                                 appleUser: proof.appleUser)
        let replaced = (try? own.account())?.token
        guard own.setAccount(account) else {
            // Nobody will hold this sign-in, so it must not stay alive.
            await end(joined.token)
            return .failed
        }
        if let replaced, replaced != joined.token {
            own.addEndedToken(replaced)
            Task { await tellEnded(replaced) }  // the join doesn't wait for it
        }
        own.clearUnfinished(appleUser: proof.appleUser)
        refused = false
        // The card says which build a comment is about.
        await checkBriefly()
        // That can end the sign-in, and so can the guest meanwhile.
        if refused { return .refused }
        return isInUse(joined.token) ? .joined : .failed
    }

    /// For an answer from Apple that can't be used for a join: the name it may have brought is not given again.
    func keepName(_ name: String?, appleUser: String) {
        guard signInWithApple, notBlank(name) != nil else { return }
        writeDown(name, appleUser: appleUser)
    }

    @discardableResult
    private func writeDown(_ name: String?, appleUser: String) -> UnfinishedJoin {
        let earlier = own.unfinished(appleUser: appleUser)
        let join = UnfinishedJoin(appleUser: appleUser, name: notBlank(name) ?? notBlank(earlier?.name),
                                  joinId: earlier?.joinId ?? UUID().uuidString.lowercased())
        own.setUnfinished(join)
        return join
    }

    // MARK: Signing out

    /// Signed out on the phone before the first wait. The service is told now, or by `finishWaiting()`.
    func signOut() async { await startSigningOut()?.value }

    /// The same, without waiting for the service: they are signed out on the phone when this returns.
    @discardableResult
    func startSigningOut() -> Task<Void, Never>? {
        guard signInWithApple, let account = try? own.account() else { return nil }
        return end(account)
    }

    /// iOS says this Apple user has stopped using their Apple ID with the app, which signs them out. Somebody else may have
    /// signed in since it was asked.
    func appleRevoked(appleUser: String) {
        guard signInWithApple, let account = try? own.account(), account.appleUser == appleUser else { return }
        end(account)
    }

    @discardableResult
    private func end(_ account: KitAccount) -> Task<Void, Never> {
        dropAccount()
        own.addEndedToken(account.token)
        return Task { await tellEnded(account.token) }
    }

    /// Remembers the token until the service has heard. Tells it once even if the phone can't remember.
    private func end(_ token: String) async {
        own.addEndedToken(token)
        await tellEnded(token)
    }

    /// Never two at once for one token: a second waits for the first, and tells the service only if that was lost.
    private func tellEnded(_ token: String) async {
        while let already = telling[token] {
            await already.value
            guard own.endedTokens().contains(token) else { return }
        }
        let task = Task {
            await tell(token)
            telling[token] = nil
        }
        telling[token] = task
        await task.value
    }

    private func tell(_ token: String) async {
        do {
            try await client.signOut(token: token)
        } catch KitError.needsJoin {
            // The service had already ended it.
        } catch {
            return
        }
        own.removeEndedToken(token)
    }

    // MARK: Deleting

    // Never two at once, nor during a join: the second is `.failed` without asking.

    /// Asks for the account of the app's own sign-in to be deleted.
    func delete() async -> DeleteResult {
        guard signInWithApple, !joining, !deleting else { return .failed }
        deleting = true
        defer { deleting = false }
        let account: KitAccount
        do {
            guard let found = try own.account() else { return .noAccount }
            account = found
        } catch {
            return .failed
        }
        do {
            return await asked(try await soon { [client] in try await client.askToDelete(token: account.token) }, of: account)
        } catch KitError.needsJoin {
            if isInUse(account.token) { dropAccount() }  // it had already ended
            return .failed
        } catch KitError.noAccount {
            return .noAccount
        } catch {
            return .failed
        }
    }

    /// The same for someone with no sign-in here, such as someone blocked, once Apple has said who they are.
    func delete(with proof: AppleProof) async -> DeleteResult {
        guard signInWithApple, !joining, !deleting else { return .failed }
        deleting = true
        defer { deleting = false }
        let account = (try? own.account()).flatMap { $0.appleUser == proof.appleUser ? $0 : nil }
        do {
            return await asked(try await soon { [client] in
                try await client.askToDelete(identityToken: proof.identityToken, nonce: proof.nonce)
            }, of: account)
        } catch KitError.noAccount {
            return .noAccount
        } catch {
            return .failed
        }
    }

    /// The answer, or an error once the time for a delete has run out.
    private func soon(_ ask: @escaping @Sendable () async throws -> DeletionAsked) async throws -> DeletionAsked {
        let asking = Task { try await ask() }
        let wait = wait
        let timer = Task {
            await wait(Self.patienceForADelete)
            if !Task.isCancelled { asking.cancel() }
        }
        defer { timer.cancel() }
        return try await asking.value
    }

    /// The service has ended every sign-in of theirs, so there is no sign-out to send.
    private func asked(_ answer: DeletionAsked, of account: KitAccount?) async -> DeleteResult {
        own.addReceipt(answer.receipt)
        if let account {
            if isInUse(account.token) { dropAccount() }
            await outbox.discard(sender: account.personId)
        }
        let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(answer.deletesBy)
        return .asked(by: date ?? Date(timeIntervalSinceNow: 14 * 86_400))
    }

    // MARK: Ideas

    /// The app's backlog, or nil when it couldn't be had.
    func ideas() async -> KitIdeas? {
        guard let pass = usablePass() else { return nil }
        do {
            return try await client.fetchIdeas(siteId: siteId, token: pass.token)
        } catch {
            await lookAgain(after: error)
            return nil
        }
    }

    /// `showing` is what the guest saw as they tapped: a vote never goes under anyone else's sign-in than that.
    func vote(_ on: Bool, idea: String, showing: KitAccess?) async -> VoteResult {
        guard let pass = usablePass(), access() == showing else { return .failed }
        do {
            return .saved(try await client.setVote(on, idea: idea, token: pass.token))
        } catch KitError.rejected(status: 404), KitError.rejected(status: 409) {
            return .moved
        } catch {
            await lookAgain(after: error)
            return .failed
        }
    }

    /// A refusal here ends no sign-in by itself: a service older than kit 1.4 refuses everyone. What it says about the
    /// card decides, as at launch.
    private func lookAgain(after error: any Error) async {
        switch error {
        case KitError.needsJoin, KitError.noAccess, KitError.blocked: await check()
        default: break
        }
    }

    // MARK: What was left waiting

    /// Tells the service of sign-outs, then asks about deletions and gives the receipts of those that are done. They are
    /// kept, and given again next time, until `forgetDeletions`.
    ///
    /// Safe to call often: a call made while one runs gives nothing itself, and has that one ask once more about whatever
    /// got no answer. What was out as the phone slept is usually lost.
    func finishWaiting() async -> [String] {
        guard signInWithApple else { return [] }
        if finishing { finishAgain = true; return [] }
        finishing = true
        defer { finishing = false }
        var answers: [String: Bool] = [:]
        repeat {
            finishAgain = false
            for token in own.endedTokens() { await tellEnded(token) }
            for receipt in own.receipts() where answers[receipt] == nil {
                answers[receipt] = try? await client.isDeleted(receipt: receipt)
            }
        } while finishAgain
        return own.receipts().filter { answers[$0] == true }
    }

    /// The person has been told.
    func forgetDeletions(_ receipts: [String]) {
        guard signInWithApple else { return }
        for receipt in receipts { own.removeReceipt(receipt) }
    }

    /// Sends the comments that are waiting, and acts on any sign-in refused on the way.
    func sendWaiting() async {
        for refusal in await outbox.flush() {
            await serviceRefused(refusal.token, of: refusal.sender, noAccess: refusal.kind == .noAccess)
        }
    }
}
