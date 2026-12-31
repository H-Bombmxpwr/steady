import Foundation
import SwiftData

/// Which meal of the day a food was logged under. Day totals always span
/// every meal; this only drives grouping and defaults.
enum Meal: String, CaseIterable, Identifiable, Codable {
    case breakfast
    case morningSnack = "morning_snack"
    case lunch
    case afternoonSnack = "afternoon_snack"
    case dinner
    case dessert

    var id: String { rawValue }

    var label: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .morningSnack: return "Morning Snack"
        case .lunch: return "Lunch"
        case .afternoonSnack: return "Afternoon Snack"
        case .dinner: return "Dinner"
        case .dessert: return "Dessert"
        }
    }

    var icon: String {
        switch self {
        case .breakfast: return "sunrise.fill"
        case .morningSnack: return "carrot.fill"
        case .lunch: return "sun.max.fill"
        case .afternoonSnack: return "leaf.fill"
        case .dinner: return "moon.stars.fill"
        case .dessert: return "birthday.cake.fill"
        }
    }

    /// Roughly when each meal happens, for deciding which bucket a slot the
    /// engine invented should log its food under.
    var typicalMinutesOfDay: Int {
        switch self {
        case .breakfast: return 7 * 60 + 30
        case .morningSnack: return 10 * 60
        case .lunch: return 12 * 60 + 30
        case .afternoonSnack: return 15 * 60 + 30
        case .dinner: return 18 * 60 + 30
        case .dessert: return 20 * 60 + 30
        }
    }

    /// Sensible default for "log food right now".
    static func suggested(at date: Date = Date()) -> Meal {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 12) * 60 + (comps.minute ?? 0)
        switch minutes {
        case ..<(10 * 60): return .breakfast
        case ..<(11 * 60 + 30): return .morningSnack
        case ..<(14 * 60 + 30): return .lunch
        case ..<(17 * 60): return .afternoonSnack
        case ..<(20 * 60 + 30): return .dinner
        default: return .dessert
        }
    }
}

/// Micronutrients + macro detail for one logged portion (grams / mg as
/// named). Everything defaults to 0 so pre-existing logs migrate cleanly
/// and manual entries just leave what they don't know.
struct NutritionFacts: Codable, Equatable {
    var carbsGrams: Double = 0
    var fatGrams: Double = 0
    var saturatedFatGrams: Double = 0
    var transFatGrams: Double = 0
    var cholesterolMg: Double = 0
    var sodiumMg: Double = 0
    var fiberGrams: Double = 0
    var sugarGrams: Double = 0
    var addedSugarGrams: Double = 0
    var potassiumMg: Double = 0
    var calciumMg: Double = 0
    var ironMg: Double = 0

    mutating func add(_ other: NutritionFacts) {
        carbsGrams += other.carbsGrams
        fatGrams += other.fatGrams
        saturatedFatGrams += other.saturatedFatGrams
        transFatGrams += other.transFatGrams
        cholesterolMg += other.cholesterolMg
        sodiumMg += other.sodiumMg
        fiberGrams += other.fiberGrams
        sugarGrams += other.sugarGrams
        addedSugarGrams += other.addedSugarGrams
        potassiumMg += other.potassiumMg
        calciumMg += other.calciumMg
        ironMg += other.ironMg
    }

    func scaled(by factor: Double) -> NutritionFacts {
        NutritionFacts(carbsGrams: carbsGrams * factor,
                       fatGrams: fatGrams * factor,
                       saturatedFatGrams: saturatedFatGrams * factor,
                       transFatGrams: transFatGrams * factor,
                       cholesterolMg: cholesterolMg * factor,
                       sodiumMg: sodiumMg * factor,
                       fiberGrams: fiberGrams * factor,
                       sugarGrams: sugarGrams * factor,
                       addedSugarGrams: addedSugarGrams * factor,
                       potassiumMg: potassiumMg * factor,
                       calciumMg: calciumMg * factor,
                       ironMg: ironMg * factor)
    }
}

