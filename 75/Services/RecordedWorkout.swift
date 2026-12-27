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
            guard $0.healthKitID != nil, w.overlaps($0) else { return false }
            // Apps don't agree on types ("Strength" in one, "Workout" in the
            // other), so near-identical times are the same workout anyway.
            return $0.category == w.category
                || (abs($0.minutesOfDay - w.startMinutes) <= 10 && abs($0.minutes - w.minutes) * 4 <= max($0.minutes, w.minutes))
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
            if log.scheduledKey == nil, log.category == w.category, w.overlaps(log) { return true }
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
