import Foundation

/// Daily targets derived from the user's profile and plan.
///
/// Carbs and fat are filled in by athlete mode, which periodizes macros
/// against the day's training load, or by goals the person set themselves
/// (`MacroGoals`). Otherwise they're nil.
struct DailyTargets {
    let calories: Int
    let proteinGrams: Int
    let waterOunces: Int
    var carbGrams: Int? = nil
    var fatGrams: Int? = nil
    var trainingLoad: TrainingLoad? = nil
    /// `carbGrams` is a goal for carbs less fiber.
    var netCarbs = false
}

/// A smoothed weight sample.
struct TrendPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let raw: Double?
    let trend: Double
}

/// Habit stats for the dashboard.
struct StreakStats {
    let current: Int          // consecutive "goals met" days ending today/yesterday
    let consistency: Double   // fraction of days since start that met goals
    let daysTracked: Int
}

/// Rolling 7-day summary for the weekly insight card.
struct WeeklyInsight {
    let avgCalories: Int
    let calorieBudget: Int
    let daysMet: Int
    let daysApplicable: Int
    let trendDelta7d: Double? // smoothed weight change over last 7 days
    let suggestion: String
}

/// What the adaptive engine learned from recent logs — shown in Settings so
/// the budget never changes silently.
struct AdaptiveTDEE {
    let observed: Double      // TDEE implied by intake vs weight change
    let formula: Double       // Mifflin-St Jeor × activity, for comparison
    let blended: Double       // what the budget actually uses
    let loggedDays: Int       // food-logged days that fed the estimate
    let spanDays: Int         // days between first and last weigh-in used
}

/// Energy-balance math: Mifflin-St Jeor BMR, activity-scaled TDEE, and a
/// deficit-based daily calorie budget with safety floors.
enum CalorieEngine {

    static func bmr(sex: BiologicalSex, weightLbs: Double, heightInches: Double, ageYears: Int) -> Double {
        let kg = weightLbs * 0.45359237
        let cm = heightInches * 2.54
        let base = 10.0 * kg + 6.25 * cm - 5.0 * Double(ageYears)
        switch sex {
        case .male: return base + 5
        case .female: return base - 161
        case .unspecified: return base - 78   // midpoint of the male/female constants
        }
    }

    static func tdee(sex: BiologicalSex, weightLbs: Double, heightInches: Double,
                     ageYears: Int, activity: ActivityLevel) -> Double {
        bmr(sex: sex, weightLbs: weightLbs, heightInches: heightInches, ageYears: ageYears) * activity.factor
    }

    /// 1 lb of fat ≈ 3500 kcal, so pace (lb/week) sets the daily deficit.
    /// Floors: 1500 kcal (male) / 1200 kcal (female) — below these, budgets
    /// are widely considered unsafe without medical supervision.
    static func dailyBudget(tdee: Double, paceLbsPerWeek: Double, sex: BiologicalSex) -> Int {
        let deficit = paceLbsPerWeek * 3500.0 / 7.0
        return Int(max(Double(budgetFloor(sex)), tdee - deficit).rounded())
    }

    static func budgetFloor(_ sex: BiologicalSex) -> Int {
        switch sex {
        case .male: 1500
        case .female: 1200
        case .unspecified: 1350
        }
    }

    /// 0.8 g protein per lb of goal body weight (muscle retention in a deficit).
    static func proteinTargetGrams(goalWeightLbs: Double) -> Int {
        Int((goalWeightLbs * 0.8).rounded())
    }

    // MARK: - Adaptive TDEE

    /// Learn the real burn rate from the user's own data: over the last 28
    /// full days, average logged intake minus the calories the weight trend
    /// says were stored/lost (3500 kcal/lb) is the TDEE that actually
    /// happened. Needs 14+ food-logged days and weigh-ins spanning 14+ days,
    /// otherwise returns nil and the formula stands alone.
    static func adaptiveTDEE(profile: UserProfile, plan: Plan) -> AdaptiveTDEE? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let windowStart = cal.date(byAdding: .day, value: -28, to: today) else { return nil }