@Model
final class DayLog {
    var date: Date
    var weight: Double?               // lb
    var waterOunces: Int
    /// The part of an ounce `waterOunces` can't hold, so 250 ml stays 250 ml.
    var waterExtra: Double = 0
    var caloriesEaten: Int            // manual quick-add, on top of logged foods
    var proteinGrams: Int             // manual quick-add, on top of logged foods
    var standardDrinks: Double = 0    // 1 std drink = 14 g alcohol (12 oz beer / 5 oz wine / 1.5 oz spirits)
    var takenSupplements: [String] = []
    var notes: String?

    // MARK: Day shape — how this particular day departs from the schedule.
    // All additive and defaulted: a day that never touched these plans
    // exactly the way the meal schedule says it should.

    /// When the day actually started, when it wasn't the usual time. Slots
    /// that fall before it drop out of the plan and their food is spread
    /// across what's left — the "I slept through half of it" case.
    var wakeHour: Int? = nil
    var wakeMinute: Int? = nil
    /// Meals deliberately skipped today (Meal.rawValue). Their share is
    /// reallocated across the meals still ahead.
    var skippedMealsRaw: [String] = []
    /// The meal being planned around — a dinner out, a long lunch. It takes a
    /// bigger share and everything else shrinks to pay for it.
    var bigMealRaw: String? = nil
    /// Sessions called off for today (`TrainingSession.skipKey`). A workout
    /// that isn't happening shouldn't be paying for carbs, and the day's
    /// budget has to come down with it.
    var skippedWorkoutsRaw: [String] = []
    /// Meals and sessions dragged to another time today: "meal:lunch=780",
    /// "session:<skipKey>=1020". Read through `movedTime`.
    var movedTimesRaw: [String] = []
    /// The targets this day finished with (`SavedTargets`), as JSON.
    var targetsData: Data? = nil

    /// Hours slept the night that ended today: typed in, and as Health or
    /// Intervals.icu had it, kept only while sleep is a daily goal.
    var sleepTyped: Double? = nil
    var sleepRecorded: Double? = nil
    /// The nightly goal that night was scored against.
    var sleepGoalThen: Double? = nil

    @Relationship(deleteRule: .cascade) var workouts: [WorkoutLog]
    @Relationship(deleteRule: .cascade) var foods: [FoodLog]
    @Relationship(deleteRule: .cascade) var photos: [PhotoEntry]

    init(date: Date) {
        self.date = Calendar.current.startOfDay(for: date)
        self.weight = nil
        self.waterOunces = 0
        self.caloriesEaten = 0
        self.proteinGrams = 0
        self.standardDrinks = 0
        self.takenSupplements = []
        self.notes = nil
        self.workouts = []
        self.foods = []
        self.photos = []
    }

    var workoutMinutes: Int { workouts.reduce(0) { $0 + $1.minutes } }

    /// ~98 kcal per standard drink (14 g ethanol × 7 kcal/g), counted so
    /// drinks don't silently escape the budget.
    var alcoholCalories: Int { Int((standardDrinks * 98).rounded()) }

    var foodCalories: Int { foods.reduce(0) { $0 + $1.calories } }
    var foodProtein: Int { foods.reduce(0) { $0 + $1.proteinGrams } }

    var totalCalories: Int { caloriesEaten + foodCalories + alcoholCalories }
    var totalProtein: Int { proteinGrams + foodProtein }

    /// Anything at all logged this day — what keeps a relaxed streak alive.
    var hasActivity: Bool {
        weight != nil || waterOunces > 0 || totalCalories > 0 || !foods.isEmpty
            || !workouts.isEmpty || !photos.isEmpty || !takenSupplements.isEmpty
            || standardDrinks > 0 || !(notes ?? "").isEmpty || sleepTyped != nil
    }

    /// Whole-day micronutrient totals across every meal's logged foods.
    var totalFacts: NutritionFacts {
        foods.reduce(into: NutritionFacts()) { $0.add($1.facts) }
    }

    func foods(for meal: Meal?) -> [FoodLog] {
        // In the order they were eaten, not the order they were typed in — a
        // meal logged late belongs where it happened.
        foods.filter { $0.meal == meal && $0.workoutKey == nil }.sorted { $0.occurredAt < $1.occurredAt }
    }

