import CloudKit
import CryptoKit
import Foundation
import Observation
import SwiftData

/// My half of the key pair that seals coaching between two people. Kept in the
/// Keychain, and in iCloud Keychain for people who use it, so a new phone can
/// still open what was sealed for the old one.
@MainActor enum CoachKey {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "com.hunter.seventyfivehard.coaching",
                                               kSecAttrAccount as String: "key",
                                               kSecAttrSynchronizable as String: true]

    private static var kept: Curve25519.KeyAgreement.PrivateKey?
    /// False after a restart until the phone is first unlocked, when the key
    /// is there and can't be read. Nothing may be published or sealed with
    /// the stand-in: friends would lock everything to a key nobody has.
    static var ready: Bool { _ = mine; return kept != nil }

    static var mine: Curve25519.KeyAgreement.PrivateKey {
        if let kept { return kept }
        var ask = query
        ask[kSecReturnData as String] = true
        var out: AnyObject?
        let found = SecItemCopyMatching(ask as CFDictionary, &out)
        if found == errSecSuccess, let data = out as? Data,
           let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) {
            kept = key
            return key
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        if found == errSecInteractionNotAllowed { return key }
        kept = key
        var item = query
        item[kSecValueData as String] = key.rawRepresentation
        // Readable while locked: a friend's change can arrive in the background.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
        return key
    }
}

/// Coaching, both sides of it. `SocialService` does the fetching; this keeps
/// track of who coaches whom, puts a coach's sessions on the calendar, and
/// sends back how they went.
///
/// - The coach writes a `CoachPlan` in their own zone for each person.
/// - The person coached writes one `CoachGrant` in theirs. Nothing reaches
///   their calendar without it, and deleting or ending it stops everything.
@MainActor @Observable
final class CoachDesk {
    static let shared = CoachDesk()

    /// What one sync found.
    struct Fetched {
        var plans: [String: CoachPlan] = [:]     // by coach
        var grants: [String: CoachGrant] = [:]   // by the person coached
        var myPlans: [String: CoachPlan] = [:]   // by the person I coach
        var myGrant: CoachGrant?
        /// Whether my own records were read.
        var hasMine = false

        /// What's here already wins.
        mutating func merge(_ other: Fetched) {
            plans.merge(other.plans) { a, _ in a }
            grants.merge(other.grants) { a, _ in a }
            myPlans.merge(other.myPlans) { a, _ in a }
            myGrant = myGrant ?? other.myGrant
        }

        mutating func read(_ data: Data?, from owner: String) {
            guard let data else { return }
            if let plan = try? JSONDecoder().decode(CoachPlan.self, from: data) { plans[owner] = plan }
            else if let grant = try? JSONDecoder().decode(CoachGrant.self, from: data) { grants[owner] = grant }
        }
        mutating func readMine(_ data: Data?) {
            guard let data else { return }
            if let plan = try? JSONDecoder().decode(CoachPlan.self, from: data) { myPlans[plan.coaching] = plan }
            else if let grant = try? JSONDecoder().decode(CoachGrant.self, from: data) { myGrant = grant }
        }
    }

    private struct State: Codable {
        var plans: [String: CoachPlan] = [:]
        var grants: [String: CoachGrant] = [:]
        var myPlans: [String: CoachPlan] = [:]
        var myGrant: CoachGrant?
        /// What I've planned for each person, opened.
        var sessions: [String: [CoachSession]] = [:]
        /// What each person last reported, opened.
        var reports: [String: TrainingReport] = [:]
        /// What had come through from my coach, by `rev`.
        var applied: [String: Int] = [:]
        /// My coach's name, kept for after they've gone.
        var coachName: String?
        /// Offers I passed on, by coach and when they offered.
        var declined: [String: Date] = [:]
        /// The pair of keys each person's sessions were last sealed between,
        /// for iCloud.
        var sealedFor: [String: Data]? = nil
    }

    private var state = State()
    @ObservationIgnored private var myID: String?
    @ObservationIgnored private var lastReport: TrainingReport?
    @ObservationIgnored private var reportedTo: Data?
    /// Each person's plan as it was when I started editing, to say what changed.
    @ObservationIgnored private var editing: [String: [CoachSession]] = [:]
    @ObservationIgnored private var saves: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var sealing: Set<String> = []
    private var social: SocialService { .shared }

