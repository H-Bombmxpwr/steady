import Foundation

/// A workout another app or device recorded, as read from Health.
struct RecordedWorkout {
    let id: String
    let name: String
    let start: Date
    let minutes: Int
    var outdoor = false
    let category: WorkoutCategory
    var stats = RecordedStats()

    /// Minutes into its day.
    var startMinutes: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: start)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// More than half of the shorter of the two happened during the other.
    func overlaps(_ log: WorkoutLog) -> Bool {
        let shared = min(startMinutes + minutes, log.minutesOfDay + log.minutes)
            - max(startMinutes, log.minutesOfDay)
        return shared * 2 > min(minutes, log.minutes)
    }

    /// The same workout, by when it happened. Apps don't agree on types
    /// ("Strength" in one, "Workout" in the other), so near-identical times
    /// are enough without one.
    func isSame(as log: WorkoutLog) -> Bool {
        guard overlaps(log) else { return false }
        return log.category == category
            || (abs(log.minutesOfDay - startMinutes) <= 10 && abs(log.minutes - minutes) * 4 <= max(log.minutes, minutes))
    }
}

extension Plan {
    /// Put a recorded workout on its day, once. Returns whether anything
    /// changed.
    ///
    /// The same ride can reach Health twice (Garmin Connect and Strava both
    /// write it), and you may have checked the session off before the watch
    /// synced. Either way it's one workout, and counting it twice would add
    /// its calories to the day twice.
    func record(_ w: RecordedWorkout) -> Bool {
        let day = ensureDay(plan: self, date: w.start)

        if let twin = day.workouts.first(where: {
            $0.healthKitID != nil && w.isSame(as: $0)
        }) {
            if twin.category == .other { twin.category = w.category }
            // Whichever copy arrived second may know what the first didn't.
            twin.fill(from: w.stats)
            // Settled for good, or deleting the one that counted would bring
            // this copy in on the next sync.
            if twin.healthKitID != w.id, !ignoredHealthIDs.contains(w.id) { ignoredHealthIDs.append(w.id) }
            return false
        }

        let booked = bookedSessions(on: w.start)
        func nearest(_ logs: [WorkoutLog]) -> WorkoutLog? {
            logs.min { abs($0.minutesOfDay - w.startMinutes) < abs($1.minutesOfDay - w.startMinutes) }
        }

        // Already logged here: the recording is the same workout with better
        // times, so it fills that log in rather than adding another.
        let mine = nearest(day.workouts.filter { log in
            guard log.healthKitID == nil else { return false }
            if log.scheduledKey == nil, w.isSame(as: log) { return true }
            return booked.contains {
                ($0.skipKey == log.scheduledKey
                    || $0.name.caseInsensitiveCompare(log.name) == .orderedSame)
                    && $0.isAnswered(by: w.name, category: w.category, minutes: w.minutes)
            }
        })
        if let mine {
            mine.healthKitID = w.id
            mine.minutes = w.minutes
            mine.startHour = w.startMinutes / 60
            mine.startMinute = w.startMinutes % 60
            mine.outdoor = mine.outdoor || w.outdoor
            // No longer just a check-off: un-checking would delete a workout
            // the watch would only bring back. It pairs by name from here.
            mine.scheduledKey = nil
            mine.fill(from: w.stats)
            return true
        }

        let log = WorkoutLog(name: w.name, minutes: w.minutes, outdoor: w.outdoor, category: w.category)
        log.healthKitID = w.id
        log.createdAt = w.start
        log.fill(from: w.stats)
        // The planned session it answers, if there is one: this is that
        // session, done. Health doesn't say how hard it was, so the plan's
        // word on effort stands.
        let answered = allSessions(on: w.start)
            .filter { !$0.completed && $0.isAnswered(by: w.name, category: w.category, minutes: w.minutes) }
            .min { abs($0.hour * 60 + $0.minute - w.startMinutes) < abs($1.hour * 60 + $1.minute - w.startMinutes) }
        if let answered {
            log.name = answered.name
            log.intensity = answered.intensity
        }
        day.workouts.append(log)
        return true
    }

    /// Merges copies of one workout that are already stored, and returns how
    /// many went.
    ///
    /// Builds before December 10, 2026 added every copy Health held as its own
    /// workout, and nothing looked at those again. The longest copy stays and
    /// takes on whatever the others knew. Two that both have sets, or that
    /// were both logged by hand, are left for the person to sort out.
    @discardableResult
    func mergeDuplicateWorkouts() -> Int {
        var merged = 0
        for day in days where day.workouts.count > 1 {
            var kept: [WorkoutLog] = []
            for log in day.workouts.sorted(by: { ($0.minutes, $1.createdAt) > ($1.minutes, $0.createdAt) }) {
                let start = Calendar.current.startOfDay(for: day.date).addingTimeInterval(TimeInterval(log.minutesOfDay * 60))
                let asRecorded = RecordedWorkout(id: log.healthKitID ?? "", name: log.name, start: start, minutes: log.minutes, category: log.category)
                guard let twin = kept.first(where: { other in
                    // One logged by hand counts only when its time was entered
                    // and it isn't tied to the plan.
                    let known = [log, other].allSatisfy { $0.healthKitID != nil || ($0.startHour != nil && $0.scheduledKey == nil) }
                    return known && (log.healthKitID != nil || other.healthKitID != nil)
                        && (log.sets.isEmpty || other.sets.isEmpty) && asRecorded.isSame(as: other)
                }) else { kept.append(log); continue }
                twin.absorb(log)
                deleteWorkout(log, from: day)
                merged += 1
            }
        }
        if merged > 0 { try? modelContext?.save() }
        return merged
    }
}

private extension WorkoutLog {
    /// Take on what another copy of this workout knew.
    func absorb(_ copy: WorkoutLog) {
        // The person's or the plan's name beats "Cycling · Garmin Connect".
        if name.contains(" · "), !copy.name.contains(" · ") { name = copy.name; intensity = copy.intensity; category = copy.category }
        if category == .other { category = copy.category }
        healthKitID = healthKitID ?? copy.healthKitID
        outdoor = outdoor || copy.outdoor
        effort = effort ?? copy.effort
        effortNote = effortNote ?? copy.effortNote
        fill(from: RecordedStats(calories: copy.recordedCalories, miles: copy.recordedMiles, heartRate: copy.recordedHeartRate))
        if sets.isEmpty, !copy.sets.isEmpty {
            let moving = copy.sets
            copy.sets = []
            sets = moving
        }
    }
}

extension Plan {
    /// Delete a logged workout here, and Steady's own copy of it in Health.
    @MainActor
    func removeWorkout(_ log: WorkoutLog, from day: DayLog) {
        let start = Calendar.current.startOfDay(for: day.date).addingTimeInterval(TimeInterval(log.minutesOfDay * 60))
        let minutes = log.minutes, isMine = log.healthKitID == nil
        deleteWorkout(log, from: day)
        if isMine { Task { await HealthKitService.shared.removeOwnWorkouts(from: start, minutes: minutes) } }
    }
}