    func calories(for meal: Meal?) -> Int {
        foods(for: meal).reduce(0) { $0 + $1.calories }
    }

    func protein(for meal: Meal?) -> Int {
        foods(for: meal).reduce(0) { $0 + $1.proteinGrams }
    }

    func facts(for meal: Meal?) -> NutritionFacts {
        foods(for: meal).reduce(into: NutritionFacts()) { $0.add($1.facts) }
    }

    // MARK: Day shape

    /// Minutes past midnight the day started, when it was set.
    var wakeMinutesOfDay: Int? {
        guard let wakeHour else { return nil }
        return wakeHour * 60 + (wakeMinute ?? 0)
    }

    var skippedMeals: Set<Meal> {
        Set(skippedMealsRaw.compactMap(Meal.init(rawValue:)))
    }

    var bigMeal: Meal? {
        get { bigMealRaw.flatMap(Meal.init(rawValue:)) }
        set { bigMealRaw = newValue?.rawValue }
    }

    static func moveKey(_ meal: Meal) -> String { "meal:\(meal.rawValue)" }
    static func moveKey(session skipKey: String) -> String { "session:\(skipKey)" }

    /// Where a meal or session was dragged to, in minutes of the day.
    func movedTime(_ key: String) -> Int? {
        movedTimesRaw.last { $0.hasPrefix(key + "=") }.flatMap { Int($0.dropFirst(key.count + 1)) }
    }

    /// Move it for this day only; nil puts it back.
    func setMovedTime(_ key: String, to minutes: Int?) {
        movedTimesRaw.removeAll { $0.hasPrefix(key + "=") }
        if let minutes { movedTimesRaw.append("\(key)=\(min(max(minutes, 0), 23 * 60 + 45))") }
        try? modelContext?.save()
    }

    func isSkipped(_ meal: Meal) -> Bool { skippedMealsRaw.contains(meal.rawValue) }

    func isWorkoutSkipped(_ key: String) -> Bool { skippedWorkoutsRaw.contains(key) }

    /// Call a session off for today, or put it back. The day's calories,
    /// carbs, and the meals built on them all follow from this.
    func setWorkoutSkipped(_ key: String, _ skipped: Bool) {
        if skipped {
            guard !skippedWorkoutsRaw.contains(key) else { return }
            skippedWorkoutsRaw.append(key)
        } else {
            skippedWorkoutsRaw.removeAll { $0 == key }
        }
        try? modelContext?.save()
        WidgetSnapshot.refreshTotals(from: self)
    }

    /// Mark a meal skipped (or un-skip it) and save — the reallocation itself
    /// falls out of the plan being recomputed from this.
    func setSkipped(_ meal: Meal, _ skipped: Bool) {
        if skipped {
            guard !skippedMealsRaw.contains(meal.rawValue) else { return }
            skippedMealsRaw.append(meal.rawValue)
            // A skipped meal can't also be the one you're planning around.
            if bigMealRaw == meal.rawValue { bigMealRaw = nil }
        } else {
            skippedMealsRaw.removeAll { $0 == meal.rawValue }
        }
        try? modelContext?.save()
    }

    func setBigMeal(_ meal: Meal?) {
        bigMealRaw = meal?.rawValue
        if let meal { skippedMealsRaw.removeAll { $0 == meal.rawValue } }
        try? modelContext?.save()
    }

    func setWake(hour: Int?, minute: Int?) {
        wakeHour = hour
        wakeMinute = minute
        try? modelContext?.save()
    }

    /// Back to the standard shape — nothing skipped, no big meal, normal start.
    func resetDayShape() {
        wakeHour = nil
        wakeMinute = nil
        skippedMealsRaw = []
        bigMealRaw = nil
        skippedWorkoutsRaw = []
        movedTimesRaw = []
        try? modelContext?.save()
    }

    var hasDayShapeChanges: Bool {
        wakeHour != nil || !skippedMealsRaw.isEmpty || bigMealRaw != nil
            || !skippedWorkoutsRaw.isEmpty || !movedTimesRaw.isEmpty
    }

