import Foundation

// MARK: - Rest Day

extension WorkoutPreset {
    /// The built-in "Rest Day" — always in the workouts list, schedulable like
    /// any other workout, but it means "no training": it never counts as a
    /// scheduled workout, burns nothing, and makes a day an explicit rest day.
    static let restDayName = "Rest Day"

    var isRestDay: Bool { name == Self.restDayName }
}

extension WorkoutScheduleEntry {
    var isRest: Bool { name == WorkoutPreset.restDayName }
}

extension PlannedWorkout {
    var isRest: Bool { name == WorkoutPreset.restDayName }
}

extension Plan {
    /// Make sure the Rest Day workout exists. Cheap; call on launch and when
    /// the Workouts tab opens.
    @discardableResult
    func ensureRestDayPreset() -> WorkoutPreset {
        if let existing = presets.first(where: \.isRestDay) { return existing }
        let rest = WorkoutPreset(name: WorkoutPreset.restDayName, defaultMinutes: 0, category: .mobility,
                                 notes: "A planned day off. Schedule it to mark a day as rest.")
        presets.append(rest)
        return rest
    }

    /// A day the plan explicitly leaves free: a Rest Day is on it and no
    /// training is.
    func isRestDay(on date: Date) -> Bool {
        guard sessions(on: date).isEmpty else { return false }
        let dated = plannedWorkouts(on: date)
        if !dated.isEmpty { return dated.contains(where: \.isRest) }
        return scheduledWorkouts(on: date).contains(where: \.isRest)
    }
}

// MARK: - Pushing the schedule back

/// How far a "push everything back a day" reaches. Always a one-day offset.
enum ScheduleShift: String, CaseIterable, Identifiable {
    /// Today's training moves to tomorrow; nothing else changes.
    case day
    /// Every day from today through the end of the week moves one day later.
    case week
    /// The whole schedule moves one day later, every week from now on.
    case forever

    var id: String { rawValue }

    var label: String {
        switch self {
        case .day: "Just today"
        case .week: "The rest of this week"
        case .forever: "From now on, every week"
        }
    }
}

extension Plan {
    /// One planned session, as a value — captured before anything moves.
    private struct Moving {
        let name: String, minutes: Int, hour: Int, minute: Int
        let category: WorkoutCategory, intensity: WorkoutIntensity
        let details: String?, tss: Double?, distanceMiles: Double?
    }

