import Foundation

/// Where the weight goes if the goals are held, day by day to the goal.
///
/// What's eaten is the budget; what's burned is learned from the log once
/// there's enough of it, and a formula until then. Both come down with the
/// weight. The range is how far off the burn could be, and it narrows as more
/// days are logged.
struct Outlook {
    struct Point: Identifiable {
        let date: Date
        let weight: Double
        /// If it goes faster.
        let low: Double
        /// If it goes slower.
        let high: Double
        var id: Date { date }
    }

    /// The lowest budget Steady sets, and what it really loses in pounds.
    struct Lowest: Equatable {
        let calories: Int, perWeek: Double
        var says: String {
            "This is the lowest budget Steady sets, \(calories.formatted()) calories a day. "
                + (perWeek < 0.1 ? "It about holds your weight" : "It loses about \(Units.weight(perWeek, 1...1)) a week")
                + ", and a faster pace comes out the same."
        }
    }

    let points: [Point]
    let goal: Double
    /// Food-logged days behind it, of the last 28. nil while it's still the formula.
    let learnedDays: Int?
    let reached: Date?
    let soonest: Date?
    let latest: Date?
    /// Set when the pace asks for less than the lowest budget, so a quicker
    /// one comes out the same.
    let lowest: Lowest?

    private static let close = 0.05, window = 28, longest = 730

    private init(points: [Point], goal: Double, learnedDays: Int?, lowest: Lowest?) {
        self.lowest = lowest
        self.points = points
        self.goal = goal
        self.learnedDays = learnedDays
        reached = points.first { $0.weight <= goal + Self.close }?.date
        soonest = points.first { $0.low <= goal + Self.close }?.date
        latest = points.first { $0.high <= goal + Self.close }?.date
    }

    var start: Point { points[0] }
    /// The budget is about what's burned, so nothing much changes.
    var isFlat: Bool { reached == nil && points[points.count - 1].weight > start.weight - 1 }

    /// nil before it begins. Once the goal is reached, it stays there.
    func on(_ date: Date) -> Point? {
        let n = start.date.days(to: date)
        return n < 0 ? nil : points[min(n, points.count - 1)]
    }

    /// The end of each month on the way, for a list.
    func months(_ limit: Int) -> [Point] {
        let cal = Calendar.current
        return Array(points.dropFirst().lazy.filter { p in
            cal.date(byAdding: .day, value: 1, to: p.date).map { cal.component(.day, from: $0) == 1 } ?? false && reached.map { p.date < $0 } ?? true
        }.prefix(limit))
    }

    var basis: String {
        guard let learnedDays else {
            return "This uses a standard formula for now. Log food and weigh in for about two weeks, and it learns from your own results."
        }
        return learnedDays < Self.window
            ? "Learned from \(learnedDays) days of your food and weight. The range narrows as you log more."
            : "Learned from your last \(Self.window) days of food and weight."
    }

    /// With the new start that's been set up, if there is one. nil when
    /// there's nothing to lose.
    static func of(profile: UserProfile, plan: Plan) -> Outlook? { of(profile: profile, plan: plan, start: plan.startHistory.next) }

