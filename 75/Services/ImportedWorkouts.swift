import Foundation

/// Turns imported sessions into workouts in the library, so logging one is
/// the same "pick it, adjust, done" as logging a workout you built yourself.
extension Plan {

    /// The library workout with this name.
    func preset(named name: String) -> WorkoutPreset? {
        let key = Self.workoutKey(name)
        guard !key.isEmpty else { return nil }
        return presets.first { !$0.isRestDay && Self.workoutKey($0.name) == key }
    }

    /// The library workout for a session, building it if there isn't one.
    /// Nil only for something already done that was never a workout here.
    func presetToOpen(for session: TrainingSession) -> WorkoutPreset? {
        if let existing = preset(named: session.name) { return existing }
        guard session.origin != .logged else { return nil }
        let built = WorkoutPreset(name: session.name)
        presets.append(built)
        built.fill(from: session)
        return built
    }

    /// Keep the library in step with the imported plan: every upcoming
    /// session has a workout (sessions sharing a name share one), coach edits
    /// carry over, and workouts whose sessions are gone go too. A workout
    /// you've edited, or built yourself, is never changed or removed.
    func buildImportedWorkouts(now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let upcoming = plannedWorkouts
            .filter { $0.isImported && !$0.isRest && $0.date >= today }
            .sorted { $0.date < $1.date }

        // Soonest first, so when sessions share a name the workout describes
        // the next one you'll do.
        var seen = Set<String>()
        for planned in upcoming {
            let first = seen.insert(Self.workoutKey(planned.name)).inserted
            if let existing = preset(named: planned.name) {
                if first, existing.isUneditedImport { existing.fill(from: TrainingSession(planned)) }
            } else if !planned.workoutBuilt {
                let built = WorkoutPreset(name: planned.name)
                presets.append(built)
                built.fill(from: TrainingSession(planned))
            }
            planned.workoutBuilt = true
        }

        // A week's grace, so yesterday's session can still be logged late.
        let cutoff = cal.date(byAdding: .day, value: -7, to: today) ?? today
        let wanted = Set(plannedWorkouts.filter { $0.date >= cutoff }.map { Self.workoutKey($0.name) }
                         + schedule.map { Self.workoutKey($0.name) })
        for preset in presets where preset.isUneditedImport && !wanted.contains(Self.workoutKey(preset.name)) {
            presets.removeAll { $0 === preset }
            preset.modelContext?.delete(preset)
        }
    }

    /// The exercises a coach sent with a session, as a workout to open and
    /// log. The coach's changes carry over until you've edited it yourself,
    /// and a workout of your own with that name is left alone.
    func takeCoachWorkout(_ workout: SharedWorkout) {
        let existing = preset(named: workout.name)
        guard existing?.isUneditedImport ?? true else { return }
        let target = existing ?? WorkoutPreset(name: workout.name)
        if existing == nil { presets.append(target) }
        target.fill(from: workout)
    }

    private static func workoutKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

extension WorkoutPreset {
    var isImported: Bool { importFingerprint != nil }
    var isUneditedImport: Bool { importFingerprint == fingerprint || importFingerprint == oldFingerprint }

    /// How 2.0 and before wrote it, which workouts imported then still carry.
    private var oldFingerprint: String? {
        let ordered = orderedExercises
        guard ordered.allSatisfy({ $0.superset == nil && $0.restSeconds == nil }) else { return nil }
        let lines = ordered.map { e -> String in
            var text = "\(e.sets)×\(e.reps)"
            if let range = e.repRange { text += " (\(range.lowerBound)–\(range.upperBound))" }
            if let w = e.weightLbs, w > 0 { text += " @ \(w.formatted()) lb" }
            return "\(e.name)|\(text)|\(e.incrementLbs ?? 0)|\(e.dropToBottomOnIncrease)"
        }
        return ([name, "\(defaultMinutes)", "\(outdoor)", categoryRaw, notes ?? ""] + lines).joined(separator: "\n")
    }

