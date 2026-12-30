import Foundation

/// How trained and how tired, on one day.
struct LoadDay: Identifiable, Equatable {
    var date: Date
    var fitness: Double
    var fatigue: Double
    /// Fitness gained over the last week.
    var ramp: Double?

    var id: Date { date }
    var form: Double { fitness - fatigue }
    /// Form against fitness, so the same number means the same thing to a
    /// beginner and to someone training fifteen hours a week.
    var share: Double { fitness > 0 ? form / fitness : 0 }
}

/// What the training load says about today, in plain words. Built from the
/// workouts in Steady's own log; Intervals.icu's numbers stand in when it's
/// connected, and nothing here needs it. Worked out on the phone. It advises; it never changes the plan or the targets by itself.
enum TrainingCoach {
    enum Mood { case learning, fresh, steady, building, tired }

    struct Advice: Equatable {
        var mood: Mood
        var title: String
        var line: String
        /// Worth saying on the Day Plan as well.
        var aboutToday = false
    }

    /// Below this, a couple of workouts swing the numbers too far to read.
    static let enoughFitness = 10.0

    /// A session's load: what the plan says, or a fair guess from how long
    /// and how hard.
    static func load(of session: TrainingSession) -> Double {
        if let tss = session.tss, tss > 0 { return tss }
        return load(minutes: session.minutes, intensity: session.intensity, category: session.category)
    }

    static func load(minutes: Int, intensity: WorkoutIntensity, category: WorkoutCategory) -> Double {
        let perHour: Double = switch intensity {
        case .easy: 40
        case .moderate: 60
        case .hard: 80
        }
        let share = category == .cardio || category == .sports ? 1 : 0.5
        return perHour * share * Double(minutes) / 60
    }

    /// Three weeks before the averages mean anything.
    static let enoughDays = 21

    /// Fitness and fatigue from Steady's own log, oldest first.
    static func history(of plan: Plan, today: Date = Calendar.current.startOfDay(for: Date())) -> [LoadDay] {
        let cal = Calendar.current
        var loads: [Date: Double] = [:]
        for day in plan.days where !day.workouts.isEmpty && day.date.days(to: today) >= 0 && day.date.days(to: today) <= 180 {
            loads[cal.startOfDay(for: day.date), default: 0] += day.workouts.reduce(0) {
                $0 + load(minutes: $1.minutes, intensity: $1.intensity, category: $1.category)
            }
        }
        guard let first = loads.keys.min() else { return [] }
        let dates = (0...first.days(to: today)).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
        // Started from the first month's average, not zero: nobody was
        // untrained the day before they began logging.
        let opening = dates.prefix(28)
        let usual = opening.reduce(0) { $0 + (loads[$1] ?? 0) } / Double(opening.count)
        var fitness = usual, fatigue = usual, out: [LoadDay] = []
        for date in dates {
            let load = loads[date] ?? 0
            fitness += (load - fitness) / 42
            fatigue += (load - fatigue) / 7
            out.append(LoadDay(date: date, fitness: fitness, fatigue: fatigue, ramp: out.count >= 7 ? fitness - out[out.count - 7].fitness : nil))
        }
        return out
    }

    /// Whose numbers to use. Intervals.icu's know more (power, heart rate,
    /// years of history), but only while they're current.
    @MainActor
    static func days(plan: Plan, now: Date = Date()) -> (days: [LoadDay], fromIntervals: Bool) {
        let theirs = Intervals.shared.load
        if let last = theirs.last, last.date.days(to: now) <= 2 { return (theirs, true) }
        return (history(of: plan, today: Calendar.current.startOfDay(for: now)), false)
    }

    /// Athletes always; elsewhere only for someone who connected it.
    @MainActor
    static func shows(_ profile: UserProfile) -> Bool { profile.mode == .athlete || !Intervals.shared.load.isEmpty }

    /// The days ahead if the plan is followed.
    static func ahead(from now: LoadDay, loads: [Double]) -> [LoadDay] {
        var last = now
        return loads.enumerated().map { i, load in
            last = LoadDay(date: Calendar.current.date(byAdding: .day, value: i + 1, to: now.date) ?? now.date,
                           fitness: last.fitness + (load - last.fitness) / 42, fatigue: last.fatigue + (load - last.fatigue) / 7)
            return last
        }
    }