    private init() {
        if !SocialService.demo, let data = try? Data(contentsOf: Self.cacheURL),
           let saved = try? JSONDecoder().decode(State.self, from: data) { state = saved }
    }

    // MARK: Who's who

    private func friend(_ id: String) -> Friend? { social.friends.first { $0.id == id } }

    /// The friend coaching me.
    var coach: Friend? {
        guard let grant = state.myGrant, grant.isActive(plan: state.plans[grant.grantedTo]) else { return nil }
        return friend(grant.grantedTo)
    }

    /// Someone was coaching me and has stopped, or is no longer a friend. What
    /// they'd planned is still on my calendar until I say what to do with it.
    var formerCoach: String? {
        guard let grant = state.myGrant, grant.endedAt == nil, coach == nil else { return nil }
        // Friends still loading isn't a friend gone.
        guard friend(grant.grantedTo) != nil || !social.friends.isEmpty else { return nil }
        return state.coachName ?? "Your coach"
    }

    /// Friends who've offered to coach me.
    var offers: [Friend] {
        social.friends.filter { f in
            guard let plan = state.plans[f.id], plan.endedAt == nil, state.myGrant?.grantedTo != f.id || coach?.id != f.id else { return false }
            if let no = state.declined[f.id], no >= plan.offeredAt { return false }
            if let grant = state.myGrant, grant.grantedTo == f.id, let ended = grant.endedAt, ended >= plan.offeredAt { return false }
            return true
        }
    }

    /// Friends I coach.
    var coached: [Friend] { social.friends.filter { coaches($0.id) } }
    func coaches(_ id: String) -> Bool {
        state.grants[id].map { $0.isActive(plan: state.myPlans[id]) } ?? false
    }

    /// I've offered and they haven't answered.
    func isWaiting(on id: String) -> Bool {
        guard !coaches(id), let plan = state.myPlans[id], plan.endedAt == nil else { return false }
        if social.answer(to: Self.offerID(coach: myID ?? "me", plan), from: id) == .no { return false }
        return !(state.grants[id]?.endedAt.map { $0 >= plan.offeredAt } ?? false)
    }

    /// Their version of Steady can be coached.
    func canCoach(_ friend: Friend) -> Bool { friend.status.coachKey != nil || onServer(friend.id) }
    private func onServer(_ id: String) -> Bool { social.server.isFriend(id) }

    func report(for id: String) -> TrainingReport? { state.reports[id] }
    func sessions(for id: String) -> [CoachSession] { state.sessions[id] ?? [] }

