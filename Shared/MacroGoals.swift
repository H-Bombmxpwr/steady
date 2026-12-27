import Foundation

/// Carb and fat goals someone set for themselves, and the days of the week
/// that differ. Stored as JSON on `Plan`; everything unset stays automatic.
struct MacroGoals: Codable, Equatable {
    struct Day: Codable, Equatable {
        /// Added to that day's usual budget rather than replacing it, so a
        /// budget learned from your weight keeps moving underneath.
        var calorieShift: Int?
        var protein: Int?
        var carbs: Int?
        var fat: Int?

        var isEmpty: Bool { (calorieShift ?? 0) == 0 && protein == nil && carbs == nil && fat == nil }
    }

    var carbs: Int?
    var fat: Int?
    /// Carbs less fiber, for a carb goal of your own.
    var netCarbs: Bool?
    /// By `Calendar` weekday, 1 = Sunday.
    var days: [Int: Day]?

    func day(_ weekday: Int) -> Day { days?[weekday] ?? Day() }

    mutating func set(_ day: Day, on weekday: Int) {
        var all = days ?? [:]
        all[weekday] = day.isEmpty ? nil : day
        days = all.isEmpty ? nil : all
    }

    var hasCarbGoal: Bool { carbs != nil || (days ?? [:]).values.contains { $0.carbs != nil } }

    /// What the daily shifts come to across the week, per day.
    var averageShift: Int {
        Int((Double((days ?? [:]).values.reduce(0) { $0 + ($1.calorieShift ?? 0) }) / 7).rounded())
    }

    /// `targets` with these goals laid over it. `weekday` nil means no day in
    /// particular: the usual goals only. A shift down stops at `floor`.
    func applied(to t: DailyTargets, weekday: Int?, floor: Int) -> DailyTargets {
        let day = weekday.map(self.day) ?? Day()
        let shift = day.calorieShift ?? 0
        let calories = shift < 0 ? max(min(t.calories, floor), t.calories + shift) : t.calories + shift
        let protein = day.protein ?? t.proteinGrams
        let myCarbs = day.carbs ?? carbs, myFat = day.fat ?? fat

        // With one of the two set, the other takes the calories that are left.
        let left = Double(calories - protein * 4)
        let restCarbs = myFat.map { max(0, Int(((left - Double($0) * 9) / 4).rounded())) }
        let restFat = myCarbs.map { max(0, Int(((left - Double($0) * 4) / 9).rounded())) }
        return DailyTargets(calories: calories, proteinGrams: protein, waterOunces: t.waterOunces,
                            carbGrams: myCarbs ?? restCarbs ?? t.carbGrams,
                            fatGrams: myFat ?? restFat ?? t.fatGrams,
                            trainingLoad: t.trainingLoad,
                            netCarbs: myCarbs != nil && netCarbs == true)
    }
}

extension Plan {
    var macroGoals: MacroGoals {
        get { macroGoalsData.flatMap { try? JSONDecoder().decode(MacroGoals.self, from: $0) } ?? MacroGoals() }
        set { macroGoalsData = newValue == MacroGoals() ? nil : try? JSONEncoder().encode(newValue) }
    }
}

extension NutritionFacts {
    var netCarbsGrams: Double { max(0, carbsGrams - fiberGrams) }
    /// The carbs a goal is counted in.
    func carbs(net: Bool) -> Double { net ? netCarbsGrams : carbsGrams }
}
