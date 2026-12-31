import CryptoKit
import Foundation

// Coaching between friends: what a coach puts on someone's calendar, and what
// the coach sees back.
//
// Everything a person shares sits in one iCloud zone that all their friends
// can read, and nobody can write to anyone else's. So each side writes in
// their own zone, sealed so that only the other can open it.

// MARK: - Sealed between two people

/// Something only the two people whose keys made it can open.
struct SealedNote: Codable, Equatable {
    /// The public keys of who sealed it and who it's for.
    var from: Data
    var to: Data
    var box: Data

    enum Problem: Error { case notForMe }

    static func seal(_ value: some Encodable, mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data,
                     context: String) throws -> SealedNote {
        let key = try symmetricKey(mine: mine, theirs: theirs, context: context)
        let box = try ChaChaPoly.seal(JSONEncoder().encode(value), using: key, authenticating: Data(context.utf8))
        return SealedNote(from: mine.publicKey.rawRepresentation, to: theirs, box: box.combined)
    }

    /// Either of the two can open it, so its author can read it back.
    func open<T: Decodable>(_ type: T.Type, mine: Curve25519.KeyAgreement.PrivateKey, context: String) throws -> T {
        let me = mine.publicKey.rawRepresentation
        guard me == from || me == to else { throw Problem.notForMe }
        let key = try Self.symmetricKey(mine: mine, theirs: me == from ? to : from, context: context)
        let data = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: box), using: key, authenticating: Data(context.utf8))
        return try JSONDecoder().decode(type, from: data)
    }

    private static func symmetricKey(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, context: String) throws -> SymmetricKey {
        try mine.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs))
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("steady.coaching.v1".utf8),
                                     sharedInfo: Data(context.utf8), outputByteCount: 32)
    }
}

// MARK: - What the coach writes

/// One session a coach put on someone's calendar.
struct CoachSession: Codable, Identifiable, Equatable {
    var id: String
    /// `DayKey`
    var day: String
    var name: String
    var minutes: Int
    var hour: Int
    var minute: Int
    var category: String
    var intensity: String
    var notes: String?
    var workout: SharedWorkout?
    /// Goes up with every change the coach makes, so a session the person has
    /// moved for themselves isn't moved back by the next sync.
    var rev = 1

    var externalID: String { Self.externalID(id) }
    static func externalID(_ id: String) -> String { "coach-\(id)" }
}

/// In the coach's zone, one per person: the offer to coach them, then their
/// training. It stays behind when it's over so the other side hears about it.
struct CoachPlan: Codable, Equatable {
    var coaching: String
    var offeredAt: Date
    var endedAt: Date?
    /// `[CoachSession]`, in iCloud.
    var sealed: SealedNote?
    /// The same on the server, where the whole record is sealed.
    var sessions: [CoachSession]?

    static func context(coach: String, athlete: String) -> String { "plan|\(coach)|\(athlete)" }
}

// MARK: - What the person being coached writes

/// In the zone of whoever is being coached. Its being there is the
/// permission: without it, nothing a coach writes reaches the calendar.
struct CoachGrant: Codable, Equatable {
    var grantedTo: String
    var since: Date
    var endedAt: Date?
    /// `TrainingReport`, in iCloud.
    var sealed: SealedNote?
    /// The same on the server, where the whole record is sealed.
    var report: TrainingReport?
    var shares: CoachShares?

    /// Still on, as far as both sides have said. Whichever spoke last counts,
    /// so coaching that ended can start again.
    func isActive(plan: CoachPlan?) -> Bool {
        guard endedAt == nil else { return false }
        return !(plan?.endedAt.map { $0 >= since } ?? false)
    }

    static func context(coach: String, athlete: String) -> String { "report|\(coach)|\(athlete)" }
}

/// What a coach may see besides training. Each is off until it's turned on.
struct CoachShares: Codable, Equatable {
    var meals = false
    var food = false
    var sleep = false
    var any: Bool { meals || food || sleep }
}

/// What a coach sees: the training calendar, and how the sessions they set went.
struct TrainingReport: Codable, Equatable {
    enum State: String, Codable { case planned, done, skipped, missed }

    struct Lift: Codable, Equatable { var exercise: String; var reps: Int; var weightLbs: Double? }

    struct Result: Codable, Equatable {
        var minutes: Int
        var miles: Double?
        var lifts: [Lift]
        /// 1 to 10, and a line about it, when they said.
        var effort: Int?
        var note: String?
    }

    struct Session: Codable, Equatable {
        /// `CoachSession.id` when it's one the coach set.
        var coachID: String?
        var name: String
        var minutes: Int
        var hour: Int
        var minute: Int
        var category: String
        var intensity: String
        var state: State
        var result: Result?
    }

    struct Day: Codable, Equatable {
        var day: String
        var rest: Bool
        var sessions: [Session]
    }

    static let daysBack = 28, daysAhead = 42

    var days: [Day]
    /// Each of the coach's sessions that has come through, by its `rev`.
    var applied: [String: Int] = [:]