    private var fingerprint: String {
        let lines = orderedExercises.map {
            "\($0.name)|\($0.sets)|\($0.reps)|\($0.repRangeLow ?? 0)|\($0.repRangeHigh ?? 0)|\($0.weightLbs ?? 0)|\($0.incrementLbs ?? 0)|\($0.dropToBottomOnIncrease)|\($0.superset ?? "")|\($0.restSeconds ?? 0)"
        }
        return ([name, "\(defaultMinutes)", "\(outdoor)", categoryRaw, notes ?? ""] + lines)
            .joined(separator: "\n")
    }

    fileprivate func fill(from workout: SharedWorkout) {
        let made = workout.makePreset()
        let new = made.exercises, old = exercises
        defaultMinutes = made.defaultMinutes
        outdoor = made.outdoor
        category = made.category
        notes = made.notes
        made.exercises = []
        exercises = new
        old.forEach { $0.modelContext?.delete($0) }
        importFingerprint = fingerprint
    }

    fileprivate func fill(from session: TrainingSession) {
        name = session.name
        defaultMinutes = session.minutes
        category = session.category
        notes = session.details

        let old = exercises
        exercises = session.category == .strength
            ? CoachNotes.exercises(in: session.details ?? "").enumerated().map { index, found in
                PresetExercise(name: found.name, orderIndex: index, sets: found.sets,
                               reps: found.reps, weightLbs: found.weightLbs)
            }
            : []
        old.forEach { $0.modelContext?.delete($0) }
        importFingerprint = fingerprint
    }
}

/// Reads the exercises out of a strength session's description.
enum CoachNotes {
    struct Found: Equatable {
        let name: String
        let sets: Int
        let reps: Int
        let weightLbs: Double?
    }

    /// Lines that plainly state sets and reps: "Back Squat 3x8 @ 185 lb",
    /// "3 sets of 10 lunges". Anything less clear is left to the notes, which
    /// are kept verbatim; a wrong exercise is worse than a missing one.
    static func exercises(in text: String) -> [Found] {
        text.components(separatedBy: .newlines).compactMap(exercise(in:))
    }

    private static func exercise(in line: String) -> Found? {
        // The trailing lookahead turns away timed and measured sets
        // ("3x30 sec", "4x400m").
        let pattern = /(?i)\b(\d{1,2})\s*(?:x|×|sets?\s*(?:of|x|×))\s*(\d{1,2})(?!\d)(?:\s*[-–]\s*\d{1,2})?(?!\s*(?:s|secs?|seconds?|m|mins?|minutes?|meters?|km|mi|miles?|yd|yards?)\b|\s*['":])(?:\s*reps?\b)?/
        guard let match = line.firstMatch(of: pattern),
              let sets = Int(match.1), (1...12).contains(sets),
              let reps = Int(match.2), (1...50).contains(reps) else { return nil }

        let before = line[..<match.range.lowerBound]
        var after = String(line[match.range.upperBound...])
        var weight: Double?
        if let load = after.firstMatch(of: /(?i)(?:@|\bat\b)?\s*(\d+(?:\.\d+)?)\s*(lbs?|kg)\b/),
           let value = Double(load.1) {
            weight = load.2.lowercased() == "kg" ? (value * 2.20462).rounded() : value
            after.removeSubrange(load.range)
        }

        var name = tidy(String(before))
        if name.isEmpty {
            // "3x10 Lunges @ RPE 7": the name is what comes before the detail.
            name = tidy(String(after.prefix { !"@,;(".contains($0) }))
            if name.lowercased().hasPrefix("of ") { name = tidy(String(name.dropFirst(3))) }
        }
        guard name.count >= 3, name.count <= 60, name.contains(where: \.isLetter) else { return nil }
        // The database's spelling, so history and instructions link up.
        let known = ExerciseDatabase.shared.exercises.first {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
        return Found(name: known?.name ?? name, sets: sets, reps: reps, weightLbs: weight)
    }

    private static func tidy(_ text: String) -> String {
        // List markers ("1.", "A1)", "•") ahead of the name, then loose ends.
        text.replacing(/^\s*(?:[A-Za-z]?\d{1,2}\s*[.):]|[-•*])\s*/, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t:-–—•*,;@"))
    }
}
