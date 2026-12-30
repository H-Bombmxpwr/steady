import Foundation

// MARK: - What a friend sees

/// Everything one person shares with their friends. Deliberately thin: how
/// far along each of *their own* goals they are, never calories, grams,
/// ounces, or weight. Because it's all "fraction of your own goals", a
/// weight-loss user, an athlete, and someone on general health compare fairly.
struct FriendStatus: Codable, Equatable {
    var name: String
    /// The day `goals` describes, in the sender's calendar (`DayKey`).
    var day: String
    /// Today's progress on the goals this person tracks. Empty when they've
    /// turned ring sharing off.
    var goals: [GoalProgress]
    /// Current streak, or nil when they don't share it.
    var streak: Int?
    /// Daily completion (0…1) for the last `historyDays` days, by `DayKey`.
    /// Feeds the leaderboard and challenges.
    var history: [String: Double]
    var updatedAt: Date
    /// Daily workout totals — only while this person is in a workout
    /// challenge (minutes, workouts, or volume), so outside one, friends
    /// still see percentages and nothing else. Optional so older payloads
    /// decode.
    var workouts: [String: WorkoutDay]? = nil
    /// Heaviest set per day for the exercises in lift-PR challenges they're
    /// in: exercise name → (DayKey → lb). Nothing else is shared.
    var lifts: [String: [String: Double]]? = nil
    /// Recorded miles and Apple Health steps per day, each only while in a
    /// challenge on it that this person started or joined.
    var miles: [String: Double]? = nil
    var steps: [String: Int]? = nil
    /// Badges this person chose to share, by `Milestone.id`. Never weight.
    var milestones: [String]? = nil
    /// Their public key for coaching. Anyone may see it: it only lets a
    /// friend seal something that nobody but them can open. Its being there
    /// also says their version can be coached.
    var coachKey: Data? = nil
    /// Streaks, shared badges, and, if they turned it on, finished workouts
    /// from the last two weeks, for the feed.
    var moments: [FeedMoment]? = nil
    /// Changes with their profile photo, so it's only downloaded again then.
    var photoTag: String? = nil
    /// What their version does with messages beyond plain text; nil before
    /// it did anything. See `Messages.swift`.
    var chat: Int? = nil

    static let historyDays = 35

    /// Every tracked goal closed today.
    func closedAllGoals(today: String) -> Bool {
        day == today && !goals.isEmpty && goals.allSatisfy(\.met)
    }

    /// Fraction of today's goals met, for the single summary ring.
    func todayFraction(today: String) -> Double {
        guard day == today, !goals.isEmpty else { return 0 }
        return Double(goals.filter(\.met).count) / Double(goals.count)
    }

    private static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    /// Build my own status from the plan. Each person's targets come from
    /// their own mode, so this works the same for every kind of user.
    static func build(plan: Plan, profile: UserProfile, name: String,
                      shareGoals: Bool, shareStreak: Bool, now: Date = Date(),
                      challenges: [Challenge] = [], myID: String? = nil,
                      steps: [String: Int] = [:], milestones: [String] = [], badgeDates: [String: Date] = [:], coachKey: Data? = nil,
                      workoutsSince: Date? = nil) -> FriendStatus {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let byDate = Dictionary(plan.days.map { (cal.startOfDay(for: $0.date), $0) },
                                uniquingKeysWith: { a, _ in a })

        var goals: [GoalProgress] = []
        if shareGoals, let day = byDate[today] {
            let targets = CalorieEngine.targets(profile: profile, plan: plan, on: today)
            // Rounded: enough decimals of eaten ÷ budget give both numbers away.
            // Sleep stays here: it's health data, and an older version of the
            // app can't read a goal it doesn't know.
            goals = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets)
                .filter { $0.goal != .sleep }
                .map { GoalProgress(goal: $0.goal, progress: rounded($0.progress), met: $0.met) }
        } else if shareGoals {
            goals = plan.enabledGoals
                .filter { $0 != .sleep }
                .filter { $0 != .workout || plan.isWorkoutScheduled(on: today) }
                .filter { $0 != .supplements || !plan.supplementsDue(on: today).isEmpty }
                .map { GoalProgress(goal: $0, progress: 0, met: false) }
        }

