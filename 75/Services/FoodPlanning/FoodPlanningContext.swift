import Foundation
import SwiftData

/// The stable name of one meal occasion within a day.
///
/// A scheduled meal is "slot-<meal>"; it doesn't change when its time or
/// calories do. The engine's synthetic training slots get a key from their
/// role and meal ("preWorkout-morning_snack") rather than from a session id
/// or their sorted position, which can shift from one run to the next.
enum FoodOccurrence {
    static func key(for target: MealPlanEngine.MealTarget) -> String {
        target.isSynthetic ? "\(target.role.rawValue)-\(target.meal.rawValue)" : "slot-\(target.meal.rawValue)"
    }

    static func key(for meal: Meal) -> String { "slot-\(meal.rawValue)" }
}

/// One meal to plan, as a plain value. This — not a SwiftData model, and not
/// a DayLog — is what the planner and the AI see.
struct PlannedMealSlot: Hashable, Identifiable {
    var id: String { "\(Int(date.timeIntervalSince1970))-\(occurrenceKey)" }
    let date: Date
    let meal: Meal
    let occurrenceKey: String
    let label: String
    let minutesOfDay: Int
    /// "pre-workout" / "recovery" / nil.
    let role: String?
    let calories: Int
    let proteinGrams: Int
    let carbGrams: Int
    let fatGrams: Int
    /// For today, what's left of this meal after food already logged to it.
    let remainingCalories: Int
    let isWorkDay: Bool
    /// In the past and locked to what was eaten.
    let isPast: Bool
    let minutesBeforeSession: Int?

    var dayKey: Date { date }

    var brief: AIFoodEstimator.MealBrief {
        AIFoodEstimator.MealBrief(label: label, calories: calories, carbGrams: carbGrams,
                                  proteinGrams: proteinGrams, fatGrams: fatGrams,
                                  role: role, minutesBeforeSession: minutesBeforeSession)
    }
}

/// Collects the selected meal targets from Steady's own engines, so the
/// planner consumes their results rather than running a second calorie
/// calculator beside them.
///
/// Each meal's number is that meal's target — never the day's total spread
/// over whatever's being planned. Planning only lunches gets lunches' worth.
/// In-session fuel has already been taken out by the engine, so nothing here
/// adds it back, and the mode's own targets (no imported deficit outside
/// weight loss) come along unchanged.
enum FoodPlanningContextBuilder {
    /// The chooser uses the same meal and macros as Day Plan. Unlike batch
    /// planning, choosing today's lunch is not limited to work days.
    static func recommendationSlot(on date: Date, meal: Meal, plan: Plan, profile: UserProfile,
                                   now: Date = Date()) -> PlannedMealSlot? {
        let date = Calendar.current.startOfDay(for: date)
        guard let item = mealTargets(on: date, plan: plan, profile: profile, now: now)
            .first(where: { $0.target.meal == meal && !$0.target.skipped }) else { return nil }
        let t = item.target
        return PlannedMealSlot(date: date, meal: t.meal, occurrenceKey: FoodOccurrence.key(for: t),
                               label: t.label, minutesOfDay: t.minutesOfDay,
                               role: t.role == .normal ? nil : (t.role == .preWorkout ? "pre-workout" : "recovery"),
                               calories: t.calories, proteinGrams: t.proteinGrams,
                               carbGrams: t.carbGrams, fatGrams: t.fatGrams,
                               remainingCalories: max(0, t.calories - t.eatenCalories),
                               isWorkDay: plan.foodPlanning.isWorkDay(date), isPast: t.isLocked,
                               minutesBeforeSession: item.minutesBeforeSession)
    }

