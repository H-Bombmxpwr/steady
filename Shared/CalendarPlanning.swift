import Foundation

// What the calendar can do to a day: move a session, add one, mark it a rest.

extension Plan {
    /// Sessions of the day's own, as opposed to ones a friend or coach added on top.
    private func ownPlan(on date: Date) -> [PlannedWorkout] { plannedWorkouts(on: date).filter { !$0.joinsDay } }

    /// A dated session replaces the weekly schedule for its date. So before
    /// one is added, that date's weekly sessions are written out beside it,
    /// or adding a run would quietly take the gym off that day.
    func writeOutWeekly(on date: Date) {
        guard ownPlan(on: date).isEmpty else { return }
        for entry in scheduledWorkouts(on: date) where !entry.isRest {
            plannedWorkouts.append(PlannedWorkout(date: date, name: entry.name, minutes: entry.minutes,
                                                  hour: entry.hour, minute: entry.minute,
                                                  category: entry.category, intensity: entry.intensity))
        }
    }

    /// Done is done, and a session agreed with a friend is theirs too.
    func canMove(_ session: TrainingSession) -> Bool {
        !session.completed && !session.withFriend && session.origin != .logged
    }

    /// Move one session to another day. Weekly sessions move for that date
    /// only. One from a connected calendar is called off where it was and
    /// copied, because the next sync would put the original back.
    @discardableResult
    func move(_ session: TrainingSession, from: Date, to: Date, now: Date = Date()) -> Bool {
        let cal = Calendar.current
        let from = cal.startOfDay(for: from), to = cal.startOfDay(for: to)
        guard from != to, to >= cal.startOfDay(for: now), canMove(session) else { return false }

        if session.origin == .schedule { writeOutWeekly(on: from) }
        guard let planned = plannedWorkouts(on: from).first(where: {
            session.origin == .schedule ? TrainingSession($0).skipKey == session.skipKey : TrainingSession($0).id == session.id
        }) else { return false }

        if planned.isFromCoach {
            planned.date = to
            return true
        }
        writeOutWeekly(on: to)
        if planned.isImported {
            ensureDay(plan: self, date: from).setWorkoutSkipped(session.skipKey, true)
            plannedWorkouts.append(PlannedWorkout(date: to, name: planned.name, minutes: planned.minutes,
                                                  hour: session.hour, minute: session.minute,
                                                  category: planned.category, intensity: planned.intensity,
                                                  details: planned.details, tss: planned.tss,
                                                  distanceMiles: planned.distanceMiles))
            return true
        }
        planned.date = to
        planned.hour = session.hour
        planned.minute = session.minute
        // With nothing dated left, the weekly schedule would fill the day again.
        if ownPlan(on: from).isEmpty, !scheduledWorkouts(on: from).isEmpty { addRest(on: from) }
        return true
    }

    /// Plan a session on one date, or every week on that weekday.
    func addSession(name: String, minutes: Int, hour: Int, minute: Int, category: WorkoutCategory,
                    intensity: WorkoutIntensity, on date: Date, weekly: Bool) {
        // The date's own plan would hide the weekly slot on that date.
        let alsoToday = weekly && !ownPlan(on: date).isEmpty
        if weekly {
            schedule.append(WorkoutScheduleEntry(weekday: Calendar.current.component(.weekday, from: date), name: name,
                                                 minutes: minutes, hour: hour, minute: minute,
                                                 category: category, intensity: intensity))
        }
        guard !weekly || alsoToday else { return }
        writeOutWeekly(on: date)
        plannedWorkouts.append(PlannedWorkout(date: date, name: name, minutes: minutes, hour: hour, minute: minute,
                                              category: category, intensity: intensity))
    }

    /// Call off whatever is planned and mark the day as rest. Anything called
    /// off can be put back from the Day Plan.
    func makeRestDay(_ date: Date) {
        let sessions = allSessions(on: date)
        if !sessions.isEmpty {
            let day = ensureDay(plan: self, date: date)
            for session in sessions where !session.completed { day.setWorkoutSkipped(session.skipKey, true) }
        }
        if !plannedWorkouts(on: date).contains(where: \.isRest) {
            writeOutWeekly(on: date)
            addRest(on: date)
        }
    }

    /// Undo `makeRestDay`.
    func clearRestDay(_ date: Date) {
        let rest = plannedWorkouts(on: date).filter(\.isRest)
        plannedWorkouts.removeAll { p in rest.contains { $0 === p } }
        rest.forEach { modelContext?.delete($0) }
        guard let day = dayLog(on: date) else { return }
        for session in allSessions(on: date) { day.setWorkoutSkipped(session.skipKey, false) }
    }