        var history: [String: Double] = [:]
        let book = TargetBook(profile: profile, plan: plan)
        for offset in 0..<historyDays {
            guard let date = cal.date(byAdding: .day, value: -offset, to: today),
                  date >= plan.historyStart else { break }
            // An unlogged day scores zero rather than "nothing asked".
            guard let day = byDate[date], day.hasActivity else {
                history[DayKey.string(date)] = 0
                continue
            }
            history[DayKey.string(date)] = rounded(CalorieEngine.completionFraction(day: day, plan: plan, targets: book.targets(on: date), forFriends: true))
        }

        let streak = shareStreak ? CalorieEngine.streakStats(plan: plan, targets: book).current : nil
        var status = FriendStatus(name: name, day: DayKey.string(today), goals: goals,
                                  streak: streak, history: history, updatedAt: now)
        let badges = milestones.filter { !$0.hasPrefix("lost") }.sorted()
        if !badges.isEmpty { status.milestones = badges }
        status.coachKey = coachKey
        let moments = FeedMoment.recent(plan: plan, streak: streak, badges: badges, badgeDates: badgeDates, workoutsSince: workoutsSince, now: now)
        // A streak's moment is dated from now; to the day is enough, and
        // doesn't look like news on every sync.
        if !moments.isEmpty {
            status.moments = moments.map { m in
                var m = m
                if m.kind != FeedMoment.workout { m.at = cal.startOfDay(for: m.at).addingTimeInterval(12 * 3600) }
                return m
            }
        }

        // Workout numbers only for workout challenges I'm in that are running
        // (or finished within the week, so the final standings hold).
        let todayKey = DayKey.string(today)
        let graceKey = DayKey.string(cal.date(byAdding: .day, value: -7, to: today) ?? today)
        let mine = challenges.flatMap { $0.recentRounds(today: todayKey) }.filter { c in
            c.kind.isWorkout && (myID.map(c.participantIDs.contains) ?? false)
                && c.end >= graceKey && c.start <= todayKey
        }
        if !mine.isEmpty {
            var keys = Set<String>()
            for c in mine { keys.formUnion(c.days) }
            let wantTotals = mine.contains { [.workoutMinutes, .workoutCount, .volume].contains($0.kind) }
            let exercises = Set(mine.compactMap { $0.kind == .liftPR ? $0.exercise?.lowercased() : nil })
            var totals: [String: WorkoutDay] = [:]
            var lifts: [String: [String: Double]] = [:]
            for day in plan.days {
                let key = DayKey.string(day.date)
                guard keys.contains(key) else { continue }
                if wantTotals {
                    let sets = day.workouts.flatMap(\.sets)
                    totals[key] = WorkoutDay(minutes: day.workoutMinutes,
                                             sessions: day.workouts.count,
                                             volume: sets.reduce(0) { $0 + Double($1.reps) * ($1.weightLbs ?? 0) })
                }
                for set in day.workouts.flatMap(\.sets) {
                    let exercise = set.exerciseName.lowercased()
                    guard exercises.contains(exercise), let w = set.weightLbs, w > 0 else { continue }
                    lifts[exercise, default: [:]][key] = max(lifts[exercise]?[key] ?? 0, w)
                }
            }
            if wantTotals { status.workouts = totals }
            if !exercises.isEmpty { status.lifts = lifts }
            // These two share only the days of their own challenge.
            func days(of kind: Challenge.Kind) -> Set<String> { Set(mine.filter { $0.kind == kind }.flatMap(\.days)) }
            let mileDays = days(of: .miles)
            if !mileDays.isEmpty {
                var miles: [String: Double] = [:]
                for day in plan.days where mileDays.contains(DayKey.string(day.date)) {
                    let total = day.workouts.reduce(0) { $0 + ($1.recordedMiles ?? 0) }
                    if total > 0 { miles[DayKey.string(day.date)] = (total * 100).rounded() / 100 }
                }
                status.miles = miles
            }
            let stepDays = days(of: .steps)
            if !stepDays.isEmpty { status.steps = steps.filter { stepDays.contains($0.key) } }
        }
        return status
    }

    /// Same content, ignoring the timestamp: worth uploading only if this differs.
    func sameContent(as other: FriendStatus?) -> Bool {
        guard var other else { return false }
        other.updatedAt = updatedAt
        return self == other
    }
}

/// One day's training, for workout challenges.
struct WorkoutDay: Codable, Equatable {
    var minutes: Int
    var sessions: Int
    /// Weight × reps across every logged set, in lb.
    var volume: Double
}

