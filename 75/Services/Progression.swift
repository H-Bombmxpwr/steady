import Foundation

/// Progressive overload: when you've hit every target set and rep at a
/// weight, it's time to add some. Looks at the last session you logged for
/// an exercise and suggests the next step, one exercise at a time, so the
/// lifts that are moving go up and the ones that aren't stay put.
enum Progression {

    /// One logged set, as far as progression cares.
    struct LoggedSet: Equatable {
        let reps: Int
        let weight: Double?
    }

    struct Session: Equatable {
        let date: Date
        let sets: [LoggedSet]
    }

    enum Verdict: Equatable {
        /// Every target set hit: go up.
        case ready
        /// Logged, but short of the targets: hold.
        case notYet(setsHit: Int)
        /// Never logged: nothing to go on.
        case noHistory
    }

    struct Suggestion: Equatable {
        let verdict: Verdict
        let weight: Double?
        let reps: Int
        let note: String
    }

    /// The most recent day this exercise was logged.
    static func lastSession(of name: String, in plan: Plan) -> Session? {
        plan.days
            .sorted { $0.date > $1.date }
            .lazy
            .compactMap { day -> Session? in
                let sets = day.workouts.flatMap(\.sets).filter {
                    $0.exerciseName.caseInsensitiveCompare(name) == .orderedSame
                }
                guard !sets.isEmpty else { return nil }
                return Session(date: day.date,
                               sets: sets.sorted { $0.setIndex < $1.setIndex }
                                   .map { LoggedSet(reps: $0.reps, weight: $0.weightLbs) })
            }
            .first
    }

    /// Bigger jumps for the big lower-body muscles, smaller for everything
    /// else — the usual 10 lb / 5 lb rule.
    static func defaultIncrement(for exercise: Exercise?) -> Double {
        let lower: Set<String> = ["quadriceps", "glutes", "hamstrings", "adductors", "abductors"]
        guard let muscles = exercise?.m, !muscles.isEmpty else { return 5 }
        return muscles.contains(where: lower.contains) ? 10 : 5
    }

    /// What to do next time, given the targets and the last session.
    static func suggest(sets targetSets: Int, reps targetReps: Int, weight targetWeight: Double?,
                        increment: Double, last: Session?) -> Suggestion {
        let weighted = (targetWeight ?? 0) > 0
        guard let last else {
            return Suggestion(verdict: .noHistory, weight: targetWeight, reps: targetReps,
                              note: "Log this exercise once to get a suggestion.")
        }
        let hit = last.sets.filter { set in
            set.reps >= targetReps && (!weighted || (set.weight ?? 0) >= (targetWeight ?? 0))
        }.count

        if hit >= targetSets {
            if weighted, let w = targetWeight {
                let next = w + increment
                return Suggestion(verdict: .ready, weight: next, reps: targetReps,
                                  note: "Hit all \(targetSets)×\(targetReps) at \(w.formatted()) lb — go to \(next.formatted()) lb.")
            }
            return Suggestion(verdict: .ready, weight: targetWeight, reps: targetReps + 1,
                              note: "Hit all \(targetSets)×\(targetReps) — add a rep: \(targetSets)×\(targetReps + 1).")
        }
        let at = weighted ? " at \(targetWeight!.formatted()) lb" : ""
        return Suggestion(verdict: .notYet(setsHit: hit), weight: targetWeight, reps: targetReps,
                          note: "\(hit) of \(targetSets) sets hit \(targetReps) reps\(at) last time — stay here until they all do.")
    }

    static func suggest(for exercise: PresetExercise, in plan: Plan) -> Suggestion {
        let increment = exercise.incrementLbs ?? defaultIncrement(for: plan.exercise(named: exercise.name))
        return suggest(sets: exercise.sets, reps: exercise.reps, weight: exercise.weightLbs,
                       increment: increment, last: lastSession(of: exercise.name, in: plan))
    }
}
