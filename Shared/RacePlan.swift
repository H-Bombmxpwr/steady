import Foundation

// The race on a person's plan: what they've been running, writing the runs,
// taking them back, and keeping count.

extension PlannedWorkout {
    static let raceSource = "race"
    /// Written by Steady for a race. It isn't from a calendar.
    var isFromRace: Bool { source == Self.raceSource }
    /// Pushed back as itself, not as a copy.
    var shiftsInPlace: Bool { (isImported || isFromRace) && !isRest }

    var fingerprint: String {
        RaceEngine.fingerprint(date: date, name: name, minutes: minutes, hour: hour, minute: minute, category: category,
                               intensity: intensity, details: details, miles: distanceMiles)
    }
}

/// What someone runs now, from the workouts in their log.
struct RunningNow: Equatable {
    var weeklyMiles = 0.0
    var longestMiles = 0.0
    var pace: Double?
    /// The usual start, in minutes of the day.
    var startMinutes: Int?
    var runs = 0
}

extension WorkoutLog {
    var isRun: Bool { category != .strength && Sport.named(in: name).contains(.run) }
}

extension Plan {
    var raceGoal: RaceGoal? {
        get { raceGoalData.flatMap { try? JSONDecoder().decode(RaceGoal.self, from: $0) } }
        set { raceGoalData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// The goal, while it counts: it waits outside athlete mode.
    func activeRace(_ profile: UserProfile) -> RaceGoal? { profile.mode == .athlete ? raceGoal : nil }

    /// Miles in one logged run: recorded, or its length at an easy pace.
    private func miles(_ log: WorkoutLog, pace: Double) -> Double {
        if let miles = log.recordedMiles, miles > 0 { return miles }
        return Double(log.minutes) / pace
    }

    func runningNow(now: Date = Date()) -> RunningNow {
        let today = Calendar.current.startOfDay(for: now)
        let recent = days.filter { (0..<30).contains($0.date.days(to: today)) }
        let runs = recent.flatMap { day in day.workouts.filter { $0.isRun && $0.minutes > 0 }.map { (date: day.date, log: $0) } }
        guard !runs.isEmpty else { return RunningNow() }
        let paces = runs.compactMap { run in run.log.recordedMiles.flatMap { $0 > 0.5 ? Double(run.log.minutes) / $0 : nil } }.sorted()
        let pace = paces.isEmpty ? nil : paces[paces.count / 2]
        let usual = raceGoal.map(RaceEngine.easyPace) ?? 11
        let each = runs.map { (ago: $0.date.days(to: today), miles: miles($0.log, pace: pace ?? usual)) }
        let starts = runs.map(\.log.minutesOfDay).sorted()
        return RunningNow(weeklyMiles: each.filter { $0.ago < 28 }.reduce(0) { $0 + $1.miles } / 4,
                          longestMiles: each.map(\.miles).max() ?? 0, pace: pace,
                          startMinutes: starts[starts.count / 2] / 15 * 15, runs: runs.count)
    }

    func milesRun(from start: Date, through end: Date, pace: Double) -> Double {
        days.filter { start.days(to: $0.date) >= 0 && $0.date.days(to: end) >= 0 }.flatMap(\.workouts).filter(\.isRun).reduce(0) { $0 + miles($1, pace: pace) }
    }

    /// Runs ahead that a calendar or a coach put there.
    func runsFromOthers(now: Date = Date(), until end: Date? = nil) -> [PlannedWorkout] {
        let today = Calendar.current.startOfDay(for: now)
        let last = end ?? .distantFuture
        return plannedWorkouts.filter {
            ($0.isImported || $0.isFromCoach) && $0.date >= today && $0.date <= last && Sport.named(in: $0.name).contains(.run)
        }.sorted { $0.date < $1.date }
    }

    // MARK: Setting it

    /// Set the goal, or change it, and put its runs on the plan.
    @discardableResult
    func setRace(_ goal: RaceGoal, now: Date = Date(), stepBack: Int = 0) -> Int {
        clearRaceRuns(now: now)
        var goal = goal
        let today = Calendar.current.startOfDay(for: now)
        goal.start = today
        goal.past = []
        goal.runWalkStep = nil
        // Changed partway: what's behind stays on the timeline.
        if let old = raceGoal, old.day >= today {
            let weeks = RaceEngine.weeks(old)
            goal.past = old.past + weeks.filter { $0.end < today }.map { RacePastWeek(start: $0.start, phase: $0.phase, miles: $0.miles) }
            let begun = weeks.filter { $0.end < today }.count
            if old.isNewRunner, begun > 0 { goal.runWalkStep = max(0, RaceEngine.runWalkStep(old, index: begun) - stepBack) }
        }
        goal.broughtAlong = raceGoal?.broughtAlong ?? []
        raceGoal = goal
        return goal.writesRuns ? writeRaceRuns(now: now) : 0
    }

    /// Work the rest out again from what's being run now. Missed miles are
    /// gone, not owed.
    @discardableResult
    func rebuildRace(now: Date = Date()) -> Int {
        guard var goal = raceGoal else { return 0 }
        let running = runningNow(now: now)
        goal.weeklyMiles = running.weeklyMiles
        goal.longestMiles = running.longestMiles
        goal.easyPace = running.pace ?? goal.easyPace
        // More walking for a while, after time off.
        return setRace(goal, now: now, stepBack: running.weeklyMiles > 0 && !shouldRebuildRace(goal, now: now) ? 0 : 1)
    }

    func endRace(keepingRuns: Bool, now: Date = Date()) {
        if !keepingRuns { clearRaceRuns(now: now) }
        raceGoal = nil
    }

    // MARK: Runs

    /// Written by Steady, still ahead, and just as it was left.
    func isUntouched(_ planned: PlannedWorkout, today: Date) -> Bool {
        guard planned.isFromRace, planned.date >= today, planned.completedAt == nil, planned.externalID == planned.fingerprint else { return false }
        guard let log = dayLog(on: planned.date) else { return true }
        let session = TrainingSession(planned)
        if log.isWorkoutSkipped(session.skipKey) || log.movedTime(DayLog.moveKey(session: session.skipKey)) != nil { return false }
        return !allSessions(on: planned.date, log: log).contains { $0.id == session.id && $0.completed }
    }

    /// Take back what Steady wrote, and nothing else.
    @discardableResult
    func clearRaceRuns(now: Date = Date()) -> Int {
        let today = Calendar.current.startOfDay(for: now)
        let runs = plannedWorkouts.filter { isUntouched($0, today: today) }
        remove(runs)
        guard var goal = raceGoal, !goal.broughtAlong.isEmpty else { return runs.count }
        // The weekly sessions written out beside them go back to being
        // weekly, on days where that's all there is.
        let mine = Set(goal.broughtAlong)
        let ahead = Dictionary(grouping: plannedWorkouts.filter { $0.date >= today && !$0.joinsDay }, by: \.date)
        let free = ahead.values.filter { day in
            day.allSatisfy { $0.source == "manual" && $0.completedAt == nil && mine.contains($0.fingerprint) } && dayLog(on: day[0].date)?.workouts.isEmpty != false
        }
        // A lift that moved and is staying where it went keeps its old day
        // clear, or it would be on both.
        let going = Set(free.flatMap { $0 }.map(ObjectIdentifier.init))
        let staying = plannedWorkouts.filter { p in
            p.category == .strength && mine.contains(p.fingerprint) && !going.contains(ObjectIdentifier(p))
                && !scheduledWorkouts(on: p.date).contains { $0.name == p.name }
        }
        let spare = free.filter { day in
            let gone = scheduledWorkouts(on: day[0].date).filter { entry in !day.contains { $0.name == entry.name } }.map(\.name)
            return !staying.contains { gone.contains($0.name) && (1...3).contains($0.date.days(to: day[0].date)) }
        }.flatMap { $0 }
        let gone = Set(spare.map(\.fingerprint))
        remove(spare)
        goal.broughtAlong.removeAll(where: gone.contains)
        raceGoal = goal
        return runs.count
    }

    private func remove(_ doomed: [PlannedWorkout]) {
        guard !doomed.isEmpty else { return }
        let ids = Set(doomed.map(ObjectIdentifier.init))
        plannedWorkouts.removeAll { ids.contains(ObjectIdentifier($0)) }
        doomed.forEach { modelContext?.delete($0) }
    }

    @discardableResult
    private func writeRaceRuns(now: Date) -> Int {
        guard var goal = raceGoal else { return 0 }
        let today = Calendar.current.startOfDay(for: now)
        let runs = RaceEngine.weeks(goal).flatMap(\.runs).filter { $0.date >= today }
        var brought: [PlannedWorkout] = []
        let runDays = Set(runs.map(\.date))
        for run in runs where run.kind == .long || run.kind == .race { brought += keepLiftingOff(theDayBefore: run.date, runDays: runDays, today: today) }
        var written = 0
        // Days whose run the person has moved elsewhere already have one.
        let movedOff = plannedWorkouts.filter { $0.isFromRace && $0.externalID?.hasPrefix(RaceEngine.mark($0.date)) == false }.compactMap(\.externalID)
        for run in runs {
            if run.kind != .race, movedOff.contains(where: { $0.hasPrefix(RaceEngine.mark(run.date)) }) { continue }
            let dated = plannedWorkouts(on: run.date)
            // A run that's there already, or a rest day the person marked.
            let taken = dated.contains { p in
                p.isRest || Sport.named(in: p.name).contains(.run)
            } || dayLog(on: run.date)?.workouts.contains(where: \.isRun) == true
            if taken { continue }
            brought += writeOut(run.date) { !Self.isRun($0) }
            let start = run.kind == .race ? minutesOfDay(goal.date) : freeStart(goal.runMinutes, minutes: run.minutes, on: run.date)
            let planned = PlannedWorkout(date: run.date, name: run.name, minutes: run.minutes, hour: start / 60, minute: start % 60,
                                         category: .cardio, intensity: run.intensity, details: run.details,
                                         source: PlannedWorkout.raceSource, distanceMiles: run.miles)
            planned.externalID = planned.fingerprint
            plannedWorkouts.append(planned)
            written += 1
        }
        goal.broughtAlong += brought.map(\.fingerprint)
        raceGoal = goal
        return written
    }

    /// A dated session replaces the weekly schedule on its date, so the
    /// weekly ones are written out beside it.
    private func writeOut(_ date: Date, keep: (WorkoutScheduleEntry) -> Bool) -> [PlannedWorkout] {
        guard plannedWorkouts(on: date).allSatisfy(\.joinsDay) else { return [] }
        let copies = scheduledWorkouts(on: date).filter { !$0.isRest && keep($0) }.map { Self.copy($0, on: date) }
        plannedWorkouts.append(contentsOf: copies)
        return copies
    }

    private static func isRun(_ entry: WorkoutScheduleEntry) -> Bool { Sport.named(in: entry.name) == [.run] }

    private static func copy(_ entry: WorkoutScheduleEntry, on date: Date) -> PlannedWorkout {
        PlannedWorkout(date: date, name: entry.name, minutes: entry.minutes, hour: entry.hour, minute: entry.minute,
                       category: entry.category, intensity: entry.intensity)
    }

    /// Weekly lifting on the day before a long run goes to the nearest day
    /// earlier that week without any. With none free it stays.
    private func keepLiftingOff(theDayBefore date: Date, runDays: Set<Date>, today: Date) -> [PlannedWorkout] {
        let cal = Calendar.current
        guard let eve = cal.date(byAdding: .day, value: -1, to: date), eve >= today, plannedWorkouts(on: eve).allSatisfy(\.joinsDay) else { return [] }
        let lifts = scheduledWorkouts(on: eve).filter { $0.category == .strength && !$0.isRest }
        guard !lifts.isEmpty else { return [] }
        let free = (1...3).compactMap { cal.date(byAdding: .day, value: -$0, to: eve) }.first { day in
            day >= today && !sessions(on: day).contains { $0.category == .strength } && !plannedWorkouts(on: day).contains(where: \.isRest)
                && dayLog(on: day)?.workouts.isEmpty != false
        }
        guard let free else { return [] }
        var out = writeOut(eve) { $0.category != .strength }
        if out.isEmpty {
            addRest(on: eve)
            out += plannedWorkouts(on: eve).filter(\.isRest)
        }
        // On a run day, the race's run takes the place of the weekly one.
        out += writeOut(free) { !runDays.contains(free) || !Self.isRun($0) }
        let moved = lifts.map { Self.copy($0, on: free) }
        plannedWorkouts.append(contentsOf: moved)
        return out + moved
    }

    private func minutesOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 8) * 60 + (c.minute ?? 0)
    }

