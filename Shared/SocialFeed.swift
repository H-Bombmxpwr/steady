import Foundation

// The Friends feed: what friends chose to share, in one list. No CloudKit
// here: `FriendFeed` carries it.

/// Something worth telling friends that happened in the app. Travels in
/// `FriendStatus`, for two weeks. `kind` is a plain string so a version that
/// adds one doesn't stop older ones reading the rest.
struct FeedMoment: Codable, Equatable, Identifiable {
    static let workout = "workout", streak = "streak", badge = "badge"
    static let keepDays = 14

    var id: String
    var kind: String
    var at: Date
    /// The workout's name, or the badge's ID.
    var name: String?
    /// Days for a streak, minutes for a workout.
    var number: Int?
    var category: String?

    /// `workoutsSince` is when sharing finished workouts was turned on, nil
    /// while it's off. Nothing from before then is ever included.
    static func recent(plan: Plan, streak: Int?, badges: [String], badgeDates: [String: Date] = [:], workoutsSince: Date?, now: Date = Date()) -> [FeedMoment] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let oldest = cal.date(byAdding: .day, value: -keepDays, to: today) ?? today
        var out: [FeedMoment] = []

        if let streak {
            for hit in SocialEvent.streakMilestones where hit <= streak {
                // Today counts only once it's closed, so this can land a day
                // late, never early.
                guard let date = cal.date(byAdding: .day, value: hit - streak, to: now), date >= oldest else { continue }
                out.append(FeedMoment(id: "streak-\(hit)-\(DayKey.string(date))", kind: Self.streak, at: date, number: hit))
            }
        }

        let tracked = plan.days.filter(\.hasActivity).map(\.date).sorted()
        for badge in badges where badge.hasPrefix("tracked") {
            guard let n = Int(badge.dropFirst(7)), n > 0, tracked.count >= n, tracked[n - 1] >= oldest else { continue }
            out.append(FeedMoment(id: "badge-\(badge)", kind: Self.badge, at: evening(of: tracked[n - 1], now: now), name: badge))
        }

        for badge in badges where !badge.hasPrefix("tracked") && !badge.hasPrefix("streak") {
            guard let day = badgeDates[badge], day >= oldest, day <= now else { continue }
            out.append(FeedMoment(id: "badge-\(badge)", kind: Self.badge, at: evening(of: day, now: now), name: badge))
        }

        if let workoutsSince {
            for day in plan.days where day.date >= oldest {
                for log in day.workouts {
                    let at = cal.date(byAdding: .minute, value: log.minutesOfDay, to: cal.startOfDay(for: day.date)) ?? day.date
                    guard at >= workoutsSince || log.createdAt >= workoutsSince, day.date >= cal.startOfDay(for: workoutsSince) else { continue }
                    out.append(FeedMoment(id: "workout-\(Int(log.createdAt.timeIntervalSince1970 * 1000))", kind: Self.workout,
                                          at: min(at, now), name: log.name, number: log.minutes, category: log.categoryRaw))
                }
            }
        }
        return out.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }

    /// A day's news is placed at 9 in the evening, or now if it's not that late.
    static func evening(of date: Date, now: Date) -> Date {
        min(now, Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: date) ?? date)
    }
}

/// Something someone wrote, with or without a photo.
struct FeedPost: Codable, Equatable, Identifiable {
    static let keepDays = 90

    var postID: String
    var text: String
    var at: Date
    var hasPhoto: Bool
    var id: String { postID }
}

/// One person's answers to things in the feed, kept in their own zone because
/// nobody can write to anyone else's.
struct FeedAnswers: Codable, Equatable {
    struct Comment: Codable, Equatable, Identifiable { var id: String; var text: String; var at: Date }
    struct Answer: Codable, Equatable {
        var emoji: String?
        var comments: [Comment] = []
        var at: Date
        var isEmpty: Bool { emoji == nil && comments.isEmpty }
    }
    /// By `FeedItem.id`.
    var feedAnswers: [String: Answer] = [:]

    static let emoji = ["❤️", "🔥", "💪", "👏", "😂"]