    static func slots(for dates: [Date], meals: Set<Meal>, plan: Plan, profile: UserProfile,
                      prefs: FoodPlanningPreferences, now: Date = Date(),
                      calendar: Calendar = .current) -> [PlannedMealSlot] {
        dates.flatMap { date -> [PlannedMealSlot] in
            let day = calendar.startOfDay(for: date)
            let targets = mealTargets(on: day, plan: plan, profile: profile, now: now)
            let isWork = prefs.isWorkDay(day, calendar: calendar)
            return targets
                .filter { meals.contains($0.target.meal) && !$0.target.skipped }
                .filter { !(($0.target.meal == .lunch) && prefs.lunchOnWorkDaysOnly && !isWork) }
                .map { item in
                    let t = item.target
                    return PlannedMealSlot(date: day, meal: t.meal, occurrenceKey: FoodOccurrence.key(for: t),
                                           label: t.label, minutesOfDay: t.minutesOfDay,
                                           role: t.role == .normal ? nil : (t.role == .preWorkout ? "pre-workout" : "recovery"),
                                           calories: t.calories, proteinGrams: t.proteinGrams,
                                           carbGrams: t.carbGrams, fatGrams: t.fatGrams,
                                           remainingCalories: max(0, t.calories - t.eatenCalories),
                                           isWorkDay: isWork, isPast: t.isLocked,
                                           minutesBeforeSession: item.minutesBeforeSession)
                }
        }
    }

    struct TargetWithLead {
        let target: MealPlanEngine.MealTarget
        let minutesBeforeSession: Int?
    }

    /// The engine's targets for one date. A future day that has no log yet
    /// is planned against a scratch DayLog that's never inserted, so
    /// previewing a week doesn't litter the store with empty days.
    static func mealTargets(on date: Date, plan: Plan, profile: UserProfile,
                            now: Date = Date()) -> [TargetWithLead] {
        let cal = Calendar.current
        let day = plan.days.first { cal.isDate($0.date, inSameDayAs: date) } ?? DayLog(date: date)
        let targets = CalorieEngine.targets(profile: profile, plan: plan, on: date)
        let dayPlan = MealPlanEngine.plan(for: date, day: day, plan: plan, profile: profile,
                                          targets: targets, now: now)
        return dayPlan.items.compactMap { item -> TargetWithLead? in
            guard case .meal(let target) = item else { return nil }
            let next = dayPlan.sessions.first { $0.minutesOfDay >= target.minutesOfDay }
            let lead = target.role == .preWorkout ? next.map { max(0, $0.minutesOfDay - target.minutesOfDay) } : nil
            return TargetWithLead(target: target, minutesBeforeSession: lead)
        }
    }

    /// The meal kinds someone actually eats, in schedule order.
    static func scheduledMeals(plan: Plan) -> [Meal] {
        plan.ensureMealSchedule().filter(\.enabled).sorted { $0.orderIndex < $1.orderIndex }.map(\.meal)
    }
}

/// How a recipe fits one meal: a portion of it, sized to the target.
///
/// Adapted from EatRight's PortionBalancer, which rescaled the *recipe* to an
/// average across every day it fed. Here the recipe never changes; each
/// assignment gets its own serving factor, so the same chili can be a bigger
/// bowl on a long training day than on a rest day.
enum PortionFit {
    /// Beyond this a portion stops being the same meal.
    static let range = 0.5...2.0
    static let step = 0.25

    static func servings(for target: Int, perServing calories: Int) -> Double {
        guard target > 0, calories > 0 else { return 1 }
        let raw = Double(target) / Double(calories)
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        return max(step, (clamped / step).rounded() * step)
    }

    enum Fit: Equatable {
        case good
        case under(Int)
        case over(Int)
        case lowProtein(Int)
    }

    /// Within ~15% of calories and not badly short on protein.
    static func fit(calories: Int, protein: Int, targetCalories: Int, targetProtein: Int) -> Fit {
        guard targetCalories > 0 else { return .good }
        let diff = calories - targetCalories
        let tolerance = max(60, Int(Double(targetCalories) * 0.15))
        if diff > tolerance { return .over(diff) }
        if -diff > tolerance { return .under(-diff) }
        if targetProtein > 0, Double(protein) < Double(targetProtein) * 0.7 {
            return .lowProtein(targetProtein - protein)
        }
        return .good
    }

    static func describe(_ fit: Fit) -> String? {
        switch fit {
        case .good: return nil
        case .under(let n): return "About \(n) cal under this meal's aim — add a side or a bigger portion."
        case .over(let n): return "About \(n) cal over this meal's aim — a smaller portion would fit."
        case .lowProtein(let n): return "About \(n) g short on protein for this meal."
        }
    }
}
