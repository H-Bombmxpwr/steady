import Foundation

// Things friends send each other, and what's worked out from what they already
// share. No CloudKit here: `SocialService` carries it.

// MARK: - A workout, as sent

/// A workout from someone's library, reduced to what a friend needs to do it.
struct SharedWorkout: Codable, Equatable {
    struct Exercise: Codable, Equatable {
        var name: String
        var sets: Int
        var reps: Int
        var repLow: Int?
        var repHigh: Int?
        /// Only when the sender chose to include their weights.
        var weightLbs: Double?
        var superset: String?
        var rest: Int?
    }

    var name: String
    var minutes: Int
    var outdoor: Bool
    var category: String
    var notes: String?
    var exercises: [Exercise]

    init(_ preset: WorkoutPreset, weights: Bool, notes: Bool) {
        name = preset.name
        minutes = preset.defaultMinutes
        outdoor = preset.outdoor
        category = preset.categoryRaw
        self.notes = notes ? preset.notes : nil
        exercises = preset.orderedExercises.map {
            Exercise(name: $0.name, sets: $0.sets, reps: $0.reps, repLow: $0.repRangeLow, repHigh: $0.repRangeHigh,
                     weightLbs: weights ? $0.weightLbs : nil, superset: $0.superset, rest: $0.restSeconds)
        }
    }

    func makePreset(named name: String? = nil) -> WorkoutPreset {
        let preset = WorkoutPreset(name: name ?? self.name, defaultMinutes: minutes, outdoor: outdoor,
                                   category: WorkoutCategory(rawValue: category) ?? .other, notes: notes)
        preset.exercises = exercises.enumerated().map { i, e in
            let made = PresetExercise(name: e.name, orderIndex: i, sets: e.sets, reps: e.reps, weightLbs: e.weightLbs)
            made.repRangeLow = e.repLow
            made.repRangeHigh = e.repHigh
            made.superset = e.superset
            made.restSeconds = e.rest
            return made
        }
        return preset
    }
}

// MARK: - Offers

/// Something one person sent particular friends: a workout to keep, or, with
/// `startsAt`, a session to do together.
struct FriendOffer: Codable, Identifiable, Equatable {
    var id: String
    var fromID: String
    var fromName: String
    var to: [String]
    var createdAt: Date
    var name: String
    var minutes: Int
    var category: String
    var intensity: String
    var workout: SharedWorkout?
    /// A moment, not a clock time, so friends in two time zones meet.
    var startsAt: Date?
    var cancelled: Bool?

    static let keepDays = 30.0

    var isSession: Bool { startsAt != nil }
    var isCancelled: Bool { cancelled == true }
    var endsAt: Date? { startsAt?.addingTimeInterval(Double(minutes) * 60) }

    /// Sessions until they're over; workouts for a month.
    func isCurrent(now: Date = Date()) -> Bool {
        if let endsAt { return endsAt > now }
        return createdAt.addingTimeInterval(Self.keepDays * 86400) > now
    }
}

/// An answer to an offer or a challenge. It sits in the answerer's own shared
/// zone, since nobody can write to anyone else's.
struct FriendReply: Codable, Equatable {
    enum Answer: String, Codable { case yes, no }
    var about: String
    var answer: Answer
    var at: Date
}

// MARK: - Streaks together

/// Days in a row two friends both closed every goal. Statuses carry five
/// weeks, so the start is remembered to let a streak grow past that.
struct PairStreak: Codable, Equatable {
    var start: String
    var through: String

    var days: Int {
        guard let s = DayKey.date(start), let e = DayKey.date(through) else { return 0 }
        return (Calendar.current.dateComponents([.day], from: s, to: e).day ?? 0) + 1
    }