    /// Nil when there's nothing recent to go on.
    static func advise(_ days: [LoadDay], ahead: [LoadDay], today sessions: [TrainingSession], recovery: Recovery = Recovery(),
                       losingWeight: Bool, now: Date = Date()) -> Advice? {
        guard let last = days.last, last.date.days(to: Calendar.current.startOfDay(for: now)) <= 2 else { return nil }
        guard last.fitness >= enoughFitness, days.count >= enoughDays else {
            return Advice(mood: .learning, title: "Getting a baseline", line: "This needs a few more weeks of training.")
        }
        let hard = sessions.first { !$0.completed && $0.intensity == .hard }
        let food = losingWeight ? " Eat closer to maintenance until it eases." : " Eat to your full target and protect your sleep."

        if last.share < -0.3 {
            if let hard {
                return Advice(mood: .tired, title: "Take it easy today",
                              line: "You're carrying a lot of fatigue and \(hard.name) is a hard one. Move it, or swap it for something easy." + food, aboutToday: true)
            }
            return Advice(mood: .tired, title: "Deep in it", line: "Fatigue is well ahead of fitness. Keep the next days easy." + food)
        }
        if let hard, recovery.note != nil {
            return Advice(mood: .tired, title: "Check in before you go hard",
                          line: "Your recovery is off its usual and \(hard.name) is on the plan. Ease in and cut it short if it feels wrong.", aboutToday: true)
        }
        if let ramp = last.ramp, ramp > 8 {
            return Advice(mood: .building, title: "Building fast", line: "Fitness is up \(Int(ramp.rounded())) in a week, which is quick. Hold here for a week before adding more." + food)
        }
        if let low = ahead.min(by: { $0.share < $1.share }), low.share < -0.3 {
            return Advice(mood: .building, title: "A big week ahead",
                          line: "The plan leaves you most tired on \(low.date.formatted(.dateTime.weekday(.wide))). Fuel the day before it and keep the easy days easy.")
        }
        if last.share > 0.2 {
            return Advice(mood: .fresh, title: "Very fresh", line: "Good for a race or a test. Otherwise fitness is starting to slip, so it's time to train.")
        }
        if last.share > 0.05 {
            return Advice(mood: .fresh, title: hard == nil ? "Fresh" : "A good day to go hard",
                          line: hard.map { "You're rested, so \($0.name) should land well. Eat for it beforehand." } ?? "Rested and ready for something harder.")
        }
        if last.share < -0.1 {
            return Advice(mood: .building, title: "Building well", line: "This much fatigue is usual while fitness builds. Eat to your target.")
        }
        return Advice(mood: .steady, title: "Holding steady", line: "Training and rest are about even, so fitness is holding.")
    }

    /// What a race changes. Near one, "very fresh" isn't a reason to train more.
    static func racing(_ race: Plan.RaceStatus, otherwise usual: Advice) -> Advice? {
        let name = race.goal.title
        switch race.daysLeft {
        case ..<0:
            return race.daysLeft < -7 ? nil
                : Advice(mood: .steady, title: "Recover", line: "You've just raced. Keep it to easy movement until your legs feel normal, a week or so.")
        case 0:
            return Advice(mood: .fresh, title: "Race day", line: "\(name) at \(race.goal.date.formatted(date: .omitted, time: .shortened)). Start slower than feels right.")
        case 1...2:
            return Advice(mood: .fresh, title: race.daysLeft == 1 ? "Race tomorrow" : "Two days to go",
                          line: RaceFood.loads(race.goal) ? "Rest, and eat your carbs. They're raised for the \(name.lowercased())." : "Rest, and eat as usual.")
        default: break
        }
        guard race.phase == .taper, usual.mood != .learning else { return nil }
        if usual.mood == .tired { return Advice(mood: .tired, title: usual.title, line: "The taper is there to clear this. Skip anything that isn't easy until it does.", aboutToday: usual.aboutToday) }
        return Advice(mood: .fresh, title: "Tapering", line: "\(race.daysLeft) days to go. Fitness holds while the tiredness goes. Feeling restless or heavy-legged is normal, so don't add runs.")
    }

    /// Everything the card and the Day Plan show, for this plan today.
    @MainActor
    static func read(plan: Plan, profile: UserProfile, recovery: Recovery = Recovery(), now: Date = Date()) -> (days: [LoadDay], ahead: [LoadDay], advice: Advice, fromIntervals: Bool)? {
        guard shows(profile) else { return nil }
        let (days, fromIntervals) = days(plan: plan, now: now)
        guard let last = days.last else { return nil }
        let today = Calendar.current.startOfDay(for: now)
        let loads = (0...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }.map { day in
            plan.sessions(on: day).filter { !$0.completed }.reduce(0) { $0 + load(of: $1) }
        }
        // Today's reading has today's training so far; add what's left of it.
        var start = last
        start.date = today
        start.fitness += loads[0] / 42
        start.fatigue += loads[0] / 7
        let next = ahead(from: start, loads: Array(loads.dropFirst()))
        let race = plan.activeRace(profile).map { plan.raceStatus($0, now: now) }
        let closeToRace = race?.phase == .peak || race?.phase == .taper
        let losing = profile.mode == .weightLoss || (profile.mode == .athlete && !plan.eatAtMaintenance && plan.paceLbsPerWeek > 0 && !closeToRace)
        guard let advice = advise(days, ahead: next, today: plan.sessions(on: today), recovery: recovery,
                                  losingWeight: losing, now: now) else { return nil }
        return (days, next, race.flatMap { racing($0, otherwise: advice) } ?? advice, fromIntervals)
    }
}