    // Only when they've turned it on, and never in iCloud, which isn't
    // allowed to hold health data (App Review 5.1.3).
    struct PlannedMeal: Codable, Equatable { var day: String; var meal: String; var name: String }
    struct EatenFood: Codable, Equatable { var name: String; var meal: String?; var calories: Int; var protein: Int }
    struct EatenDay: Codable, Equatable {
        var day: String
        var calories: Int, protein: Int
        var carbs: Double, fat: Double
        var goalCalories: Int, goalProtein: Int
        var foods: [EatenFood]
    }
    static let foodBack = 14, foodAhead = 14
    var planned: [PlannedMeal]?
    var eaten: [EatenDay]?
    /// Hours by the day they woke up.
    var sleep: [String: Double]?

    /// `shareDistance` is off where recorded miles mustn't go to iCloud.
    static func build(plan: Plan, applied: [String: Int] = [:], shareDistance: Bool = true, now: Date = Date()) -> TrainingReport {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let days = (-daysBack...daysAhead).compactMap { offset -> Day? in
            guard let date = cal.date(byAdding: .day, value: offset, to: today) else { return nil }
            let log = plan.dayLog(on: date)
            let sessions = plan.allSessions(on: date, log: log).map { s -> Session in
                let coachID = s.fromCoach ? String(s.skipKey.dropFirst(CoachSession.externalID("").count)) : nil
                let state: State = s.completed ? .done : log?.isWorkoutSkipped(s.skipKey) == true ? .skipped : date < today ? .missed : .planned
                let done = coachID != nil && s.completed ? log?.workoutLog(for: s) : nil
                return Session(coachID: coachID, name: s.name, minutes: s.minutes, hour: s.hour, minute: s.minute,
                               category: s.category.rawValue, intensity: s.intensity.rawValue, state: state,
                               result: done.map { Result($0, distance: shareDistance) })
            }
            let extras = plan.bonusWorkouts(on: date, log: log).map {
                Session(coachID: nil, name: $0.name, minutes: $0.minutes, hour: $0.minutesOfDay / 60, minute: $0.minutesOfDay % 60,
                        category: $0.categoryRaw, intensity: $0.intensityRaw, state: .done, result: nil)
            }
            return Day(day: DayKey.string(date), rest: sessions.isEmpty && extras.isEmpty && plan.isRestDay(on: date),
                       sessions: (sessions + extras).sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) })
        }
        // Empty days say nothing, and most are.
        return TrainingReport(days: days.filter { $0.rest || !$0.sessions.isEmpty }, applied: applied)
    }
}

extension TrainingReport.Result {
    init(_ log: WorkoutLog, distance: Bool) {
        self.init(minutes: log.minutes, miles: distance ? log.recordedMiles : nil,
                  lifts: log.sets.sorted { ($0.exerciseName, $0.setIndex) < ($1.exerciseName, $1.setIndex) }
                      .map { TrainingReport.Lift(exercise: $0.exerciseName, reps: $0.reps, weightLbs: $0.weightLbs) },
                  effort: log.effort, note: log.effortNote)
    }

    /// "Bench Press 8, 8, 6 @ 135 lb"
    var liftLines: [String] {
        var names: [String] = []
        for lift in lifts where !names.contains(lift.exercise) { names.append(lift.exercise) }
        return names.map { name in
            let sets = lifts.filter { $0.exercise == name }
            let weights = Set(sets.map { $0.weightLbs ?? 0 })
            if weights.count == 1, let w = weights.first {
                return "\(name) \(sets.map { "\($0.reps)" }.joined(separator: ", "))" + (w > 0 ? " @ \(Units.lift(w))" : "")
            }
            return "\(name) " + sets.map { s in "\(s.reps)" + ((s.weightLbs ?? 0) > 0 ? "×\(Units.weightValue(s.weightLbs!, 0...2))" : "") }.joined(separator: ", ")
        }
    }
}

extension DayLog {
    /// The log that finished this session. A finished session takes its log's
    /// time and length, so those find it when nothing links them outright.
    func workoutLog(for session: TrainingSession) -> WorkoutLog? {
        if let linked = workouts.first(where: { $0.scheduledKey == session.skipKey }) { return linked }
        let start = session.hour * 60 + session.minute
        return workouts.filter { $0.scheduledKey == nil && $0.minutesOfDay == start && ($0.minutes == session.minutes || $0.minutes == 0) }
            .min { a, _ in a.name.caseInsensitiveCompare(session.name) == .orderedSame }
    }
}

// MARK: - A coach's sessions, on the plan