    private static func offerID(coach: String, _ plan: CoachPlan) -> String { "coach-\(coach)-\(Int(plan.offeredAt.timeIntervalSince1970))" }
    /// The coach an answer is for, when it answers an offer to coach.
    static func coach(offering about: String) -> String? {
        about.firstMatch(of: #/^coach-(.+)-\d+$/#).map { String($0.1) }
    }
    private static let grantRecord = "coachgrant"
    private static func planRecord(_ athlete: String) -> String { "coachplan-\(athlete)" }

    // MARK: Being coached

    /// Let a friend coach me: their offer accepted, or asked for myself.
    /// nil when it's done; otherwise what went wrong.
    func approve(_ friend: Friend, plan: Plan, shares: CoachShares = CoachShares()) async -> String? {
        // Anything an earlier coach left, even one from before Friends was turned off.
        if state.myGrant?.grantedTo != friend.id { plan.endCoaching(keeping: false) }
        var grant = CoachGrant(grantedTo: friend.id, since: Date())
        if onServer(friend.id) { grant.shares = shares }
        var cloud = grant
        cloud.shares = nil
        if let problem = await save(grant, cloud: cloud, named: Self.grantRecord) { return problem }
        state.myGrant = grant
        state.coachName = friend.status.name
        state.applied = [:]
        lastReport = nil
        applyPlan(to: plan)
        await publishReport(plan: plan)
        saveCache()
        await social.send(.cheer, text: "You're my coach now 🤝", to: friend.id, topic: .coach)
        return nil
    }

    func decline(_ friend: Friend) async {
        guard let plan = state.plans[friend.id] else { return }
        state.declined[friend.id] = Date()
        saveCache()
        _ = await social.reply(.no, about: Self.offerID(coach: friend.id, plan))
    }

    /// Stop being coached. Also the answer when a coach has stopped already.
    func endMine(keeping: Bool, plan: Plan) async -> String? {
        guard var grant = state.myGrant else { return nil }
        let told = coach?.id
        grant.endedAt = Date()
        grant.sealed = nil
        grant.report = nil
        grant.shares = nil
        if let problem = await save(grant, named: Self.grantRecord) { return problem }
        state.myGrant = grant
        state.applied = [:]
        plan.endCoaching(keeping: keeping)
        try? plan.modelContext?.save()
        updateCopies(plan)
        saveCache()
        if let told { await social.send(.cheer, text: "Thanks for coaching me. I'm taking it from here 🙏", to: told, topic: .coach) }
        return nil
    }

    /// What my coach may see besides training. nil without a coach, or with
    /// one still on iCloud, where health data can't go.
    var shares: CoachShares? {
        guard let coach, onServer(coach.id) || SocialService.demo else { return nil }
        return state.myGrant?.shares ?? CoachShares()
    }
    func setShares(_ shares: CoachShares, plan: Plan) async {
        guard state.myGrant != nil else { return }
        state.myGrant?.shares = shares
        lastReport = nil
        saveCache()
        await publishReport(plan: plan)
    }

    /// Send my coach how training stands, when it's changed.
    func publishReport(plan: Plan) async {
        guard !SocialService.demo, let myID = social.myID, let coach, var grant = state.myGrant else { return }
        let onServer = onServer(coach.id)
        guard let key = onServer ? Data() : coach.status.coachKey else { return }
        var report = TrainingReport.build(plan: plan, applied: state.applied, shareDistance: Challenge.Kind.offersHealthTotals)
        let training = report
        if onServer, let shares = grant.shares, shares.any { report.add(shares, plan: plan) }
        guard report != lastReport || reportedTo != key else { return }
        grant.report = onServer ? report : nil
        var cloud = grant
        cloud.report = nil
        cloud.shares = nil
        cloud.sealed = onServer ? nil : try? SealedNote.seal(training, mine: CoachKey.mine, theirs: key,
                                                             context: CoachGrant.context(coach: social.inCloud(coach.id), athlete: social.inCloud(myID)))
        guard onServer || cloud.sealed != nil, await save(grant, cloud: cloud, named: Self.grantRecord) == nil else { return }
        state.myGrant = grant
        lastReport = report
        reportedTo = key
    }

    /// What my coach has planned. nil when it's sealed for a key this phone
    /// doesn't have: their app seals it again when it sees the new one.
    private func planned(by coach: String) -> [CoachSession]? {
        guard let myID, let plan = state.plans[coach] else { return nil }
        if let sessions = plan.sessions { return sessions }
        return try? plan.sealed?.open([CoachSession].self, mine: CoachKey.mine, context: CoachPlan.context(coach: social.inCloud(coach), athlete: social.inCloud(myID)))
    }

    /// Bring the calendar in line with what my coach has planned.
    private func applyPlan(to plan: Plan) {
        guard let coach, let sessions = planned(by: coach.id) else { return }
        state.coachName = coach.status.name
        let before = state.applied
        state.applied = plan.applyCoach(sessions, from: coach.status.name, applied: before, addWorkout: plan.takeCoachWorkout)
        guard state.applied != before else { return }
        try? plan.modelContext?.save()
        updateCopies(plan)
    }

    private func updateCopies(_ plan: Plan) {
        guard let context = plan.modelContext,
              let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return }
        PlanCopies.update(plan: plan, profile: profile)
    }

    // MARK: Coaching someone