    /// The usual time, or the first that doesn't sit on another session.
    private func freeStart(_ usual: Int, minutes: Int, on date: Date) -> Int {
        let busy = sessions(on: date).map { ($0.hour * 60 + $0.minute)..<($0.hour * 60 + $0.minute + max(1, $0.minutes)) }
        return [usual, 17 * 60 + 30, 7 * 60, 12 * 60, 6 * 60].first { start in
            !busy.contains { $0.overlaps(start..<start + minutes) }
        } ?? usual
    }

    // MARK: How it's going

    struct RaceStatus {
        var goal: RaceGoal
        var weeks: [RaceWeek]
        var daysLeft: Int
        var week: RaceWeek?
        var phase: RacePhase? { week?.phase }
        /// "Week 3 of 12", counting ones from before a rebuild.
        var number: (now: Int, of: Int)? {
            guard let week, let i = weeks.firstIndex(of: week) else { return nil }
            return (goal.past.count + i + 1, goal.past.count + weeks.count)
        }
    }

    func raceStatus(_ goal: RaceGoal, now: Date = Date()) -> RaceStatus {
        let today = Calendar.current.startOfDay(for: now)
        let weeks = RaceEngine.weeks(goal)
        return RaceStatus(goal: goal, weeks: weeks, daysLeft: today.days(to: goal.day), week: weeks.first { $0.contains(today) })
    }