    /// Push the plan back one day starting at `date`. Today becomes a rest
    /// day and what was on it happens tomorrow; how far the knock-on goes
    /// depends on `scope`.
    ///
    /// For a day or a week, the affected dates are written out as dated
    /// sessions (which override the weekly schedule for those dates only), so
    /// next week is untouched. "From now on" moves every weekly slot one
    /// weekday later and every dated session from today on one date later.
    func pushBack(from date: Date, scope: ScheduleShift) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)

        if scope == .forever {
            for entry in schedule { entry.weekday = entry.weekday % 7 + 1 }
            var race = raceGoal
            if let day = race?.longRunDay { race?.longRunDay = day % 7 + 1 }
            for planned in plannedWorkouts where planned.date >= start && !planned.isFromFriend && !isTheRace(planned) {
                let untouched = isUntouched(planned, today: start), before = planned.fingerprint
                var new = planned.facts
                new.date = cal.date(byAdding: .day, value: 1, to: planned.date) ?? planned.date
                planned.change(to: new)
                // The race's plan moves with it, so a rebuild can still change these.
                if untouched { planned.externalID = planned.fingerprint }
                if let i = race?.broughtAlong.firstIndex(of: before) {
                    let after = planned.fingerprint
                    race?.broughtAlong[i] = after
                }
            }
            if race != nil { raceGoal = race }
            if plannedWorkouts(on: start).allSatisfy(\.joinsDay) { addRest(on: start) }
            return
        }

        let end: Date
        if scope == .day {
            end = start
        } else {
            let weekEnd = cal.dateInterval(of: .weekOfYear, for: start)?.end ?? start
            end = max(start, cal.date(byAdding: .day, value: -1, to: weekEnd) ?? start)
        }
        let afterEnd = cal.date(byAdding: .day, value: 1, to: end)!

        // Snapshot everything before changing anything.
        var dates: [Date] = []
        var d = start
        while d <= afterEnd {
            dates.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        let raceKeys = Set(plannedWorkouts.filter(\.isFromRace).compactMap(\.externalID))
        var original: [Date: [Moving]] = [:]
        for day in dates {
            original[day] = sessions(on: day).filter { !$0.withFriend && !$0.fromCoach && $0.origin != .trainingPeaks && !raceKeys.contains($0.skipKey) }.map {
                Moving(name: $0.name, minutes: $0.minutes, hour: $0.hour, minute: $0.minute,
                       category: $0.category, intensity: $0.intensity, details: $0.details,
                       tss: $0.tss, distanceMiles: $0.distanceMiles)
            }
        }

        let inWindow = { (day: Date) in day >= start && day <= end }
        // A calendar's sessions move themselves too, or the next sync would
        // bring the originals back beside the copies. So do a race's runs, which
        // a rebuild has to know as its own.
        let shifted = plannedWorkouts.filter { p in
            p.shiftsInPlace && !isTheRace(p) && inWindow(p.date) && allSessions(on: p.date).contains { $0.skipKey == p.externalID && !$0.completed }
                && !(dayLog(on: p.date)?.isWorkoutSkipped(p.externalID ?? "") ?? false)
        }
        for planned in shifted {
            var new = planned.facts
            new.date = cal.date(byAdding: .day, value: 1, to: planned.date) ?? planned.date
            planned.change(to: new)
        }
        // A coach's sessions move themselves, so the coach still knows them.
        for planned in plannedWorkouts where planned.isFromCoach && inWindow(planned.date) {
            planned.date = cal.date(byAdding: .day, value: 1, to: planned.date) ?? planned.date
        }
        for day in dates {
            let previous = cal.date(byAdding: .day, value: -1, to: day)!
            let arriving = inWindow(previous) ? (original[previous] ?? []) : []
            let staying = inWindow(day) ? [] : (original[day] ?? [])
            let next = arriving + staying

            for old in plannedWorkouts(on: day) where !old.joinsDay && !old.shiftsInPlace {
                plannedWorkouts.removeAll { $0.persistentModelID == old.persistentModelID }
                modelContext?.delete(old)
            }
            if next.isEmpty {
                if !plannedWorkouts(on: day).contains(where: \.shiftsInPlace) { addRest(on: day) }
            } else {
                for m in next {
                    plannedWorkouts.append(PlannedWorkout(
                        date: day, name: m.name, minutes: m.minutes, hour: m.hour, minute: m.minute,
                        category: m.category, intensity: m.intensity, details: m.details,
                        tss: m.tss, distanceMiles: m.distanceMiles))
                }
            }
        }
    }

    /// The race is on its day, whatever happens to the runs before it.
    private func isTheRace(_ planned: PlannedWorkout) -> Bool { planned.isFromRace && planned.date == raceGoal?.day }

    func addRest(on day: Date) {
        plannedWorkouts.append(PlannedWorkout(date: day, name: WorkoutPreset.restDayName,
                                              minutes: 0, category: .mobility))
    }

    // MARK: Skipping a day

    /// Every session on the books for the date has been called off.
    func isSkippingDay(_ date: Date) -> Bool {
        guard let day = dayLog(on: date) else { return false }
        let all = allSessions(on: date)
        return !all.isEmpty && all.allSatisfy { day.isWorkoutSkipped($0.skipKey) }
    }

    /// "I'm skipping this day": call off (or restore) all of its training.
    /// Called-off sessions don't count against the workout goal.
    func setSkippingDay(_ date: Date, _ skipping: Bool, day: DayLog) {
        for session in allSessions(on: date) {
            day.setWorkoutSkipped(session.skipKey, skipping)
        }
    }
}