    func offer(to friend: Friend) async -> String? {
        let plan = CoachPlan(coaching: friend.id, offeredAt: Date())
        if let problem = await save(plan, named: Self.planRecord(friend.id)) { return problem }
        state.myPlans[friend.id] = plan
        state.sessions[friend.id] = []
        saveCache()
        await social.send(.cheer, text: "Want me to coach you? I'd plan workouts on your calendar 🏋️", to: friend.id, topic: .coach)
        return nil
    }

    func stopCoaching(_ friend: Friend) async -> String? {
        saves.removeValue(forKey: friend.id)?.cancel()
        let waiting = isWaiting(on: friend.id)
        var plan = state.myPlans[friend.id] ?? CoachPlan(coaching: friend.id, offeredAt: Date())
        plan.endedAt = Date()
        plan.sealed = nil
        plan.sessions = nil
        if let problem = await save(plan, named: Self.planRecord(friend.id)) { return problem }
        state.myPlans[friend.id] = plan
        state.sessions[friend.id] = nil
        state.reports[friend.id] = nil
        editing[friend.id] = nil
        saveCache()
        if !waiting { await social.send(.cheer, text: "I've stopped coaching you on Steady. Keep it going 💪", to: friend.id, topic: .coach) }
        return nil
    }

    /// Add a session or change one. It's sent a moment later, together with
    /// anything else done meanwhile.
    func put(_ session: CoachSession, for friend: Friend) {
        change(friend) { sessions in
            var s = session
            if let i = sessions.firstIndex(where: { $0.id == s.id }) {
                s.rev = sessions[i].rev + 1
                sessions[i] = s
            } else {
                sessions.append(s)
            }
        }
    }

    func remove(_ id: String, for friend: Friend) {
        change(friend) { $0.removeAll { $0.id == id } }
    }

    func replaceAll(_ sessions: [CoachSession], for friend: Friend) {
        change(friend) { now in
            let revs = Dictionary(now.map { ($0.id, $0.rev) }, uniquingKeysWith: max)
            // Taking something back is a change too, so it counts up.
            now = sessions.map { s in
                var s = s
                if let rev = revs[s.id], rev != s.rev { s.rev = rev + 1 }
                return s
            }
        }
    }

