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

    /// Build my own status from the plan. Each person's targets come from
    /// their own mode, so this works the same for every kind of user.
    static func build(plan: Plan, profile: UserProfile, name: String,
                      shareGoals: Bool, shareStreak: Bool, now: Date = Date()) -> FriendStatus {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let byDate = Dictionary(plan.days.map { (cal.startOfDay(for: $0.date), $0) },
                                uniquingKeysWith: { a, _ in a })

        var goals: [GoalProgress] = []
        if shareGoals, let day = byDate[today] {
            let targets = CalorieEngine.targets(profile: profile, plan: plan, on: today)
            goals = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets)
        } else if shareGoals {
            goals = plan.enabledGoals
                .filter { $0 != .workout || plan.isWorkoutScheduled(on: today) }
                .filter { $0 != .supplements || !plan.supplementsDue(on: today).isEmpty }
                .map { GoalProgress(goal: $0, progress: 0, met: false) }
        }

        var history: [String: Double] = [:]
        let base = CalorieEngine.targets(profile: profile, plan: plan)
        for offset in 0..<historyDays {
            guard let date = cal.date(byAdding: .day, value: -offset, to: today),
                  date >= plan.historyStart else { break }
            // An unlogged day scores zero rather than "nothing asked".
            guard let day = byDate[date], day.hasActivity else {
                history[DayKey.string(date)] = 0
                continue
            }
            let targets = date == today ? CalorieEngine.targets(profile: profile, plan: plan, on: today) : base
            history[DayKey.string(date)] = CalorieEngine.completionFraction(day: day, plan: plan, targets: targets)
        }

        let streak = shareStreak ? CalorieEngine.streakStats(plan: plan, targets: base).current : nil
        return FriendStatus(name: name, day: DayKey.string(today), goals: goals,
                            streak: streak, history: history, updatedAt: now)
    }

    /// Same content, ignoring the timestamp: worth uploading only if this differs.
    func sameContent(as other: FriendStatus?) -> Bool {
        guard var other else { return false }
        other.updatedAt = updatedAt
        return self == other
    }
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
        var id: String { rawValue }
        var label: String {
            switch self {
            case .points: "Most goal points"
            case .perfectDays: "Most perfect days"
            }
        }
        var detail: String {
            switch self {
            case .points: "Each day earns up to 100 points for the share of your own goals you hit."
            case .perfectDays: "A day counts only when every goal you track is closed."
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
struct CheerMessage: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case cheer, nudge, challenge
        var id: String { rawValue }
    }

    let id: String
    let fromID: String
    let fromName: String
    let kind: Kind
    let text: String
    let sentAt: Date

    static let cheers = ["Let's go! 🎉", "You crushed it 💪", "Proud of you 👏", "On fire today 🔥"]
    static let nudges = ["Still time to close your goals ⏰", "Your rings are waiting 👀",
                         "Don't let me win this one 😤", "Quick workout? I'll wait 🏃"]
}