    /// How to put these dates' training back exactly as it is now.
    func trainingRestore(for dates: [Date]) -> () -> Void {
        struct Saved {
            let date: Date, name: String, minutes: Int, hour: Int, minute: Int, category: WorkoutCategory
            let intensity: WorkoutIntensity, details: String?, source: String, externalID: String?, tss: Double?
            let miles: Double?, completedAt: Date?, built: Bool, createdAt: Date
        }
        let saved = dates.flatMap { plannedWorkouts(on: $0) }.map {
            Saved(date: $0.date, name: $0.name, minutes: $0.minutes, hour: $0.hour, minute: $0.minute, category: $0.category,
                  intensity: $0.intensity, details: $0.details, source: $0.source, externalID: $0.externalID, tss: $0.tss,
                  miles: $0.distanceMiles, completedAt: $0.completedAt, built: $0.workoutBuilt, createdAt: $0.createdAt)
        }
        let skips = dates.map { (date: $0, keys: dayLog(on: $0)?.skippedWorkoutsRaw ?? []) }
        let weekly = Set(schedule.map(ObjectIdentifier.init))
        return { [weak self] in
            guard let self else { return }
            let doomed = dates.flatMap { self.plannedWorkouts(on: $0) }
            plannedWorkouts.removeAll { p in doomed.contains { $0 === p } }
            doomed.forEach { self.modelContext?.delete($0) }
            for s in saved {
                let back = PlannedWorkout(date: s.date, name: s.name, minutes: s.minutes, hour: s.hour, minute: s.minute,
                                          category: s.category, intensity: s.intensity, details: s.details, source: s.source,
                                          externalID: s.externalID, tss: s.tss, distanceMiles: s.miles)
                back.completedAt = s.completedAt
                back.workoutBuilt = s.built
                back.createdAt = s.createdAt
                plannedWorkouts.append(back)
            }
            for (date, keys) in skips { dayLog(on: date)?.skippedWorkoutsRaw = keys }
            removeScheduleEntries(schedule.filter { !weekly.contains(ObjectIdentifier($0)) })
        }
    }
}

// MARK: - A day, as the calendar draws it

struct CalendarDay: Identifiable {
    struct Mark: Hashable {
        let category: WorkoutCategory
        let done: Bool
    }

    let date: Date
    /// Planned sessions, done ones included, in clock order.
    var sessions: [TrainingSession]
    /// Logged on top of the plan.
    var extras: [WorkoutLog]
    var isRest: Bool
    /// Share of the day's goals met. Nil ahead of today, or with nothing logged.
    var fraction: Double?

    var id: Date { date }
    var marks: [Mark] {
        sessions.map { Mark(category: $0.category, done: $0.completed) } + extras.map { Mark(category: $0.category, done: true) }
    }
    var minutesDone: Int { sessions.filter(\.completed).reduce(0) { $0 + $1.minutes } + extras.reduce(0) { $0 + $1.minutes } }
    func minutesAhead(today: Date) -> Int {
        date < today ? 0 : sessions.filter { !$0.completed }.reduce(0) { $0 + $1.minutes }
    }

    static func build(_ dates: [Date], plan: Plan, profile: UserProfile, now: Date = Date()) -> [CalendarDay] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let book = TargetBook(profile: profile, plan: plan)
        let logs = Dictionary(plan.days.map { (cal.startOfDay(for: $0.date), $0) }, uniquingKeysWith: { a, _ in a })
        return dates.map { date in
            let log = logs[date]
            let scored = date <= today ? log.flatMap { $0.hasActivity ? $0 : nil } : nil
            let sessions = plan.sessions(on: date, log: log)
            return CalendarDay(date: date,
                               sessions: sessions.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) },
                               extras: plan.bonusWorkouts(on: date, log: log),
                               isRest: sessions.isEmpty && plan.isRestDay(on: date),
                               fraction: scored.map { CalorieEngine.completionFraction(day: $0, plan: plan, targets: book.targets(on: date)) })
        }
    }
}

struct TrainingTotals: Equatable {
    var workouts = 0, minutesDone = 0, minutesAhead = 0
    var minutes: Int { minutesDone + minutesAhead }

    init(_ days: [CalendarDay], now: Date = Date()) {
        let today = Calendar.current.startOfDay(for: now)
        for day in days {
            workouts += day.extras.count + day.sessions.filter { $0.completed || day.date >= today }.count
            minutesDone += day.minutesDone
            minutesAhead += day.minutesAhead(today: today)
        }
    }

    /// "3 h 20 min", or "45 min".
    static func text(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