    // MARK: Food mutations — the only way food should be added or removed.
    // Each one updates the relationship array (so views refresh immediately)
    // AND saves right away (so nothing depends on an onDisappear that may
    // never run). Deleting only via `context.delete` leaves the tombstoned
    // object in `foods` until some later save — that was the "delete never
    // works until I relaunch" bug.

    /// `at` is when the food was actually eaten, when that isn't now.
    ///
    /// Back-filling a past day gets the same treatment automatically: a log
    /// created today but hanging off last Tuesday has a `createdAt` from the
    /// wrong day entirely, and nothing downstream can read a sensible clock
    /// time out of that, so it lands at the meal's usual hour on its own day.
    /// Told about each food logged, so the app can offer to take it back.
    static var onFoodAdded: ((DayLog, FoodLog) -> Void)?

    func addFood(_ log: FoodLog, meal: Meal?, at time: Date? = nil) {
        if let meal { log.meal = meal }
        if let time {
            log.setEatenTime(time, onDayOf: date)
        } else if !Calendar.current.isDate(date, inSameDayAs: Date()) {
            let typical = (log.meal ?? .lunch).typicalMinutesOfDay
            log.eatenAt = Calendar.current.date(bySettingHour: typical / 60,
                                                minute: typical % 60,
                                                second: 0,
                                                of: Calendar.current.startOfDay(for: date))
            log.timeIsDefault = true
        }
        foods.append(log)
        try? modelContext?.save()
        WidgetSnapshot.refreshTotals(from: self)
        Self.onFoodAdded?(self, log)
    }

    /// Several foods at once, committed by the caller in one save — the path
    /// for logging a multi-item recipe as a single operation. Same date and
    /// meal semantics as `addFood`; nothing here saves, so a failure can roll
    /// the whole thing back rather than leave half a meal logged.
    func appendFoods(_ logs: [FoodLog], meal: Meal?, at time: Date? = nil) {
        for (offset, log) in logs.enumerated() {
            if let meal { log.meal = meal }
            let cal = Calendar.current
            if let time {
                log.setEatenTime(cal.date(byAdding: .minute, value: offset, to: time) ?? time, onDayOf: date)
            } else if !cal.isDate(date, inSameDayAs: Date()) {
                let typical = (log.meal ?? .lunch).typicalMinutesOfDay + offset
                log.eatenAt = cal.date(bySettingHour: typical / 60, minute: typical % 60,
                                       second: 0, of: cal.startOfDay(for: date))
                log.timeIsDefault = true
            }
            foods.append(log)
        }
    }

    /// Detach foods without saving, for the same transactional callers.
    func detachFoods(_ logs: [FoodLog]) {
        let ids = Set(logs.map(\.persistentModelID))
        foods.removeAll { ids.contains($0.persistentModelID) }
        logs.forEach { $0.modelContext?.delete($0) }
    }

    /// Move everything logged under one meal to a clock time — the "I logged
    /// lunch at three, it was one" correction in a single gesture. The spread
    /// within the meal is kept: items stay in order, a minute apart.
    func setMealTime(_ meal: Meal?, to time: Date) {
        let cal = Calendar.current
        for (offset, food) in foods(for: meal).enumerated() {
            let shifted = cal.date(byAdding: .minute, value: offset, to: time) ?? time
            food.setEatenTime(shifted, onDayOf: date)
        }
        try? modelContext?.save()
    }

    func removeFood(_ log: FoodLog) {
        foods.removeAll { $0.persistentModelID == log.persistentModelID }
        log.modelContext?.delete(log)
        try? modelContext?.save()
        WidgetSnapshot.refreshTotals(from: self)
    }

    /// Deletes everything logged under one meal (nil = the "Other" group).
    func removeMeal(_ meal: Meal?) {
        let doomed = foods(for: meal)
        let doomedIDs = Set(doomed.map(\.persistentModelID))
        foods.removeAll { doomedIDs.contains($0.persistentModelID) }
        doomed.forEach { $0.modelContext?.delete($0) }
        try? modelContext?.save()
        WidgetSnapshot.refreshTotals(from: self)
    }
}