    static func update(_ previous: PairStreak?, mine: [String: Double], theirs: [String: Double],
                       now: Date = Date()) -> PairStreak? {
        let cal = Calendar.current
        func key(_ ago: Int) -> String { DayKey.string(cal.date(byAdding: .day, value: -ago, to: now) ?? now) }
        func both(_ k: String) -> Bool { (mine[k] ?? 0) >= 0.999 && (theirs[k] ?? 0) >= 0.999 }

        // Today only counts once it's closed; it can't break a streak.
        let last = both(key(0)) ? 0 : 1
        guard both(key(last)) else {
            // Yesterday missing altogether means someone hasn't synced, not
            // that they missed it. Hold what's known for a couple of days.
            guard mine[key(1)] == nil || theirs[key(1)] == nil, let previous, previous.through >= key(3) else { return nil }
            return previous
        }
        var first = last
        while both(key(first + 1)) { first += 1 }

        var start = key(first)
        // Stopped by the end of what's shared, not by a missed day: carry on
        // from what was already known.
        let before = key(first + 1)
        if mine[before] == nil || theirs[before] == nil,
           let previous, previous.start < start, previous.through >= before {
            start = previous.start
        }
        return PairStreak(start: start, through: key(last))
    }
}

// MARK: - Finished challenges

struct ChallengeResult: Codable, Equatable, Identifiable {
    var challengeID: String
    var title: String
    var start: String
    var end: String
    var winnerIDs: [String]
    var winnerNames: [String]
    var score: String
    /// Who was in it and what it was, to keep score between two people and to
    /// play it again. Missing from results kept before these were.
    var participantIDs: [String]? = nil
    var kind: Challenge.Kind? = nil
    var exercise: String? = nil

    var id: String { "\(challengeID)|\(start)" }

    /// "You" for your own ID.
    func winners(myID: String?) -> String {
        ListFormatter.localizedString(byJoining: zip(winnerIDs, winnerNames).map { $0 == myID ? "You" : $1 })
    }

    /// The result of a round that's over, or nil when nobody scored or the
    /// numbers it needs are no longer shared.
    static func of(_ round: Challenge, people: [(id: String, status: FriendStatus)], today: String) -> ChallengeResult? {
        guard round.isOver(today: today), let now = DayKey.date(today) else { return nil }
        let reach = round.kind.isWorkout ? 7 : FriendStatus.historyDays - 1
        guard let oldest = Calendar.current.date(byAdding: .day, value: -reach, to: now) else { return nil }
        guard (round.kind.isWorkout ? round.end : round.start) >= DayKey.string(oldest) else { return nil }
        let standings = round.standings(people)
        guard let best = standings.first?.score, best > 0 else { return nil }
        let won = standings.filter { $0.score == best }
        return ChallengeResult(challengeID: round.id, title: round.title, start: round.start, end: round.end,
                               winnerIDs: won.map(\.id), winnerNames: won.map(\.name),
                               score: "\(round.kind.scoreText(best)) \(round.kind.unit)",
                               participantIDs: round.participantIDs, kind: round.kind, exercise: round.exercise)
    }
}

/// How two people have done in the challenges they were both in.
struct HeadToHead: Equatable {
    var mine = 0, theirs = 0, ties = 0
    /// Newest first.
    var results: [ChallengeResult] = []

    /// `challenges` fills in who was in results kept before that was noted.
    static func between(_ me: String, _ them: String, results: [ChallengeResult], challenges: [Challenge]) -> HeadToHead {
        var out = HeadToHead()
        for r in results {
            guard let people = r.participantIDs ?? challenges.first(where: { $0.id == r.challengeID })?.participantIDs,
                  people.contains(me), people.contains(them) else { continue }
            out.results.append(r)
            switch (r.winnerIDs.contains(me), r.winnerIDs.contains(them)) {
            case (true, true): out.ties += 1
            case (true, false): out.mine += 1
            case (false, true): out.theirs += 1
            // Someone else won it.
            case (false, false): break
            }
        }
        return out
    }
}

// MARK: - The week in review

