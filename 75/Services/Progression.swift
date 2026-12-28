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
        var type: SetType = .normal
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

    /// The most recent day this exercise was logged — before `before`'s
    /// day when given, so a day being logged never compares with itself.
    static func lastSession(of name: String, in plan: Plan, before: Date? = nil) -> Session? {
        let cutoff = before.map { Calendar.current.startOfDay(for: $0) }
        return plan.days
            .filter { day in cutoff.map { day.date < $0 } ?? true }
            .sorted { $0.date > $1.date }
            .lazy
            .compactMap { day -> Session? in
                let sets = day.workouts.flatMap(\.sets).filter {
                    $0.exerciseName.caseInsensitiveCompare(name) == .orderedSame
                }
                guard !sets.isEmpty else { return nil }
                return Session(date: day.date,
                               sets: sets.sorted { $0.setIndex < $1.setIndex }
                                   .map { LoggedSet(reps: $0.reps, weight: $0.weightLbs,
                                                    type: SetType(stored: $0.setType)) })
            }
            .first
    }

    /// Bigger jumps for the big lower-body muscles, smaller for everything
    /// else — the usual 10 lb / 5 lb rule, or 5 kg / 2.5 kg.
    static func defaultIncrement(for exercise: Exercise?) -> Double {
        let kilos = UnitSettings.shared.weight == .kg
        let small = kilos ? Units.storedWeight(2.5) : 5, large = kilos ? Units.storedWeight(5) : 10
        let lower: Set<String> = ["quadriceps", "glutes", "hamstrings", "adductors", "abductors"]
        guard let muscles = exercise?.m, !muscles.isEmpty else { return small }
        return muscles.contains(where: lower.contains) ? large : small
    }

    /// What to do next time, given the targets and the last session.
    ///
    /// With a rep range (double progression): every set at the target adds
    /// reps, up to the top of the range; every set at the top adds weight —
    /// and, with `dropToBottom`, the reps go back to the bottom of the range
    /// so the new weight is earned the same way. Without a range: hit the
    /// target, add weight (or a rep, bodyweight).
    static func suggest(sets targetSets: Int, reps targetReps: Int, weight targetWeight: Double?,
                        increment: Double, range: ClosedRange<Int>? = nil, dropToBottom: Bool = true,
                        last: Session?) -> Suggestion {
        let weighted = (targetWeight ?? 0) > 0
        // Warm-ups and drop sets don't count either way.
        let last = last.map { Session(date: $0.date, sets: $0.sets.filter(\.type.isWorking)) }
        guard let last, !last.sets.isEmpty else {
            return Suggestion(verdict: .noHistory, weight: targetWeight, reps: targetReps,
                              note: "Log this exercise once to get a suggestion.")
        }
        let atWeight = last.sets.filter { !weighted || ($0.weight ?? 0) >= (targetWeight ?? 0) - 0.02 }
        let hit = atWeight.filter { $0.reps >= targetReps }.count

        if let range, hit >= targetSets {
            // The working sets' worst set is what you can count on.
            let counted = atWeight.map(\.reps).sorted(by: >).prefix(targetSets)
            let achieved = counted.min() ?? targetReps
            if achieved >= range.upperBound {
                guard weighted, let w = targetWeight else {
                    return Suggestion(verdict: .ready, weight: targetWeight, reps: range.upperBound,
                                      note: "Every set at the top of \(range.lowerBound)–\(range.upperBound) — time for a harder variation or some added weight.")
                }
                let next = Units.tidyLift(w + increment)
                let reps = dropToBottom ? range.lowerBound : targetReps
                let tail = dropToBottom ? ", back to \(range.lowerBound) reps" : ""
                return Suggestion(verdict: .ready, weight: next, reps: reps,
                                  note: "Every set hit \(range.upperBound) at \(Units.lift(w)) — go to \(Units.lift(next))\(tail).")
            }
            let nextReps = min(range.upperBound, max(targetReps, achieved) + 1)
            let at = weighted ? " at \(Units.lift(targetWeight!))" : ""
            return Suggestion(verdict: .ready, weight: targetWeight, reps: nextReps,
                              note: "Every set hit \(achieved)\(at) — aim for \(targetSets)×\(nextReps) next, working up to \(range.upperBound).")
        }

        if hit >= targetSets {
            if weighted, let w = targetWeight {
                let next = Units.tidyLift(w + increment)
                return Suggestion(verdict: .ready, weight: next, reps: targetReps,
                                  note: "Hit all \(targetSets)×\(targetReps) at \(Units.lift(w)) — go to \(Units.lift(next)).")
            }
            return Suggestion(verdict: .ready, weight: targetWeight, reps: targetReps + 1,
                              note: "Hit all \(targetSets)×\(targetReps) — add a rep: \(targetSets)×\(targetReps + 1).")
        }
        let at = weighted ? " at \(Units.lift(targetWeight!))" : ""
        return Suggestion(verdict: .notYet(setsHit: hit), weight: targetWeight, reps: targetReps,
                          note: "\(hit) of \(targetSets) sets hit \(targetReps) reps\(at) last time — stay here until they all do.")
    }

    static func suggest(for exercise: PresetExercise, in plan: Plan, before: Date? = nil) -> Suggestion {
        let increment = exercise.incrementLbs ?? defaultIncrement(for: plan.exercise(named: exercise.name))
        return suggest(sets: exercise.sets, reps: exercise.reps, weight: exercise.weightLbs,
                       increment: increment, range: exercise.repRange,
                       dropToBottom: exercise.dropToBottomOnIncrease,
                       last: lastSession(of: exercise.name, in: plan, before: before))
    }
}