/// What a watch measured during a workout, as far as Health passed it on.
struct RecordedStats: Hashable {
    var calories: Int?
    var miles: Double?
    var heartRate: Int?

    /// "5.2 mi · 148 bpm avg"; nil when there's neither.
    var distanceAndHeartRate: String? {
        var parts: [String] = []
        if let miles, miles > 0 { parts.append(Units.distance(miles)) }
        if let heartRate, heartRate > 0 { parts.append("\(heartRate) bpm avg") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

@Model
final class WorkoutLog {
    var name: String
    var minutes: Int
    var outdoor: Bool
    var categoryRaw: String = WorkoutCategory.other.rawValue
    /// How hard it was. Defaulted for logs that predate the field — moderate
    /// is the honest midpoint, and it's what the fueling math assumed anyway.
    var intensityRaw: String = WorkoutIntensity.moderate.rawValue
    /// When it started, so a performed workout sits on the day's timeline in
    /// the right place rather than wherever it happened to get logged. Nil on
    /// older logs; `createdAt` stands in for those.
    var startHour: Int? = nil
    var startMinute: Int? = nil
    var createdAt: Date
    /// HealthKit workout UUID when this log was imported from Health
    /// (Apple Watch, Garmin…) — the dedupe key so re-imports are no-ops.
    var healthKitID: String? = nil
    /// Set when this log came from checking off a scheduled session (its
    /// `TrainingSession.skipKey`), so unchecking removes exactly this one.
    var scheduledKey: String? = nil
    /// What the watch measured, for logs that came from Health.
    var recordedCalories: Int? = nil
    var recordedMiles: Double? = nil
    var recordedHeartRate: Int? = nil
    /// How it felt, 1 to 10, and a line about it. A coach on Steady sees
    /// these for the sessions they set.
    var effort: Int? = nil
    var effortNote: String? = nil
    @Relationship(deleteRule: .cascade) var sets: [SetLog] = []

    init(name: String, minutes: Int, outdoor: Bool = false,
         category: WorkoutCategory = .other,
         intensity: WorkoutIntensity = .moderate,
         startHour: Int? = nil, startMinute: Int? = nil) {
        self.name = name
        self.minutes = minutes
        self.outdoor = outdoor
        self.categoryRaw = category.rawValue
        self.intensityRaw = intensity.rawValue
        self.startHour = startHour
        self.startMinute = startMinute
        self.createdAt = Date()
        self.sets = []
    }

    var category: WorkoutCategory {
        get { WorkoutCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var intensity: WorkoutIntensity {
        get { WorkoutIntensity(rawValue: intensityRaw) ?? .moderate }
        set { intensityRaw = newValue.rawValue }
    }

    /// Where this lands on the day's timeline: the start time when it was
    /// entered, otherwise the moment it was logged.
    var minutesOfDay: Int {
        if let startHour { return startHour * 60 + (startMinute ?? 0) }
        let c = Calendar.current.dateComponents([.hour, .minute], from: createdAt)
        return (c.hour ?? 12) * 60 + (c.minute ?? 0)
    }

    /// "52 min · outdoors · 480 cal · 5.2 mi · 148 bpm avg"
    var summary: String {
        var parts = ["\(minutes) min"]
        if outdoor { parts.append("outdoors") }
        if let recordedCalories { parts.append("\(recordedCalories) cal") }
        if let stats = recorded?.distanceAndHeartRate { parts.append(stats) }
        return parts.joined(separator: " · ")
    }

    /// Nil unless a device recorded this.
    var recorded: RecordedStats? {
        guard healthKitID != nil else { return nil }
        return RecordedStats(calories: recordedCalories, miles: recordedMiles, heartRate: recordedHeartRate)
    }

    /// Take on what a device measured, keeping anything it didn't. Returns
    /// whether that changed anything.
    @discardableResult
    func fill(from stats: RecordedStats) -> Bool {
        let before = recorded
        recordedCalories = recordedCalories ?? stats.calories
        recordedMiles = recordedMiles ?? stats.miles
        recordedHeartRate = recordedHeartRate ?? stats.heartRate
        return recorded != before
    }

    var timeString: String {
        let comps = DateComponents(hour: minutesOfDay / 60, minute: minutesOfDay % 60)
        let date = Calendar.current.date(from: comps) ?? createdAt
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// One performed set — the strength log behind progressive-overload history.
@Model
final class SetLog {
    var exerciseName: String
    var setIndex: Int = 0
    var reps: Int = 0
    var weightLbs: Double?
    var createdAt: Date = Date()
    /// `SetType` raw value; nil is a normal working set (and every set
    /// logged before set types existed).
    var setType: String? = nil
    /// Shared by the exercises done back to back with this one.
    var superset: String? = nil

    init(exerciseName: String, setIndex: Int = 0, reps: Int = 0, weightLbs: Double? = nil,
         type: SetType = .normal) {
        self.exerciseName = exerciseName
        self.setIndex = setIndex
        self.reps = reps
        self.weightLbs = weightLbs
        self.createdAt = Date()
        self.setType = type.stored
    }
}

@Model
final class FoodLog {
    var name: String
    var calories: Int
    var proteinGrams: Int
    var grams: Double?                // portion size when known
    var source: String                // "off" | "barcode" | "custom" | "ai"
    var density: String? = nil        // calorie density: "green" | "orange" | "red"
    var mealRaw: String = ""          // Meal.rawValue; "" on logs predating meals
    var favorite: Bool = false        // pinned to Quick Log in Add Food
    var createdAt: Date
    /// When the food was actually eaten, when that isn't when it got logged.
    ///
    /// Logging is always behind eating — you finish lunch, you log it at two.
    /// Everything downstream reads a clock time out of the log (the plan moves
    /// a meal to when it was eaten, the eating window is measured between the
    /// first and last food), so a log stamped two hours late moved the meal
    /// two hours late and pushed the rest of the day along with it. Nil means
    /// "when it was logged"; setting this corrects it without touching
    /// `createdAt`, which is still the audit trail.
    var eatenAt: Date? = nil
    /// True when that time is the meal's planned one, filled in because
    /// nobody said. It's no evidence of when someone really eats.
    var timeIsDefault: Bool = false
    /// The meal-planning operation that logged this, when it came from a
    /// planned meal. Links the log to the portion it consumed so a retry
    /// can't log twice and Undo can put the portion back.
    var planningOpID: String? = nil
    /// The session this was taken during (`TrainingSession.skipKey`), for
    /// workout fuel. Such a food belongs to no meal.
    var workoutKey: String? = nil
    /// True when the source only knew macros — micronutrients below are
    /// "not provided", not measured zeros.
    var partialNutrition: Bool = false

    // Micronutrients for this portion (all 0 when the source didn't know).
    var carbsGrams: Double = 0
    var fatGrams: Double = 0
    var saturatedFatGrams: Double = 0
    var transFatGrams: Double = 0
    var cholesterolMg: Double = 0
    var sodiumMg: Double = 0
    var fiberGrams: Double = 0
    var sugarGrams: Double = 0
    var addedSugarGrams: Double = 0
    var potassiumMg: Double = 0
    var calciumMg: Double = 0
    var ironMg: Double = 0

    init(name: String, calories: Int, proteinGrams: Int, grams: Double? = nil,
         source: String = "custom", density: String? = nil,
         meal: Meal? = nil, facts: NutritionFacts = NutritionFacts()) {
        self.name = name
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.grams = grams
        self.source = source
        self.density = density
        self.mealRaw = meal?.rawValue ?? ""
        self.createdAt = Date()
        self.facts = facts
    }

    var meal: Meal? {
        get { Meal(rawValue: mealRaw) }
        set {
            mealRaw = newValue?.rawValue ?? ""
            if newValue != nil { workoutKey = nil }
        }
    }

    /// When this food counts as eaten — the corrected time when there is one,
    /// otherwise the moment it was logged. Everything that cares about *when*
    /// food went in should read this rather than `createdAt`.
    var occurredAt: Date { eatenAt ?? createdAt }

    /// True when the time was corrected by hand, so the UI can say so.
    var timeWasAdjusted: Bool { eatenAt != nil }

    var minutesOfDay: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: occurredAt)
        return (c.hour ?? 12) * 60 + (c.minute ?? 0)
    }

    var timeString: String {
        occurredAt.formatted(date: .omitted, time: .shortened)
    }

    /// Move this food to a clock time, keeping it on the day it belongs to.
    /// The picker hands over a full date; only its hour and minute matter,
    /// because the day is decided by which `DayLog` the food hangs off.
    func setEatenTime(_ time: Date, onDayOf day: Date) {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute], from: time)
        eatenAt = cal.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0,
                           second: 0, of: cal.startOfDay(for: day))
        timeIsDefault = false
    }

    var facts: NutritionFacts {
        get {
            NutritionFacts(carbsGrams: carbsGrams,
                           fatGrams: fatGrams,
                           saturatedFatGrams: saturatedFatGrams,
                           transFatGrams: transFatGrams,
                           cholesterolMg: cholesterolMg,
                           sodiumMg: sodiumMg,
                           fiberGrams: fiberGrams,
                           sugarGrams: sugarGrams,
                           addedSugarGrams: addedSugarGrams,
                           potassiumMg: potassiumMg,
                           calciumMg: calciumMg,
                           ironMg: ironMg)
        }
        set {
            carbsGrams = newValue.carbsGrams
            fatGrams = newValue.fatGrams
            saturatedFatGrams = newValue.saturatedFatGrams
            transFatGrams = newValue.transFatGrams
            cholesterolMg = newValue.cholesterolMg
            sodiumMg = newValue.sodiumMg
            fiberGrams = newValue.fiberGrams
            sugarGrams = newValue.sugarGrams
            addedSugarGrams = newValue.addedSugarGrams
            potassiumMg = newValue.potassiumMg
            calciumMg = newValue.calciumMg
            ironMg = newValue.ironMg
        }
    }
}

@Model
final class PhotoEntry {
    var filename: String
    var createdAt: Date

    init(filename: String) {
        self.filename = filename
        self.createdAt = Date()
    }
}

// MARK: - Checking off a scheduled workout

extension DayLog {
    /// Checked off from the Day screen (rather than logged in full).
    func isCheckedOff(_ session: TrainingSession) -> Bool {
        workouts.contains { $0.scheduledKey == session.skipKey }
    }

    /// Check a scheduled session off as done — a log with its name, length,
    /// and time, which is what the goal, the Day Plan, and the calorie burn
    /// all read — or take that check back off.
    func setCheckedOff(_ session: TrainingSession, _ done: Bool) {
        if done {
            guard !isCheckedOff(session) else { return }
            let log = WorkoutLog(name: session.name, minutes: session.minutes,
                                 category: session.category, intensity: session.intensity,
                                 startHour: session.hour, startMinute: session.minute)
            log.scheduledKey = session.skipKey
            workouts.append(log)
            setWorkoutSkipped(session.skipKey, false)
        } else {
            let mine = workouts.filter { $0.scheduledKey == session.skipKey }
            workouts.removeAll { $0.scheduledKey == session.skipKey }
            mine.forEach { modelContext?.delete($0) }
        }
    }
}

extension DayLog {
    /// Everything drunk, in ounces.
    var water: Double { Double(waterOunces) + waterExtra }

    /// Less than nothing takes some back.
    func addWater(_ ounces: Double) {
        let total = max(0, water + ounces)
        // Eight 250 ml glasses are 67.628 oz however they were added up.
        waterOunces = Int((total + 0.0001).rounded(.down))
        let rest = total - Double(waterOunces)
        waterExtra = rest < 0.001 ? 0 : rest
    }
}

extension Plan {
    /// One glass or bottle, in ounces.
    var waterStep: Double {
        get { max(1, Double(waterStepOunces) + waterStepExtra) }
        set {
            let new = max(1, min(newValue, 256))
            waterStepOunces = Int((new + 0.0001).rounded(.down))
            waterStepExtra = max(0, new - Double(waterStepOunces))
        }
    }
}