    private func change(_ friend: Friend, _ edit: (inout [CoachSession]) -> Void) {
        var sessions = state.sessions[friend.id] ?? []
        if editing[friend.id] == nil { editing[friend.id] = sessions }
        edit(&sessions)
        // Long past: their calendar has it, and this needn't.
        let old = DayKey.string(Calendar.current.date(byAdding: .day, value: -TrainingReport.daysBack, to: Date()) ?? Date())
        state.sessions[friend.id] = sessions.filter { $0.day >= old }
        saveCache()
        saves[friend.id]?.cancel()
        saves[friend.id] = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            Task { self.problem = await self.send(friend.id) }
        }
    }

    /// What went wrong sending the last change, shown on the coach's screen.
    private(set) var problem: String?

    private func send(_ athlete: String) async -> String? {
        guard coaches(athlete), let friend = friend(athlete) else { return nil }
        guard case .success(let me) = await social.readyToShare() else { return "That hasn't been sent yet. It'll go when Steady can be reached." }
        var plan = state.myPlans[athlete] ?? CoachPlan(coaching: athlete, offeredAt: Date())
        plan.endedAt = nil
        plan.sealed = nil
        plan.sessions = sessions(for: athlete)
        var cloud: CoachPlan?
        if !onServer(athlete), let key = friend.status.coachKey {
            cloud = plan
            cloud?.sessions = nil
            do {
                cloud?.sealed = try SealedNote.seal(sessions(for: athlete), mine: CoachKey.mine, theirs: key,
                                                    context: CoachPlan.context(coach: social.inCloud(me), athlete: social.inCloud(athlete)))
            } catch { return "Couldn't seal that for \(friend.status.name)." }
        }
        if let problem = await save(plan, cloud: cloud, named: Self.planRecord(athlete)) { return problem }
        state.myPlans[athlete] = plan
        if let key = friend.status.coachKey { state.sealedFor = (state.sealedFor ?? [:]).merging([athlete: MessageSeal.pair(mine: CoachKey.mine, theirs: key)]) { _, new in new } }
        saveCache()
        return nil
    }

    /// Leaving someone's calendar: send what's unsent, and tell them once
    /// about all of it.
    func finishEditing(_ friend: Friend) {
        guard let before = editing.removeValue(forKey: friend.id) else { return }
        saves.removeValue(forKey: friend.id)?.cancel()
        guard let summary = CoachChanges.summary(from: before, to: sessions(for: friend.id)) else { return }
        Task {
            problem = await send(friend.id)
            guard problem == nil else { return }
            await social.send(.cheer, text: "Updated your training: \(summary) 📅", to: friend.id, topic: .coach)
        }
    }

    // MARK: Syncing

    func take(_ new: Fetched, myID: String) {
        self.myID = myID
        state.plans = new.plans.filter { $0.value.coaching == myID }
        state.grants = new.grants.filter { $0.value.grantedTo == myID }
        if new.hasMine {
            state.myGrant = new.myGrant
            // Mine to write, so what's here is at least as new, unless this
            // phone has never seen it.
            for (id, plan) in new.myPlans where state.myPlans[id] == nil || editing[id] == nil { state.myPlans[id] = plan }
        }

        for (id, grant) in state.grants {
            if let report = grant.report { state.reports[id] = report }
            else if let sealed = grant.sealed, let report = try? sealed.open(TrainingReport.self, mine: CoachKey.mine,
                                                                            context: CoachGrant.context(coach: social.inCloud(myID), athlete: social.inCloud(id))) {
                state.reports[id] = report
            }
            guard coaches(id) else { continue }
            if editing[id] == nil, let mine = state.myPlans[id]?.sessions { state.sessions[id] = mine }
            if state.sessions[id] == nil { state.sessions[id] = recover(id) }
            // They have a new phone, or never got this: seal it for the key
            // they have now.
            if editing[id] == nil, !onServer(id), CoachKey.ready, let key = friend(id)?.status.coachKey,
               state.sealedFor?[id] != MessageSeal.pair(mine: CoachKey.mine, theirs: key), sealing.insert(id).inserted {
                Task {
                    problem = await send(id)
                    sealing.remove(id)
                }
            }
        }
        // No longer coaching them: their training isn't mine to keep.
        for id in state.reports.keys where !coaches(id) {
            state.reports[id] = nil
            state.sessions[id] = nil
        }

        let context = PersistenceController.shared.container.mainContext
        if let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first { applyPlan(to: plan) }
        saveCache()
    }

    /// People have new IDs.
    func rename(_ ids: [String: String]) {
        state = SocialService.renamed(state, ids)
        saveCache()
    }

    /// Copies what I keep in iCloud to the server, as it's written there.
    func mirror() {
        for (id, plan) in state.myPlans {
            var plan = plan
            plan.sealed = nil
            plan.sessions = plan.endedAt == nil ? sessions(for: id) : nil
            social.server.keep(Self.planRecord(id), plan)
        }
        guard var grant = state.myGrant else { return }
        grant.sealed = nil
        social.server.keep(Self.grantRecord, grant)
        // The next publish sends the report.
        lastReport = nil
    }

    /// What I've planned for someone, on a phone that hasn't seen it: from my
    /// own sealed copy, or failing that from what they've reported.
    private func recover(_ athlete: String) -> [CoachSession] {
        if let myID, let sealed = state.myPlans[athlete]?.sealed,
           let mine = try? sealed.open([CoachSession].self, mine: CoachKey.mine,
                                       context: CoachPlan.context(coach: social.inCloud(myID), athlete: social.inCloud(athlete))) { return mine }
        guard let report = state.reports[athlete] else { return [] }
        return report.days.flatMap { day in
            day.sessions.compactMap { s in
                guard let id = s.coachID, s.state == .planned else { return nil }
                return CoachSession(id: id, day: day.day, name: s.name, minutes: s.minutes, hour: s.hour, minute: s.minute,
                                    category: s.category, intensity: s.intensity, rev: report.applied[id] ?? 1)
            }
        }
    }

    /// No longer friends, so no longer coach either way.
    func forget(_ id: String) async {
        if state.myPlans[id] != nil { try? await social.deletePayload(named: Self.planRecord(id)) }
        state.myPlans[id] = nil
        state.plans[id] = nil
        state.grants[id] = nil
        state.sessions[id] = nil
        state.reports[id] = nil
        if state.myGrant?.grantedTo == id, state.myGrant?.endedAt == nil {
            // Theirs to see no longer. What to do with the sessions is asked
            // on the Friends screen.
            state.myGrant?.sealed = nil
            state.myGrant?.report = nil
            state.myGrant?.shares = nil
            if let grant = state.myGrant { _ = await save(grant, named: Self.grantRecord) }
        }
        saveCache()
    }

    func reset() {
        let kept = state.myGrant
        state = State()
        // Coaching ends with Friends, and its sessions become plain ones.
        let context = PersistenceController.shared.container.mainContext
        if kept != nil, let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first {
            plan.endCoaching(keeping: true)
            try? context.save()
        }
        lastReport = nil
        editing = [:]
        saveCache()
    }

    /// nil when it saved; otherwise what went wrong.
    private func save(_ value: some Encodable, named name: String) async -> String? { await save(value, cloud: value, named: name) }
    private func save(_ value: some Encodable, cloud: (any Encodable)?, named name: String) async -> String? {
        switch await social.readyToShare() {
        case .failure(let unready): return unready.reason
        case .success(let id): myID = id
        }
        if SocialService.demo { return nil }
        do {
            try await social.savePayload(value, cloud: cloud, named: name)
            return nil
        } catch {
            return SocialService.describe(error, during: "saving that")
        }
    }

    // MARK: Cache

    private static var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("coaching-cache.json")
    }

    private func saveCache() {
        guard !SocialService.demo else { return }
        try? JSONEncoder().encode(state).write(to: Self.cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    #if DEBUG
    /// Riley (f0) has offered to coach me; I coach Jo (f1).
    static func seedSaved() {
        try? JSONEncoder().encode(State(myGrant: CoachGrant(grantedTo: "f1", since: Date()))).write(to: cacheURL, options: .atomic)
    }

    func seedDemo(plan: Plan) {
        guard SocialService.demo, state.grants.isEmpty else { return }
        myID = "me"
        state.plans = ["f0": CoachPlan(coaching: "me", offeredAt: Date())]
        state.grants = ["f1": CoachGrant(grantedTo: "me", since: Date().addingTimeInterval(-86400 * 20))]
        func day(_ n: Int) -> String { DayKey.string(Calendar.current.date(byAdding: .day, value: n, to: Date()) ?? Date()) }
        let tempo = CoachSession(id: "t", day: day(1), name: "Tempo Run", minutes: 40, hour: 7, minute: 0, category: "cardio", intensity: "hard")
        let lift = CoachSession(id: "l", day: day(-1), name: "Lower Body", minutes: 55, hour: 17, minute: 30, category: "strength", intensity: "moderate")
        state.sessions = ["f1": [lift, tempo]]
        func s(_ c: CoachSession, _ state: TrainingReport.State, _ result: TrainingReport.Result? = nil) -> TrainingReport.Session {
            .init(coachID: c.id, name: c.name, minutes: c.minutes, hour: c.hour, minute: c.minute, category: c.category,
                  intensity: c.intensity, state: state, result: result)
        }
        let lifts = [8, 8, 7].map { TrainingReport.Lift(exercise: "Back Squat", reps: $0, weightLbs: 155) }
        state.reports = ["f1": TrainingReport(days: [
            .init(day: day(-1), rest: false, sessions: [s(lift, .done, .init(minutes: 58, miles: nil, lifts: lifts, effort: 8, note: "Last set was a grind"))]),
            .init(day: day(0), rest: true, sessions: []),
            .init(day: day(1), rest: false, sessions: [s(tempo, .planned)]),
            .init(day: day(2), rest: false, sessions: [.init(coachID: nil, name: "Yoga", minutes: 30, hour: 8, minute: 0, category: "mobility",
                                                             intensity: "easy", state: .planned)])
        ], applied: ["t": 1, "l": 1])]
    }
    #endif
}