    /// A week with runs on it and none done. Picking the plan back up where
    /// it was would mean a jump, so it's time to work it out again.
    func shouldRebuildRace(_ goal: RaceGoal, now: Date = Date()) -> Bool {
        let today = Calendar.current.startOfDay(for: now)
        guard goal.writesRuns, goal.day > today, let from = Calendar.current.date(byAdding: .day, value: -7, to: today),
              goal.start <= from, let last = Calendar.current.date(byAdding: .day, value: -1, to: today) else { return false }
        let missed = RaceEngine.weeks(goal).flatMap(\.runs).filter { $0.date >= from && $0.date < today }
        return missed.count >= 2 && milesRun(from: from, through: last, pace: 11) == 0
            && !(dayLog(on: today)?.workouts.contains(where: \.isRun) ?? false)
    }

    /// What's worth changing about the runs ahead, wherever they came from.
    func raceWarnings(_ goal: RaceGoal, now: Date = Date()) -> [String] {
        let cal = Calendar.current, today = cal.startOfDay(for: now), pace = RaceEngine.easyPace(goal)
        func miles(_ p: PlannedWorkout) -> Double { p.distanceMiles ?? Double(p.minutes) / pace }
        let ahead = plannedWorkouts.filter {
            $0.date >= today && $0.date < goal.day && $0.completedAt == nil && Sport.named(in: $0.name).contains(.run)
                && dayLog(on: $0.date)?.isWorkoutSkipped(TrainingSession($0).skipKey) != true
        }.sorted { $0.date < $1.date }
        var out: [String] = []
        func name(_ p: PlannedWorkout) -> String { "\(p.name) on \(p.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))" }

        let final = ahead.filter { $0.date.days(to: goal.day) <= 6 }
        if let long = final.max(by: { miles($0) < miles($1) }), miles(long) > max(5, goal.distance.miles * 0.4) || long.minutes > 75 {
            out.append("\(name(long)) is a long one for race week. Cut it to 45 minutes or less, or leave it out.")
        }
        if let hard = final.first(where: { $0.intensity == .hard && $0.date.days(to: goal.day) <= 2 }) {
            out.append("\(name(hard)) is hard, and too close to the race. Make it easy or rest.")
        }
        // More than a tenth past the longest of the last 30 days is where
        // injuries went up. Half a mile either way is nothing.
        if !goal.writesRuns {
            var longest = runningNow(now: now).longestMiles
            for run in ahead where run.date.days(to: goal.day) > 6 {
                if longest > 0, miles(run) > max(longest * 1.1, longest + 0.5) + 0.05 {
                    out.append("\(name(run)) is \(Units.distance(miles(run))), a big step up from \(Units.distance(longest)), the longest lately.")
                    break
                }
                longest = max(longest, miles(run))
            }
        }
        return out
    }
}
