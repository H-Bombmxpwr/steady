import Foundation

/// Every session of one exercise, and what they add up to.
struct LiftHistory: Identifiable {
    struct Session: Identifiable, Equatable {
        let date: Date
        let sets: [Progression.LoggedSet]
        var id: Date { date }

        private var counted: [Progression.LoggedSet] { sets.filter { $0.type != .warmup && $0.reps > 0 } }
        /// Nil for bodyweight, or when every set was too long to estimate from.
        var oneRepMax: Double? { counted.compactMap { OneRepMax.estimate(weight: $0.weight, reps: $0.reps) }.max() }
        var topWeight: Double? { counted.compactMap(\.weight).filter { $0 > 0 }.max() }
        var volume: Double { counted.reduce(0) { $0 + ($1.weight ?? 0) * Double($1.reps) } }
        var reps: Int { counted.reduce(0) { $0 + $1.reps } }
        var mostReps: Int { counted.map(\.reps).max() ?? 0 }
    }

    let name: String
    /// Oldest first.
    let sessions: [Session]
    var id: String { name.lowercased() }

    var isWeighted: Bool { sessions.contains { $0.topWeight != nil } }
    var best: Session? { sessions.filter { $0.oneRepMax != nil }.max { $0.oneRepMax! < $1.oneRepMax! } }
    var heaviest: Session? { sessions.filter { $0.topWeight != nil }.max { $0.topWeight! < $1.topWeight! } }

    /// Every exercise with a logged set, the latest done first.
    static func all(in plan: Plan, before: Date? = nil) -> [LiftHistory] {
        var found: [String: (name: String, days: [Date: [SetLog]])] = [:]
        for day in plan.days where before.map({ day.date < $0 }) ?? true {
            for set in day.workouts.flatMap(\.sets) where set.reps > 0 {
                let key = set.exerciseName.lowercased()
                found[key, default: (set.exerciseName, [:])].days[day.date, default: []].append(set)
            }
        }
        return found.values.map { name, days in
            LiftHistory(name: name, sessions: days.sorted { $0.key < $1.key }.map { date, sets in
                Session(date: date, sets: sets.sorted { $0.setIndex < $1.setIndex }
                    .map { .init(reps: $0.reps, weight: $0.weightLbs, type: SetType(stored: $0.setType)) })
            })
        }
        .sorted { ($1.sessions.last!.date, $0.name) < ($0.sessions.last!.date, $1.name) }
    }

    static func of(_ name: String, in plan: Plan) -> LiftHistory? {
        all(in: plan).first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