extension Plan {
    /// Bring the calendar in line with what the coach has set. `applied` is
    /// each session's `rev` when it last came through; the new one is returned.
    ///
    /// Only today onward changes, never anything done. A session the person
    /// moved or took off stays that way until the coach changes it.
    func applyCoach(_ sessions: [CoachSession], from coach: String, applied: [String: Int],
                    addWorkout: (SharedWorkout) -> Void = { _ in }, now: Date = Date()) -> [String: Int] {
        let today = Calendar.current.startOfDay(for: now)
        var known = applied
        for session in sessions where known[session.id] != session.rev {
            guard let date = DayKey.date(session.day), date >= today else { continue }
            let mine = plannedWorkouts.first { $0.externalID == session.externalID }
            if let mine {
                guard mine.date >= today, !isDone(mine) else { known[session.id] = session.rev; continue }
                // Called off on the day it was; the coach has changed it since.
                dayLog(on: mine.date)?.setWorkoutSkipped(session.externalID, false)
            }
            let planned = mine ?? PlannedWorkout(date: date, name: session.name, externalID: session.externalID)
            planned.date = date
            planned.name = session.name
            planned.minutes = session.minutes
            planned.hour = session.hour
            planned.minute = session.minute
            planned.category = WorkoutCategory(rawValue: session.category) ?? .other
            planned.intensity = WorkoutIntensity(rawValue: session.intensity) ?? .moderate
            planned.details = session.notes
            planned.source = PlannedWorkout.coachPrefix + coach
            if mine == nil { plannedWorkouts.append(planned) }
            if let workout = session.workout { addWorkout(workout) }
            known[session.id] = session.rev
        }
        let still = Set(sessions.map(\.externalID))
        removeCoachSessions { $0.date >= today && !still.contains($0.externalID ?? "") && !self.isDone($0) }
        // What's gone from the coach's list and long past needn't be remembered.
        let ids = Set(sessions.map(\.id))
        return known.filter { ids.contains($0.key) }
    }

    private func isDone(_ planned: PlannedWorkout) -> Bool {
        allSessions(on: planned.date).contains { $0.skipKey == planned.externalID && $0.completed }
    }

    /// Coaching has ended: take off what's still to come, or keep it as the
    /// person's own.
    func endCoaching(keeping: Bool, now: Date = Date()) {
        let today = Calendar.current.startOfDay(for: now)
        if !keeping { removeCoachSessions { $0.date >= today && !self.isDone($0) } }
        for planned in plannedWorkouts where planned.isFromCoach {
            // One of the day's own now, which would hide the weekly schedule.
            if planned.date >= today { writeOutWeekly(on: planned.date) }
            planned.source = "manual"
        }
    }

    private func removeCoachSessions(_ which: (PlannedWorkout) -> Bool) {
        let doomed = plannedWorkouts.filter { $0.isFromCoach && which($0) }
        plannedWorkouts.removeAll { p in doomed.contains { $0 === p } }
        doomed.forEach { modelContext?.delete($0) }
    }
}

// MARK: - The coach's view

/// Someone's calendar as their coach sees it: what they last reported, with
/// the coach's own newer changes on top.
struct CoachedDay: Identifiable, Equatable {
    struct Item: Identifiable, Equatable {
        var session: TrainingReport.Session
        /// The coach's own copy, when it's theirs to change.
        var mine: CoachSession?
        /// Not on their calendar yet: their phone hasn't picked it up.
        var pending = false
        var id: String
    }
    var date: Date
    var rest: Bool
    var items: [Item]
    var id: Date { date }

    static func build(_ dates: [Date], report: TrainingReport?, sessions: [CoachSession]) -> [CoachedDay] {
        let applied = report?.applied ?? [:]
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Changed since they last reported: the coach's copy is the newer.
        let ahead = sessions.filter { applied[$0.id] != $0.rev }
        let reported = Dictionary((report?.days ?? []).map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        return dates.map { date in
            let key = DayKey.string(date)
            var items = (reported[key]?.sessions ?? []).enumerated().compactMap { i, s -> Item? in
                guard let id = s.coachID else { return Item(session: s, id: "\(key)|\(i)|\(s.name)") }
                // Taken off by the coach, or moved, and not picked up yet.
                if s.state == .planned, byID[id] == nil || ahead.contains(where: { $0.id == id }) { return nil }
                var mine = byID[id]
                mine?.day = key
                return Item(session: s, mine: s.state == .planned ? mine : nil, id: id)
            }
            items += ahead.filter { $0.day == key }.map {
                Item(session: TrainingReport.Session(coachID: $0.id, name: $0.name, minutes: $0.minutes, hour: $0.hour, minute: $0.minute,
                                                     category: $0.category, intensity: $0.intensity, state: .planned),
                     mine: $0, pending: true, id: $0.id)
            }
            return CoachedDay(date: date, rest: items.isEmpty && reported[key]?.rest == true,
                              items: items.sorted { ($0.session.hour, $0.session.minute) < ($1.session.hour, $1.session.minute) })
        }
    }
}

/// "2 added, 1 changed", for telling them their training was updated. No
/// names: it travels as an ordinary message.
enum CoachChanges {
    static func summary(from old: [CoachSession], to new: [CoachSession]) -> String? {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let added = after.keys.filter { before[$0] == nil }.count
        let gone = before.keys.filter { after[$0] == nil }.count
        let changed = after.values.filter { s in before[s.id].map { $0.rev != s.rev } ?? false }.count
        let parts = [(added, "added"), (changed, "changed"), (gone, "removed")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