    mutating func react(_ emoji: String?, to item: String, now: Date = Date()) {
        var a = feedAnswers[item] ?? Answer(at: now)
        a.emoji = emoji
        a.at = now
        feedAnswers[item] = a.isEmpty ? nil : a
    }
    mutating func comment(_ text: String, on item: String, now: Date = Date()) {
        var a = feedAnswers[item] ?? Answer(at: now)
        a.comments.append(Comment(id: UUID().uuidString, text: text, at: now))
        a.at = now
        feedAnswers[item] = a
    }
    mutating func removeComment(_ id: String, from item: String) {
        feedAnswers[item]?.comments.removeAll { $0.id == id }
        if feedAnswers[item]?.isEmpty == true { feedAnswers[item] = nil }
    }
    /// What it answered has dropped out of the feed.
    mutating func prune(now: Date = Date()) {
        feedAnswers = feedAnswers.filter { $0.value.at.addingTimeInterval(Double(FeedPost.keepDays) * 86400) > now }
    }
}

/// One entry in the feed.
struct FeedItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case goals
        case streak(Int)
        case badge(String)
        case workout(name: String, minutes: Int, category: String)
        case win(title: String, score: String)
        case post(FeedPost)
    }
    /// Whose it is, then what: the same on everyone's phone, so answers from
    /// different people meet.
    var id: String
    var ownerID: String
    var name: String
    var at: Date
    var kind: Kind
    /// Known by its day only, so no time is shown.
    var dayOnly = false

    static let days = 14

    static func build(people: [(id: String, status: FriendStatus)], posts: [String: [FeedPost]],
                      results: [ChallengeResult], hidden: Set<String> = [], now: Date = Date()) -> [FeedItem] {
        let cal = Calendar.current
        let today = DayKey.string(now)
        let oldest = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)) ?? now
        var out: [FeedItem] = []
        func add(_ owner: String, _ name: String, _ id: String, _ at: Date, _ kind: Kind, dayOnly: Bool = false) {
            out.append(FeedItem(id: "\(owner)|\(id)", ownerID: owner, name: name, at: at, kind: kind, dayOnly: dayOnly))
        }

        for person in people {
            let s = person.status
            // No goals shown means they keep them private, and closing every
            // one would give that away.
            if !s.goals.isEmpty {
                for (key, share) in s.history where share >= 0.999 {
                    guard let date = DayKey.date(key), date >= oldest, key <= today else { continue }
                    // Today is news only once it's closed today, by their clock.
                    if key == today, !s.closedAllGoals(today: today) { continue }
                    let at = key == s.day ? min(now, s.updatedAt) : FeedMoment.evening(of: date, now: now)
                    add(person.id, s.name, "goals-\(key)", at, .goals, dayOnly: true)
                }
            }
            for m in s.moments ?? [] where m.at >= oldest && m.at <= now.addingTimeInterval(86400) {
                switch m.kind {
                case FeedMoment.streak: if let n = m.number { add(person.id, s.name, m.id, m.at, .streak(n), dayOnly: true) }
                case FeedMoment.badge: if let id = m.name { add(person.id, s.name, m.id, m.at, .badge(id), dayOnly: true) }
                case FeedMoment.workout:
                    add(person.id, s.name, m.id, m.at, .workout(name: m.name ?? "Workout", minutes: m.number ?? 0, category: m.category ?? "other"))
                default: break
                }
            }
            for post in posts[person.id] ?? [] { add(person.id, s.name, "post-\(post.id)", post.at, .post(post)) }
        }
        let names = Dictionary(people.map { ($0.id, $0.status.name) }, uniquingKeysWith: { a, _ in a })
        for r in results {
            guard let end = DayKey.date(r.end), end >= oldest else { continue }
            for winner in r.winnerIDs {
                guard let name = names[winner] else { continue }
                add(winner, name, "win-\(r.id)", FeedMoment.evening(of: end, now: now), .win(title: r.title, score: r.score), dayOnly: true)
            }
        }
        return out.filter { !hidden.contains($0.id) }.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id < $1.id }
    }
}