        // Today is partial — a half-logged day would drag the average down.
        let logged = plan.days.filter {
            $0.date >= windowStart && $0.date < today && $0.totalCalories > 0
        }
        guard logged.count >= 14 else { return nil }

        let trendInWindow = weightTrend(plan: plan).filter { $0.date >= windowStart && $0.date <= today }
        guard let first = trendInWindow.first, let last = trendInWindow.last else { return nil }
        let spanDays = first.date.days(to: last.date)
        guard spanDays >= 14 else { return nil }

        let avgIntake = Double(logged.reduce(0) { $0 + $1.totalCalories }) / Double(logged.count)
        let lbsPerDay = (last.trend - first.trend) / Double(spanDays)
        let formula = tdee(sex: profile.sex,
                           weightLbs: plan.currentWeight,
                           heightInches: profile.heightInches,
                           ageYears: profile.ageYears,
                           activity: profile.activityLevel)
        // Clamp: unlogged snacks or a scale jump can imply absurd burn rates.
        let observed = min(max(avgIntake - lbsPerDay * 3500.0, formula * 0.6), formula * 1.5)

        // The formula keeps at least a 20% anchor; trust in the observed
        // number grows with how much of the window was actually logged.
        let weight = min(0.8, Double(logged.count) / 28.0)
        let blended = formula * (1 - weight) + observed * weight
        return AdaptiveTDEE(observed: observed, formula: formula, blended: blended,
                            loggedDays: logged.count, spanDays: spanDays)
    }

    // MARK: - Maintenance

    /// Average calories the last 28 days of *logged* training actually cost,
    /// per day. Used to strip training out of a learned TDEE so athlete mode
    /// can add each day's own session back without counting it twice.
    static func averageLoggedTrainingBurn(plan: Plan, days: Int = 28) -> Double {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let start = cal.date(byAdding: .day, value: -days, to: today) else { return 0 }
        let window = plan.days.filter { $0.date >= start && $0.date < today }
        guard !window.isEmpty else { return 0 }

        let total = window.reduce(0.0) { sum, day in
            sum + day.workouts.reduce(0.0) { inner, workout in
                // What the watch measured, when it did. The day adds the measured
                // number back, so subtracting an estimate here left the gap in
                // the budget.
                if let measured = workout.recordedCalories, measured > 0 { return inner + Double(measured) }
                return inner + Double(FuelingEngine.plan(category: workout.category,
                                                  intensity: workout.intensity,
                                                  minutes: workout.minutes,
                                                  bodyweightLbs: plan.currentWeight).burnCalories)
            }
        }
        return total / Double(days)
    }

    /// What the body costs *before* today's session — everything except the
    /// training, which is added back on the day it happens.
    ///
    /// This is the piece that stops the double count. `ActivityLevel.factor`
    /// already bakes in "exercise 3–5 days a week", and a learned TDEE
    /// contains whatever training actually happened. Adding a session burn on
    /// top of either would feed an athlete their hardest day twice.
    static func maintenanceTDEE(profile: UserProfile, plan: Plan, weight: Double? = nil, learn: Bool? = nil) -> Double {
        let weight = weight ?? plan.currentWeight
        if learn ?? plan.adaptiveBudget, let adaptive = adaptiveTDEE(profile: profile, plan: plan) {
            // The learned number is total burn including training. Subtract
            // the training it saw to get the everything-else baseline.
            let baseline = adaptive.blended - averageLoggedTrainingBurn(plan: plan)
            // Never let the subtraction fall below resting metabolism.
            let floor = bmr(sex: profile.sex, weightLbs: weight,
                            heightInches: profile.heightInches, ageYears: profile.ageYears)
            return max(floor * 1.15, baseline)
        }
        // Formula path: use the non-exercise multiplier, since the sessions
        // are counted individually.
        return bmr(sex: profile.sex, weightLbs: weight,
                   heightInches: profile.heightInches, ageYears: profile.ageYears)
            * profile.activityLevel.nonExerciseFactor
    }

    /// The day's targets before any workout. TDEE tracks the current (latest logged) weight so the
    /// budget adjusts as weight comes down; when adaptive budgeting is on and
    /// there's enough history, the learned TDEE replaces the formula. A
    /// manual override wins over both.
    static func targets(profile: UserProfile, plan: Plan) -> DailyTargets {
        // Athlete mode's whole target set is a function of the day's training,
        // so "today" is the only sensible answer to an undated question.
        if profile.mode == .athlete {
            return targets(profile: profile, plan: plan,
                           on: Calendar.current.startOfDay(for: Date()))
        }

        // Each workout is added on its own day, so the base leaves exercise
        // out. With that switched off nothing adds it, and the usual amount
        // has to be in every day.
        return targets(profile: profile, plan: plan,
                       tdee: plan.fuelTrainingDays ? maintenanceTDEE(profile: profile, plan: plan) : averagedTDEE(profile: profile, plan: plan))
    }

    /// What an average day costs, the usual exercise included.
    static func averagedTDEE(profile: UserProfile, plan: Plan, weight: Double? = nil, learn: Bool? = nil) -> Double {
        if learn ?? plan.adaptiveBudget, let adaptive = adaptiveTDEE(profile: profile, plan: plan) { return adaptive.blended }
        return tdee(sex: profile.sex,
                    weightLbs: weight ?? plan.currentWeight,
                    heightInches: profile.heightInches,
                    ageYears: profile.ageYears,
                    activity: profile.activityLevel)
    }

    fileprivate static func targets(profile: UserProfile, plan: Plan, tdee t: Double, goals: PlanGoals? = nil) -> DailyTargets {
        let goals = goals ?? PlanGoals(plan)
        // General health never runs a deficit — whatever pace the plan is
        // carrying (from a previous mode, say) doesn't apply here.
        let pace = profile.mode.deficitByDefault ? goals.pace : 0
        let calories = goals.budget
            ?? dailyBudget(tdee: t, paceLbsPerWeek: pace, sex: profile.sex)
        let usual = DailyTargets(calories: calories,
                                 proteinGrams: goals.protein,
                                 waterOunces: plan.waterGoalOunces)
        return plan.macroGoals.applied(to: usual, weekday: nil, floor: budgetFloor(profile.sex))
    }

    // MARK: - Daily goal scoring

    /// Progress on each goal that applies to a given day: only the goals the
    /// person tracks, and a workout only on days they scheduled one.
    static func goalProgress(day: DayLog, targets: DailyTargets, workoutScheduled: Bool,
                             goals: [DailyGoal] = DailyGoal.allCases,
                             supplementsDue: [String] = [], sleepGoal: Double? = nil) -> [GoalProgress] {
        goals.compactMap { goal in
            switch goal {
            case .calories:
                return GoalProgress(goal: goal,
                                    progress: Double(day.totalCalories) / Double(max(1, targets.calories)),
                                    met: day.totalCalories > 0 && day.totalCalories <= targets.calories)
            case .protein:
                return GoalProgress(goal: goal,
                                    progress: min(1, Double(day.totalProtein) / Double(max(1, targets.proteinGrams))),
                                    met: day.totalProtein >= targets.proteinGrams)
            case .water:
                return GoalProgress(goal: goal,
                                    progress: min(1, Double(day.waterOunces) / Double(max(1, targets.waterOunces))),
                                    met: day.waterOunces >= targets.waterOunces)
            case .photo:
                let done = !day.photos.isEmpty
                return GoalProgress(goal: goal, progress: done ? 1 : 0, met: done)
            case .workout:
                guard workoutScheduled else { return nil }
                let done = !day.workouts.isEmpty
                return GoalProgress(goal: goal, progress: done ? 1 : 0, met: done)
            case .supplements:
                // Only on days something is due, like the workout goal.
                guard !supplementsDue.isEmpty else { return nil }
                let taken = supplementsDue.filter(day.takenSupplements.contains).count
                return GoalProgress(goal: goal,
                                    progress: Double(taken) / Double(supplementsDue.count),
                                    met: taken == supplementsDue.count)
            case .sleep:
                // Only on nights there's a number for.
                guard let sleepGoal, let hours = day.sleepHours else { return nil }
                let met = Plan.sleepMet(hours, goal: sleepGoal)
                return GoalProgress(goal: goal, progress: min(1, hours / max(1, sleepGoal)), met: met)
            }
        }
    }

    /// The pass/fail checks that apply to a given day.
    static func checks(day: DayLog, targets: DailyTargets, workoutScheduled: Bool,
                       goals: [DailyGoal] = DailyGoal.allCases) -> [Bool] {
        goalProgress(day: day, targets: targets, workoutScheduled: workoutScheduled, goals: goals).map(\.met)
    }

    /// Share of the day's applicable goals met. A day that asks nothing of
    /// you — a rest day for someone who only tracks workouts — is complete.
    static func completionFraction(day: DayLog, targets: DailyTargets, workoutScheduled: Bool,
                                   goals: [DailyGoal] = DailyGoal.allCases) -> Double {
        let c = checks(day: day, targets: targets, workoutScheduled: workoutScheduled, goals: goals)
        guard !c.isEmpty else { return 1 }
        return Double(c.filter { $0 }.count) / Double(c.count)
    }

    /// ≥ 75% of the day's applicable goals met — the "on target" measure.
    static func dayMet(day: DayLog, targets: DailyTargets, workoutScheduled: Bool,
                       goals: [DailyGoal] = DailyGoal.allCases) -> Bool {
        completionFraction(day: day, targets: targets, workoutScheduled: workoutScheduled, goals: goals) >= 0.75
    }

    /// Plan-aware conveniences: the person's own goals and schedule.
    static func goalProgress(day: DayLog, plan: Plan, targets: DailyTargets) -> [GoalProgress] {
        goalProgress(day: day, targets: targets,
                     workoutScheduled: plan.isWorkoutScheduled(on: day.date), goals: plan.enabledGoals,
                     supplementsDue: plan.supplementsDue(on: day.date), sleepGoal: plan.sleepGoal(for: day))
    }

    /// `forFriends` leaves sleep out: it never leaves the phone.
    static func completionFraction(day: DayLog, plan: Plan, targets: DailyTargets, forFriends: Bool = false) -> Double {
        let c = goalProgress(day: day, plan: plan, targets: targets).filter { !forFriends || $0.goal != .sleep }.map(\.met)
        guard !c.isEmpty else { return 1 }
        return Double(c.filter { $0 }.count) / Double(c.count)
    }

    static func dayMet(day: DayLog, plan: Plan, targets: DailyTargets) -> Bool {
        completionFraction(day: day, plan: plan, targets: targets) >= 0.75
    }

    /// Whether a day keeps the streak alive, per the plan's streak mode:
    /// anything logged, at least one goal met (default), or every goal met.
    /// A day with no goals that apply (a rest day for someone who only
    /// tracks workouts) counts if anything was logged.
    static func dayCounts(day: DayLog, plan: Plan, targets: DailyTargets) -> Bool {
        let checks = goalProgress(day: day, plan: plan, targets: targets).map(\.met)
        switch plan.streakMode {
        case .anything:
            return day.hasActivity
        case .oneGoal:
            return checks.isEmpty ? day.hasActivity : checks.contains(true)
        case .allGoals:
            return checks.isEmpty ? day.hasActivity : checks.allSatisfy { $0 }
        }
    }

    // MARK: - Weight trend (exponentially weighted moving average)

    /// Smoothing factor 0.25: responsive enough for sparse logging while still
    /// damping daily water-weight noise.
    static func weightTrend(plan: Plan) -> [TrendPoint] {
        let weighed = plan.days
            .compactMap { d -> (Date, Double)? in d.weight.map { (d.date, $0) } }
            .sorted { $0.0 < $1.0 }
        guard !weighed.isEmpty else { return [] }

        var trend = weighed[0].1
        var points: [TrendPoint] = []
        for (date, raw) in weighed {
            trend += 0.25 * (raw - trend)
            points.append(TrendPoint(date: date, raw: raw, trend: trend))
        }
        return points
    }

    /// Latest smoothed weight (the headline number).
    static func trendWeight(plan: Plan) -> Double {
        weightTrend(plan: plan).last?.trend ?? plan.startingWeight
    }

    /// The weight progress is measured with. After starting over, the smoothing
    /// starts over too: carrying the old trend in showed pounds gained or lost
    /// on day one.
    static func progressWeight(plan: Plan) -> Double {
        plan.startHistory.restarted ? smoothed(plan: plan, since: plan.startDate, from: plan.startingWeight) : trendWeight(plan: plan)
    }

    static func smoothed(plan: Plan, since: Date, from: Double) -> Double {
        plan.days.filter { $0.date >= since && $0.weight != nil }.sorted { $0.date < $1.date }
            .reduce(from) { $0 + 0.25 * (($1.weight ?? $0) - $0) }
    }

    // MARK: - Streaks

    static func streakStats(plan: Plan, targets: DailyTargets) -> StreakStats {
        streakStats(plan: plan) { _ in targets }
    }

    /// Each day against its own targets: a ride day's budget isn't a rest day's.
    static func streakStats(plan: Plan, targets: TargetBook) -> StreakStats {
        streakStats(plan: plan, on: targets.targets(on:))
    }

    private static func streakStats(plan: Plan, on targets: (Date) -> DailyTargets) -> StreakStats {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let byDate = Dictionary(plan.days.map { (cal.startOfDay(for: $0.date), $0) },
                                uniquingKeysWith: { a, _ in a })

        var known: [Date: Bool] = [:]
        func met(_ date: Date) -> Bool {
            if let answer = known[date] { return answer }
            let answer = byDate[date].map { dayCounts(day: $0, plan: plan, targets: targets(date)) } ?? false
            known[date] = answer
            return answer
        }

        // Started over, and chose to start the streak over too.
        let streakStart = max(plan.historyStart, plan.startHistory.streakSince ?? .distantPast)

        // Current streak: walk back from today; today only breaks the streak
        // once it's over (i.e., an unmet *past* day ends the walk).
        var streak = 0
        var cursor = today
        if met(cursor) { streak += 1 }
        while true {
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            if prev < streakStart { break }
            if met(prev) { streak += 1; cursor = prev } else { break }
        }

        // Consistency: met days / elapsed days (excluding today unless met)
        let start = plan.historyStart
        let elapsed = max(1, start.days(to: today) + 1)
        var metCount = 0
        var d = start
        while d <= today {
            if met(d) { metCount += 1 }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? today.addingTimeInterval(1)
        }
        return StreakStats(current: streak,
                           consistency: Double(metCount) / Double(elapsed),
                           daysTracked: plan.days.count)
    }

    // MARK: - Weekly insight

    static func weeklyInsight(plan: Plan, targets: TargetBook) -> WeeklyInsight {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekAgo = cal.date(byAdding: .day, value: -6, to: today)!
        let window = plan.days.filter { $0.date >= weekAgo && $0.date <= today }

        let loggedDays = window.filter { $0.totalCalories > 0 }
        let avgCal = loggedDays.isEmpty ? 0 : loggedDays.reduce(0) { $0 + $1.totalCalories } / loggedDays.count
        let daysMet = window.filter {
            dayMet(day: $0, plan: plan, targets: targets.targets(on: $0.date))
        }.count
        // The week's own budget: training days ask for more than rest days.
        let budgets = loggedDays.map { targets.targets(on: $0.date).calories }
        let budget = budgets.isEmpty ? targets.targets(on: today).calories : budgets.reduce(0, +) / budgets.count

        let trend = weightTrend(plan: plan)
        var delta: Double? = nil
        if let last = trend.last, let weekAgoPoint = trend.last(where: { $0.date <= weekAgo }) {
            delta = last.trend - weekAgoPoint.trend
        }

        let suggestion: String
        if loggedDays.count < 4 {
            suggestion = "Log food more often so the budget can adjust."
        } else if avgCal > budget {
            suggestion = "You averaged \(avgCal - budget) cal over budget. Try front-loading protein to stay full."
        } else if let d = delta, d > 0 {
            suggestion = "The trend ticked up, which is often water. Hold the plan for another week."
        } else if daysMet * 2 < window.count {
            // Calories fine, days still not closing: say so, rather than
            // "on track" beside a 0/7.
            suggestion = "Calories are in hand. The other goals are what's keeping days from closing."
        } else {
            suggestion = "On track this week."
        }

        return WeeklyInsight(avgCalories: avgCal,
                             calorieBudget: budget,
                             daysMet: daysMet,
                             daysApplicable: min(7, plan.historyStart.days(to: today) + 1),
                             trendDelta7d: delta,
                             suggestion: suggestion)
    }

    // MARK: - Training-day fueling

    /// Fueling plans for every session planned on `date`, sized to the user's
    /// current weight and sharpened by their sweat tests, the weather, and
    /// (when tracked) the cycle phase.
    ///
    /// Reads `plan.sessions(on:)`, so an imported TrainingPeaks plan overrides
    /// the standing weekly schedule rather than double-counting with it.
    static func fuelingPlans(plan: Plan,
                             on date: Date,
                             weather: WeatherContext? = nil,
                             cyclePhase: CyclePhase? = nil,
                             bodyweight: @autoclosure () -> Double? = nil) -> [FuelingPlan] {
        let sessions = plan.sessions(on: date)
        guard !sessions.isEmpty else { return [] }
        let weight = bodyweight() ?? plan.currentWeight
        return sessions.map {
            FuelingEngine.plan(for: $0,
                               bodyweightLbs: weight,
                               sweat: plan.sweatProfile(matching: $0.category, intensity: $0.intensity),
                               weather: plan.weatherAwareFueling ? weather : nil,
                               cyclePhase: cyclePhase)
        }
    }

    /// Estimated calories the day's planned training burns — the amount to
    /// add back to the budget on a training day.
    static func trainingBurn(plan: Plan, on date: Date) -> Int {
        trainedPlans(plan: plan, on: date).reduce(0) { $0 + $1.burnCalories }
    }

    /// Extra water the day's planned training calls for, from each session's
    /// fluid guidance (oz/hr × duration).
    static func trainingFluidOunces(plan: Plan, on date: Date) -> Int {
        trainedPlans(plan: plan, on: date).reduce(0) { $0 + $1.totalFluidOz }
    }

    /// What the budget counts, for the lines that say what it counted.
    private static func trainedPlans(plan: Plan, on date: Date) -> [FuelingPlan] {
        let weight = plan.currentWeight, weather = Calendar.current.isDateInToday(date) && plan.weatherAwareFueling ? todaysWeather() : nil
        return plan.trainedOn(date).map {
            FuelingEngine.plan(for: $0, bodyweightLbs: weight, sweat: plan.sweatProfile(matching: $0.category, intensity: $0.intensity), weather: weather)
        }
    }

    /// Targets for a specific day.
    ///
    /// Every mode starts from the same maintenance, with exercise left out,
    /// and adds the day's training. Weight loss takes its deficit off that.
    /// Athlete mode also periodizes carbs to the load, in `AthleteEngine`.
    /// A finished day answers with the targets it finished with.
    static func targets(profile: UserProfile,
                        plan: Plan,
                        on date: Date,
                        weather: WeatherContext? = nil,
                        cyclePhase: CyclePhase? = nil) -> DailyTargets {
        TargetBook(profile: profile, plan: plan).targets(on: date, weather: weather, cyclePhase: cyclePhase)
    }

    /// Athlete-mode day targets with the full picture attached.
    static func athleteTargets(profile: UserProfile,
                               plan: Plan,
                               on date: Date,
                               weather: WeatherContext? = nil,
                               cyclePhase: CyclePhase? = nil) -> AthleteTargets {
        TargetBook(profile: profile, plan: plan).athlete(on: date, weather: weather, cyclePhase: cyclePhase)
    }

    /// Today's conditions, supplied by the app. Every screen, the widgets and
    /// the Live Activity ask for targets; when only some of them remembered to
    /// pass the weather, a hot day had two different water goals.
    static var todaysWeather: () -> WeatherContext? = { nil }
}