/// Calendar days as "yyyy-MM-dd" strings in the local calendar, so two
/// people compare "Tuesday" with "Tuesday" without shipping time zones.
enum DayKey {
    static func string(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let bits = key.split(separator: "-").compactMap { Int($0) }
        guard bits.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: bits[0], month: bits[1], day: bits[2]))
    }

    /// Keys for each day from `start` through `end`, inclusive.
    static func range(from start: Date, to end: Date, calendar: Calendar = .current) -> [String] {
        var keys: [String] = []
        var d = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        while d <= last {
            keys.append(string(d, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }
        return keys
    }

    /// The current week (the calendar's own first weekday) through today.
    static func thisWeek(now: Date = Date(), calendar: Calendar = .current) -> [String] {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        return range(from: start, to: now, calendar: calendar)
    }
}

// MARK: - Leaderboard

struct LeaderboardEntry: Identifiable, Equatable {
    let id: String        // friend ID, or `Leaderboard.meID`
    let name: String
    /// Sum of daily completion as points: a perfect day is 100.
    let points: Int
    let rank: Int
}

enum Leaderboard {
    static let meID = "me"

    /// Points over `days`: each day is worth 0–100, the share of that
    /// person's own goals they hit.
    static func points(_ status: FriendStatus, days: [String]) -> Int {
        Int(days.reduce(0) { $0 + (status.history[$1] ?? 0) * 100 }.rounded())
    }

    /// Ranked best-first; ties share a rank.
    static func rank(_ people: [(id: String, status: FriendStatus)], days: [String]) -> [LeaderboardEntry] {
        let scored = people.map { (id: $0.id, name: $0.status.name, points: points($0.status, days: days)) }
            .sorted { $0.points != $1.points ? $0.points > $1.points : $0.name < $1.name }
        var result: [LeaderboardEntry] = []
        for (i, p) in scored.enumerated() {
            let rank = i > 0 && result[i - 1].points == p.points ? result[i - 1].rank : i + 1
            result.append(LeaderboardEntry(id: p.id, name: p.name, points: p.points, rank: rank))
        }
        return result
    }
}

// MARK: - Challenges

/// A head-to-head (or group) challenge. Lives in its creator's shared zone,
/// so everyone in it can read it; scores come from each person's history.
struct Challenge: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// Most points (daily % of own goals) over the window.
        case points
        /// Most days with every goal closed.
        case perfectDays
        /// Most minutes of logged workouts.
        case workoutMinutes
        /// Most workouts logged.
        case workoutCount
        /// Most total volume (weight × reps).
        case volume
        /// Heaviest set of one exercise (`Challenge.exercise`).
        case liftPR
        /// Most miles in recorded workouts.
        case miles
        /// Most steps, from Apple Health.
        case steps

        var id: String { rawValue }

        /// Workout challenges share the workout numbers they compare.
        var isWorkout: Bool { [.workoutMinutes, .workoutCount, .volume, .liftPR, .miles, .steps].contains(self) }
        /// Nobody's numbers are shared until they join.
        var asksToJoin: Bool { self == .miles || self == .steps }

        static var goalKinds: [Kind] { allCases.filter { !$0.isWorkout } }
        static var workoutKinds: [Kind] { allCases.filter { $0.isWorkout && (offersHealthTotals || !$0.asksToJoin) } }
        /// Steps and miles come from Apple Health and are stored in iCloud,
        /// which App Review guideline 5.1.3(ii) may not allow. False takes
        /// them out of New challenge.
        static let offersHealthTotals = true

        var label: String {
            switch self {
            case .points: "Most goal points"
            case .perfectDays: "Most perfect days"
            case .workoutMinutes: "Most workout minutes"
            case .workoutCount: "Most workouts"
            case .volume: "Most weight lifted"
            case .liftPR: "Lift PR"
            case .miles: "Most distance"
            case .steps: "Most steps"
            }
        }
        var detail: String {
            switch self {
            case .points: "Each day earns up to 100 points for the share of your own goals you hit."
            case .perfectDays: "A day counts only when every goal you track is closed."
            case .workoutMinutes: "Every minute of every workout you log counts."
            case .workoutCount: "Each workout you log is a point."
            case .volume: "Weight × reps, added up across every set you log."
            case .liftPR: "Your heaviest set of one exercise during the challenge wins."
            case .miles: "Distance from workouts recorded by a watch or phone: runs, rides, walks, and swims."
            case .steps: "Daily steps from Apple Health."
            }
        }
        /// What a score is counted in.
        var unit: String {
            switch self {
            case .points: "pts"
            case .perfectDays: "days"
            case .workoutMinutes: "min"
            case .workoutCount: "workouts"
            case .volume, .liftPR: Units.weightUnit
            case .miles: Units.distanceUnit
            case .steps: "steps"
            }
        }
        /// Miles are scored in tenths, so close races aren't ties.
        func scoreText(_ score: Int) -> String {
            switch self {
            case .miles: Units.number(Units.shownDistance(Double(score) / 10))
            case .volume, .liftPR: Units.number(Units.shownWeight(Double(score)), 0...(self == .liftPR ? 1 : 0))
            default: score.formatted()
            }
        }
    }

    var id: String
    var creatorID: String
    /// Everyone taking part, creator included.
    var participantIDs: [String]
    var kind: Kind
    var start: String     // DayKey
    var end: String       // DayKey, inclusive
    var createdAt: Date
    /// The exercise for a lift-PR challenge.
    var exercise: String? = nil
    /// Starts again when it ends. `start` and `end` are the first round.
    var repeats: Repeat? = nil

    enum Repeat: String, Codable, CaseIterable, Identifiable {
        case weekly, monthly
        var id: String { rawValue }
        var label: String { self == .weekly ? "Every week" : "Every month" }
    }

    /// The first day of round `n`, always counted from the original start so
    /// one that began on the 31st doesn't drift.
    private func roundStart(_ n: Int) -> Date? {
        guard let repeats, let first = DayKey.date(start) else { return nil }
        return repeats == .weekly ? Calendar.current.date(byAdding: .day, value: 7 * n, to: first)
            : Calendar.current.date(byAdding: .month, value: n, to: first)
    }

    private func round(_ n: Int) -> Challenge? {
        guard n >= 0, let from = roundStart(n), let next = roundStart(n + 1),
              let to = Calendar.current.date(byAdding: .day, value: -1, to: next) else { return nil }
        var copy = self
        copy.start = DayKey.string(from)
        copy.end = DayKey.string(to)
        return copy
    }

    private func roundNumber(today: String) -> Int {
        guard let first = DayKey.date(start), let now = DayKey.date(today), now > first else { return 0 }
        var n = Calendar.current.dateComponents([.day], from: first, to: now).day.map { $0 / (repeats == .weekly ? 7 : 31) } ?? 0
        while let next = roundStart(n + 1), next <= now { n += 1 }
        return n
    }

    /// The round being played, or the challenge itself when it doesn't repeat.
    func round(on today: String) -> Challenge {
        repeats == nil ? self : round(roundNumber(today: today)) ?? self
    }

    /// The round being played and the one before it.
    func recentRounds(today: String) -> [Challenge] {
        guard repeats != nil else { return [self] }
        let n = roundNumber(today: today)
        return [round(n), round(n - 1)].compactMap { $0 }
    }

    /// "Lift PR — Bench Press".
    var title: String {
        if kind == .liftPR, let exercise { return "\(exercise) PR" }
        return kind.label
    }

    var days: [String] {
        guard let s = DayKey.date(start), let e = DayKey.date(end) else { return [] }
        return DayKey.range(from: s, to: e)
    }

    func isOver(today: String) -> Bool { today > end }
    func hasStarted(today: String) -> Bool { today >= start }

    func score(_ status: FriendStatus) -> Int {
        switch kind {
        case .points:
            return Leaderboard.points(status, days: days)
        case .perfectDays:
            return days.filter { (status.history[$0] ?? 0) >= 0.999 }.count
        case .workoutMinutes:
            return days.reduce(0) { $0 + (status.workouts?[$1]?.minutes ?? 0) }
        case .workoutCount:
            return days.reduce(0) { $0 + (status.workouts?[$1]?.sessions ?? 0) }
        case .volume:
            return Int(days.reduce(0.0) { $0 + (status.workouts?[$1]?.volume ?? 0) }.rounded())
        case .liftPR:
            guard let exercise = exercise?.lowercased(), let byDay = status.lifts?[exercise] else { return 0 }
            return Int(days.compactMap { byDay[$0] }.max() ?? 0)
        case .miles:
            return Int((days.reduce(0.0) { $0 + (status.miles?[$1] ?? 0) } * 10).rounded())
        case .steps:
            return days.reduce(0) { $0 + (status.steps?[$1] ?? 0) }
        }
    }

    /// Standings among whoever's status we can see, best first.
    func standings(_ people: [(id: String, status: FriendStatus)]) -> [(id: String, name: String, score: Int)] {
        people.filter { participantIDs.contains($0.id) }
            .map { (id: $0.id, name: $0.status.name, score: score($0.status)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
    }
}

// MARK: - Things worth a notification

enum SocialEvent: Equatable {
    case closedAllGoals(name: String)
    case streakMilestone(name: String, days: Int)

    var title: String {
        switch self {
        case .closedAllGoals(let name): "\(name) closed every goal today 🎉"
        case .streakMilestone(let name, let days): "\(name) hit a \(days)-day streak 🔥"
        }
    }

    var body: String {
        switch self {
        case .closedAllGoals: "Send them a cheer — or go close yours."
        case .streakMilestone: "Tell them it shows."
        }
    }

    static let streakMilestones = [7, 14, 21, 30, 50, 75, 100, 150, 200, 250, 300, 365, 500, 730, 1000]

    /// What changed between the last status we saw for a friend and this one.
    /// A first sighting (no `old`) is never news.
    static func diff(old: FriendStatus?, new: FriendStatus, today: String) -> [SocialEvent] {
        guard let old else { return [] }
        var events: [SocialEvent] = []
        let wasClosed = old.day == new.day && old.closedAllGoals(today: today)
        if new.closedAllGoals(today: today) && !wasClosed {
            events.append(.closedAllGoals(name: new.name))
        }
        if let before = old.streak, let now = new.streak, now > before,
           let hit = streakMilestones.last(where: { $0 > before && $0 <= now }) {
            events.append(.streakMilestone(name: new.name, days: hit))
        }
        return events
    }
}

// MARK: - Cheers & nudges

/// A short message from one friend to another, delivered as a push.
/// A message I sent. Kept on this phone: iCloud only hands back the ones sent
/// to me.
struct SentMessage: Codable, Identifiable, Equatable {
    var id: String
    var to: String
    var kind: CheerMessage.Kind
    var text: String
    var sentAt: Date
    /// The two keys it was sealed between; nil when it went as plain text.
    var sealedFor: Data? = nil
    /// How many to keep, all friends together.
    static let most = 400
}

/// One line of a conversation, from either side.
struct ThreadLine: Identifiable, Equatable {
    let id: String
    let mine: Bool
    let kind: CheerMessage.Kind
    let topic: CheerMessage.Topic?
    let text: String
    let sentAt: Date
    var sealed = false
    var unreadable = false
    /// The emoji each of us put on it.
    var myReaction: String? = nil
    var theirReaction: String? = nil

    /// Both sides in the order they were said, with reactions by message.
    static func between(_ friendID: String, received: [CheerMessage], sent: [SentMessage],
                        mine: [String: String] = [:], theirs: [String: String] = [:]) -> [ThreadLine] {
        (received.filter { $0.fromID == friendID }.map {
            ThreadLine(id: $0.id, mine: false, kind: $0.kind, topic: $0.topic, text: $0.text, sentAt: $0.sentAt,
                       sealed: $0.sealed, unreadable: $0.unreadable, myReaction: mine[$0.id], theirReaction: theirs[$0.id])
        } + sent.filter { $0.to == friendID }.map {
            ThreadLine(id: $0.id, mine: true, kind: $0.kind, topic: CheerMessage.topic(of: $0.id), text: $0.text, sentAt: $0.sentAt,
                       sealed: $0.sealedFor != nil, myReaction: mine[$0.id], theirReaction: theirs[$0.id])
        }).sorted { ($0.sentAt, $0.id) < ($1.sentAt, $1.id) }
    }
}

struct CheerMessage: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case cheer, nudge, challenge
        var id: String { rawValue }
    }

    let id: String
    let fromID: String
    let fromName: String
    let kind: Kind
    let text: String
    let sentAt: Date
    /// Came encrypted, and whether this phone couldn't open it.
    var sealed = false
    var unreadable = false

    /// What a message is about, carried at the front of its record name so
    /// CloudKit's schema doesn't have to know.
    enum Topic: String, CaseIterable { case reply, workout, session, coach, post }
    var topic: Topic? { Self.topic(of: id) }
    static func topic(of id: String) -> Topic? { Topic.allCases.first { id.hasPrefix($0.rawValue + "-") } }

    static let cheers = ["Let's go! 🎉", "You crushed it 💪", "Proud of you 👏", "On fire today 🔥"]
    static let nudges = ["Still time to close your goals ⏰", "Your rings are waiting 👀",
                         "Don't let me win this one 😤", "Quick workout? I'll wait 🏃"]
    static let replies = ["Thank you! 🙏", "Right back at you 💪", "On it 🏃", "❤️"]
}