struct WeeklyRecap: Equatable {
    struct Line: Equatable { var id: String; var name: String; var value: Int }
    var days: [String]
    var top: Line
    var improved: Line?
    var streak: Line?
    var results: [ChallengeResult]

    /// The seven days before the latest Sunday. Shown Sunday and Monday.
    static func build(people: [(id: String, status: FriendStatus)], results: [ChallengeResult],
                      now: Date = Date()) -> WeeklyRecap? {
        let cal = Calendar.current
        let sinceSunday = cal.component(.weekday, from: now) - 1
        guard sinceSunday <= 1, people.count > 1 else { return nil }
        func keys(_ range: ClosedRange<Int>) -> [String] {
            range.reversed().compactMap { cal.date(byAdding: .day, value: -(sinceSunday + $0), to: now).map { DayKey.string($0) } }
        }
        let week = keys(1...7), prior = keys(8...14)
        let ranked = Leaderboard.rank(people, days: week)
        guard let first = ranked.first, first.points > 0 else { return nil }

        let gains = people.compactMap { p -> Line? in
            // Someone who only just joined hasn't improved, they've started.
            guard prior.contains(where: { (p.status.history[$0] ?? 0) > 0 }) else { return nil }
            let gain = Leaderboard.points(p.status, days: week) - Leaderboard.points(p.status, days: prior)
            return gain > 0 ? Line(id: p.id, name: p.status.name, value: gain) : nil
        }
        let streaks = people.compactMap { p in p.status.streak.map { Line(id: p.id, name: p.status.name, value: $0) } }
        return WeeklyRecap(days: week, top: Line(id: first.id, name: first.name, value: first.points),
                           improved: gains.max { $0.value < $1.value },
                           streak: streaks.filter { $0.value > 1 }.max { $0.value < $1.value },
                           results: results.filter { week.contains($0.end) })
    }
}

// MARK: - Training with friends, on the plan

extension PlannedWorkout {
    static let friendsSource = "friends"
    /// Came from a friend. It joins the day's other training instead of
    /// replacing the weekly schedule the way a coach's plan does.
    var isFromFriend: Bool { source == Self.friendsSource }

    static let coachPrefix = "coach:"
    var isFromCoach: Bool { source.hasPrefix(Self.coachPrefix) }
    var coachName: String? { isFromCoach ? String(source.dropFirst(Self.coachPrefix.count)) : nil }

    /// On top of whatever else the day holds, rather than in place of it.
    var joinsDay: Bool { isFromFriend || isFromCoach }
}

extension Plan {
    /// Put a friend's workout in the library, under a name that's free.
    @discardableResult
    func addSharedWorkout(_ workout: SharedWorkout, from friend: String) -> WorkoutPreset {
        let taken = Set(presets.map { $0.name.lowercased() })
        var name = workout.name, n = 2
        if taken.contains(name.lowercased()) { name = "\(workout.name) (\(friend))" }
        while taken.contains(name.lowercased()) { name = "\(workout.name) (\(friend) \(n))"; n += 1 }
        let preset = workout.makePreset(named: name)
        presets.append(preset)
        return preset
    }

    func plannedSession(for offerID: String) -> PlannedWorkout? {
        plannedWorkouts.first { $0.isFromFriend && $0.externalID == offerID }
    }

    /// `with` is who's coming, for the session's notes.
    func planSession(_ offer: FriendOffer, at date: Date, name: String? = nil, with: String) {
        guard plannedSession(for: offer.id) == nil else { return }
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        plannedWorkouts.append(PlannedWorkout(
            date: date, name: name ?? offer.name, minutes: offer.minutes, hour: time.hour ?? 7, minute: time.minute ?? 0,
            category: WorkoutCategory(rawValue: offer.category) ?? .other,
            intensity: WorkoutIntensity(rawValue: offer.intensity) ?? .moderate,
            details: with, source: PlannedWorkout.friendsSource, externalID: offer.id))
    }
}