/// One person's targets, for any day. Working out maintenance walks weeks of
/// history, so it's done once here and shared by however many days are asked for.
final class TargetBook {
    private let profile: UserProfile
    private let plan: Plan
    /// The budget as it was before exercise came out of the base.
    private let oldBudget: Bool
    /// Goals to try, in place of the plan's own.
    private let trial: PlanGoals?
    private lazy var base = CalorieEngine.targets(
        profile: profile, plan: plan,
        tdee: oldBudget || !plan.fuelTrainingDays ? CalorieEngine.averagedTDEE(profile: profile, plan: plan, weight: trial?.weight) : maintenance,
        goals: trial)
    private lazy var maintenance = CalorieEngine.maintenanceTDEE(profile: profile, plan: plan, weight: trial?.weight)
    /// Days from a new start that's been set up but hasn't come yet.
    private lazy var ahead: (from: Date, book: TargetBook)? = trial != nil ? nil : plan.startHistory.next.map {
        ($0.date, TargetBook(profile: profile, plan: plan, trial: $0.goals(for: plan, profile: profile)))
    }
    private lazy var goals = plan.macroGoals
    /// Finding it reads every day logged, so once per book, not per date.
    private lazy var weight = trial?.weight ?? plan.currentWeight
    private lazy var race = plan.activeRace(profile).map { (goal: $0, weeks: RaceEngine.weeks($0)) }
    private var known: [Date: DailyTargets] = [:]
    private lazy var finished: [Date: DayLog] = {
        let today = Calendar.current.startOfDay(for: Date())
        return Dictionary(plan.days.filter { $0.targetsData != nil && $0.date < today }.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
    }()

    /// The person's own goals for this day of the week, over what was worked out.
    private func personal(_ t: DailyTargets, on date: Date) -> DailyTargets {
        goals.applied(to: t, weekday: Calendar.current.component(.weekday, from: date),
                      floor: CalorieEngine.budgetFloor(profile.sex))
    }

    init(profile: UserProfile, plan: Plan, oldBudget: Bool = false, trial: PlanGoals? = nil) {
        self.trial = trial
        self.profile = profile
        self.plan = plan
        self.oldBudget = oldBudget
    }

    /// Everything trained on a date: an unplanned ride burns the same as a
    /// planned one.
    private func trained(on date: Date) -> [TrainingSession] {
        plan.trainedOn(date)
    }

    private func burn(on date: Date, weight: Double) -> Int {
        trained(on: date).reduce(0) { $0 + FuelingEngine.plan(for: $1, bodyweightLbs: weight).burnCalories }
    }

    /// A day's targets, to keep.
    func saved(for date: Date) -> SavedTargets {
        SavedTargets(targets(on: date, weather: nil, cyclePhase: nil), burn: burn(on: date, weight: weight), weight: weight,
                     countsTraining: profile.mode == .athlete ? plan.calorieBudgetOverride == nil : plan.fuelTrainingDays)
    }

    func targets(on date: Date) -> DailyTargets {
        if let answer = known[date] { return answer }
        let answer = targets(on: date, weather: nil, cyclePhase: nil)
        known[date] = answer
        return answer
    }

    func targets(on date: Date, weather: WeatherContext?, cyclePhase: CyclePhase?) -> DailyTargets {
        if let kept = finished[Calendar.current.startOfDay(for: date)]?.savedTargets {
            return kept.targets(burnNow: kept.countsTraining ? burn(on: date, weight: kept.weight) : 0)
        }
        if let ahead, date >= ahead.from { return ahead.book.targets(on: date, weather: weather, cyclePhase: cyclePhase) }
        if profile.mode == .athlete {
            let a = athlete(on: date, weather: weather, cyclePhase: cyclePhase)
            return DailyTargets(calories: a.calories,
                                proteinGrams: a.proteinGrams,
                                waterOunces: a.waterOunces,
                                carbGrams: a.carbGrams,
                                fatGrams: a.fatGrams,
                                trainingLoad: a.load,
                                netCarbs: a.netCarbs)
        }

        guard plan.fuelTrainingDays else { return personal(base, on: date) }
        let c = conditions(date, weather, cyclePhase)
        let plans = (oldBudget ? plan.sessions(on: date) : trained(on: date)).map {
            FuelingEngine.plan(for: $0, bodyweightLbs: weight, sweat: plan.sweatProfile(matching: $0.category, intensity: $0.intensity),
                               weather: plan.weatherAwareFueling ? c.weather : nil, cyclePhase: c.phase)
        }
        // The old estimate had the hour's resting calories in it too.
        let resting = !oldBudget ? 0 : plans.reduce(0.0) { $0 + ($1.burnIsMeasured ? 0 : max(30, weight * 0.45359237) * Double($1.minutes) / 60) }
        let bump = plans.reduce(0) { $0 + $1.burnCalories } + Int(resting.rounded())
        guard bump > 0 else { return personal(base, on: date) }
        return personal(DailyTargets(calories: base.calories + bump,
                                     proteinGrams: base.proteinGrams,
                                     waterOunces: base.waterOunces + plans.reduce(0) { $0 + $1.totalFluidOz }), on: date)
    }

    func athlete(on date: Date, weather: WeatherContext? = nil, cyclePhase: CyclePhase? = nil) -> AthleteTargets {
        if let ahead, date >= ahead.from { return ahead.book.athlete(on: date, weather: weather, cyclePhase: cyclePhase) }
        let c = conditions(date, weather, cyclePhase)
        let needs = race.flatMap { RaceFood.needs($0.goal, weeks: $0.weeks, on: date) }
        let a = AthleteEngine.targets(profile: profile, plan: plan, maintenanceTDEE: maintenance,
                                     sessions: trained(on: date),
                                     weather: c.weather, cyclePhase: c.phase, bodyweight: weight, race: needs, pace: trial?.pace)
        // A manual override wins over the calorie total only; carbs and fat
        // stay keyed to the day's training unless they've been set by hand.
        // Close to a race it can add food but not take any away.
        let budget = (trial ?? PlanGoals(plan)).budget.map { needs == nil ? $0 : max($0, a.calories) }
        let t = personal(DailyTargets(calories: budget ?? a.calories, proteinGrams: a.proteinGrams,
                                      waterOunces: a.waterOunces, carbGrams: a.carbGrams, fatGrams: a.fatGrams), on: date)
        return AthleteTargets(load: a.load, calories: t.calories, carbGrams: t.carbGrams ?? a.carbGrams,
                              proteinGrams: t.proteinGrams, fatGrams: t.fatGrams ?? a.fatGrams, waterOunces: t.waterOunces,
                              trainingBurn: a.trainingBurn, trainingMinutes: a.trainingMinutes, netCarbs: t.netCarbs)
    }

    private func conditions(_ date: Date, _ weather: WeatherContext?, _ phase: CyclePhase?) -> (weather: WeatherContext?, phase: CyclePhase?) {
        let isToday = Calendar.current.isDateInToday(date)
        return (weather ?? (isToday ? CalorieEngine.todaysWeather() : nil),
                phase ?? (profile.cycleTracking ? CycleEngine.status(entries: plan.cycles, on: date)?.phase : nil))
    }
}