    /// With a new start taken into account, such as one being tried out.
    static func of(profile: UserProfile, plan: Plan, start: FreshStart?) -> Outlook? {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        let now = PlanGoals(plan), new = start?.goals(for: plan, profile: profile)
        let goal = start?.goalWeight ?? plan.goalWeight
        let weight: Double
        if let typed = new?.weight {
            weight = typed
        } else if let start, start.date <= today {
            weight = CalorieEngine.smoothed(plan: plan, since: start.date, from: start.startingWeight ?? plan.weight(around: start.date))
        } else {
            weight = CalorieEngine.progressWeight(plan: plan)
        }
        guard weight > goal + close else { return nil }

        let learned = CalorieEngine.adaptiveTDEE(profile: profile, plan: plan)
        let current = plan.currentWeight, isAthlete = profile.mode == .athlete
        let addsTraining = plan.fuelTrainingDays || isAthlete
        let factor = addsTraining ? profile.activityLevel.nonExerciseFactor : profile.activityLevel.factor
        func everyDay(learn: Bool) -> Double {
            addsTraining ? CalorieEngine.maintenanceTDEE(profile: profile, plan: plan, weight: current, learn: learn)
                : CalorieEngine.averagedTDEE(profile: profile, plan: plan, weight: current, learn: learn)
        }
        // Burned, and what the budget thinks is burned: the same unless the
        // adaptive budget is off.
        let burned = everyDay(learn: true), assumed = everyDay(learn: plan.adaptiveBudget)
        let own = plan.macroGoals, floor = CalorieEngine.budgetFloor(profile.sex), age = profile.ageYears
        func resting(_ w: Double) -> Double { CalorieEngine.bmr(sex: profile.sex, weightLbs: w, heightInches: profile.heightInches, ageYears: age) }
        let restingNow = resting(current)

        func goals(on date: Date) -> PlanGoals { start.flatMap { date >= $0.date ? new : nil } ?? now }
        func lighter(_ w: Double) -> Double { (resting(w) - restingNow) * factor }
        func budget(_ w: Double, on date: Date) -> Double {
            let goals = goals(on: date), lighter = lighter(w)
            if isAthlete {
                return Double(goals.budget ?? AthleteEngine.targets(profile: profile, plan: plan, maintenanceTDEE: assumed + lighter, sessions: [],
                                                                      bodyweight: w, pace: goals.pace).calories)
            } else {
                let usual = DailyTargets(calories: goals.budget ?? CalorieEngine.dailyBudget(tdee: assumed + lighter,
                                                                                             paceLbsPerWeek: profile.mode.deficitByDefault ? goals.pace : 0, sex: profile.sex),
                                         proteinGrams: goals.protein, waterOunces: plan.waterGoalOunces)
                return Double((1...7).reduce(0) { $0 + own.applied(to: usual, weekday: $1, floor: floor).calories }) / 7
            }
        }
        /// Pounds a day, with workouts left out: what they burn is added to
        /// the budget.
        func loss(_ w: Double, on date: Date) -> Double { (burned + lighter(w) - budget(w, on: date)) / 3500 }

        let doubt = 0.30 - 0.20 * min(1, Double(learned?.loggedDays ?? 0) / Double(window))
        let speed = [1, 1 + doubt, 1 - doubt]
        var at = [weight, weight, weight], daily = [0.0, 0, 0]
        var points = [Point(date: today, weight: weight, low: weight, high: weight)]
        for i in 1...longest {
            guard let date = cal.date(byAdding: .day, value: i, to: today) else { break }
            for k in 0..<3 {
                // Worked out weekly, and on the day new goals begin.
                if i % 7 == 1 || date == start?.date { daily[k] = loss(at[k], on: date) * speed[k] }
                at[k] = max(goal, at[k] - daily[k])
            }
            points.append(Point(date: date, weight: at[0], low: min(at[1], at[0]), high: max(at[2], at[0])))
            if at[2] <= goal { break }
        }
        let first = max(start?.date ?? today, today), held = goals(on: first)
        let isLowest = profile.mode.deficitByDefault && held.budget == nil && assumed + lighter(weight) - held.pace * 500 < Double(floor)
            && budget(weight, on: first) == Double(floor)
        return Outlook(points: points, goal: goal, learnedDays: learned?.loggedDays,
                       lowest: isLowest ? Lowest(calories: floor, perWeek: loss(weight, on: first) * 7) : nil)
    }

    /// When the goal could be reached as things are, for a line beside it. nil
    /// when it's reached, or this budget doesn't get there.
    static func goalDate(profile: UserProfile, plan: Plan) -> Date? { of(profile: profile, plan: plan, start: nil)?.reached }

    // MARK: By an event

    /// The pace to aim for by a date: the gentlest that reaches the goal in
    /// time, or else the gentlest that gets about as far as any can. Nothing
    /// over about 1% of body weight a week.
    static func bestPace(profile: UserProfile, plan: Plan, start: FreshStart, by date: Date, options: [Double]) -> Double {
        let tried = sensible(options, weight: start.startingWeight ?? plan.weight(around: start.date)).map { pace -> (pace: Double, weight: Double) in
            var s = start
            s.pace = pace
            return (pace, of(profile: profile, plan: plan, start: s)?.on(date)?.weight ?? 0)
        }
        let best = tried.map(\.weight).min() ?? 0
        return tried.first { $0.weight <= best + 0.25 }?.pace ?? options[0]
    }

    static func sensible(_ options: [Double], weight: Double) -> [Double] { options.filter { $0 <= max(options[0], weight * 0.01) } }

    /// Whether the goal can be reached by the event, said plainly.
    static func forecast(profile: UserProfile, plan: Plan, start: FreshStart, event: PlanEvent, options: [Double]) -> String? {
        guard let chosen = of(profile: profile, plan: plan, start: start) else { return nil }
        func day(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day()) }
        let goal = Units.weight(chosen.goal), pace = start.pace ?? plan.paceLbsPerWeek
        if let reached = chosen.reached, reached <= event.date { return "You could reach \(goal) around \(day(reached)), in time for \(event.name)." }
        guard let there = chosen.on(event.date)?.weight else { return nil }
        let about = "about \(Units.weight(there, 0...0))"
        let best = bestPace(profile: profile, plan: plan, start: start, by: event.date, options: options)
        if best > pace {
            var s = start
            s.pace = best
            let quicker = of(profile: profile, plan: plan, start: s)
            return "At this pace you'd be \(about) by \(day(event.date)). " + (quicker?.reached.map { $0 <= event.date } ?? false
                ? "\(Units.pace(best)) would reach \(goal) in time."
                : "\(Units.pace(best)) would get you closer: about \(Units.weight(quicker?.on(event.date)?.weight ?? there, 0...0)).")
        }
        let lost = chosen.start.weight - there
        return "Reaching \(goal) by \(day(event.date)) isn't realistic. "
            + (lost < 1 ? "This budget would hold you at \(about)." : "This pace gets you as far as is sensible: \(about), \(Units.weight(lost, 0...0)) down.")
            + (chosen.reached.map { " Keep going and you'd reach your goal around \(day($0))." } ?? "")
    }
}
