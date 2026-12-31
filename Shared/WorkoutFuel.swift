import Foundation

// Gels, chews and drinks taken during a workout. An ordinary food log, so it
// counts in the day's calories, carbs and sodium, but tied to a session
// instead of a meal.

extension DayLog {
    /// Everything taken during a workout today, in order.
    var workoutFuel: [FoodLog] {
        foods.filter { $0.workoutKey != nil }
            .sorted { ($0.occurredAt, $0.createdAt) < ($1.occurredAt, $1.createdAt) }
    }

    /// What was taken during `session`, one of the day's `sessions`.
    ///
    /// A session's key can change after the fact: a weekly slot is moved, or a
    /// logged workout gets a new time. Fuel whose session can't be found goes
    /// to the one closest to when it was taken.
    func fuel(for session: TrainingSession, among sessions: [TrainingSession]) -> [FoodLog] {
        let keys = Set(sessions.map(\.skipKey))
        return workoutFuel.filter { food in
            guard let key = food.workoutKey, !keys.contains(key) else { return food.workoutKey == session.skipKey }
            return sessions.min { $0.minutesAway(from: food.minutesOfDay) < $1.minutesAway(from: food.minutesOfDay) }?.skipKey == session.skipKey
        }
    }

    /// Logs something taken during `session`.
    func addFuel(_ log: FoodLog, for session: TrainingSession, now: Date = Date()) {
        log.meal = nil
        log.workoutKey = session.skipKey
        addFood(log, meal: nil, at: fuelTime(for: session, now: now))
    }

    /// Now, while the workout is ahead or under way. Afterwards, halfway
    /// through it.
    func fuelTime(for session: TrainingSession, now: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: session.hour, minute: session.minute, second: 0, of: date) ?? date
        if calendar.isDate(date, inSameDayAs: now), now <= start.addingTimeInterval(Double(session.minutes) * 60) { return now }
        return start.addingTimeInterval(Double(session.minutes) * 30)
    }
}

extension Plan {
    /// The day's sessions, planned or only logged.
    func trainedSessions(on date: Date) -> [TrainingSession] {
        allSessions(on: date) + bonusWorkouts(on: date).map { TrainingSession($0) }
    }
}

private extension TrainingSession {
    /// Zero while it's going on.
    func minutesAway(from minute: Int) -> Int {
        let start = hour * 60 + self.minute, end = start + minutes
        return minute < start ? start - minute : max(0, minute - end)
    }
}

/// What a session's fuel adds up to.
struct FuelTaken {
    let carbs: Int
    let sodium: Int
    let calories: Int

    init(_ foods: [FoodLog]) {
        carbs = Int(foods.reduce(0) { $0 + $1.carbsGrams }.rounded())
        sodium = Int(foods.reduce(0) { $0 + $1.sodiumMg }.rounded())
        calories = foods.reduce(0) { $0 + $1.calories }
    }

    /// "45 of 90 g carbs", or "45 g carbs" when the session has no target.
    func line(target: Int) -> String {
        target > 0 ? "\(carbs) of \(target) g carbs" : "\(carbs) g carbs"
    }
}

extension FoodLog {
    /// One serving of a fuel, from its label. Without calories, they're worked
    /// out from the carbs, which is nearly all there is in one.
    static func fuel(name: String, carbs: Double?, sodium: Double?, calories: Double?) -> FoodLog {
        func within(_ x: Double?, _ most: Double) -> Double { min(most, max(0, x ?? 0)) }
        var facts = NutritionFacts()
        facts.carbsGrams = within(carbs, 1_000)
        facts.sodiumMg = within(sodium, 20_000)
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return FoodLog(name: clean.isEmpty ? "Workout fuel" : clean, calories: Int(within(calories ?? facts.carbsGrams * 4, 10_000).rounded()),
                       proteinGrams: 0, facts: facts)
    }
}

/// The one-tap fuels. Typical label values for one serving; what someone
/// changes them to is what the button logs next time.
enum QuickFuel: String, CaseIterable, Identifiable {
    case gel = "Gel", chews = "Chews", drink = "Drink mix"
    var id: String { rawValue }

    private var typical: (calories: Int, carbs: Double, sugar: Double, sodium: Double, grams: Double) {
        switch self {
        case .gel: (100, 25, 10, 60, 32)
        case .chews: (100, 24, 13, 70, 30)
        case .drink: (80, 21, 19, 380, 22)
        }
    }

    func log(like earlier: [FoodLog]) -> FoodLog {
        if let last = earlier.first(where: { $0.name == rawValue }) { return last.duplicate(keepingIdentity: false) }
        let t = typical
        var facts = NutritionFacts()
        facts.carbsGrams = t.carbs
        facts.sugarGrams = t.sugar
        facts.addedSugarGrams = t.sugar
        facts.sodiumMg = t.sodium
        return FoodLog(name: rawValue, calories: t.calories, proteinGrams: 0, grams: t.grams, facts: facts)
    }
}
