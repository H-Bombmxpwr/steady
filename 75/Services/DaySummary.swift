import Foundation

/// The whole day's numbers behind the Calories / Protein summary: where the
/// calories came from, the three macros against their targets, and the
/// rest of the panel.
struct DaySummary: Equatable {
    struct Macro: Equatable {
        let name: String
        let grams: Double
        let target: Double
        let kcalPerGram: Double

        var kcal: Double { grams * kcalPerGram }
        /// 0…1 toward the target (can pass 1).
        var progress: Double { target > 0 ? grams / target : 0 }
    }

    let goal: Int
    let food: Int
    let alcohol: Int
    let quickAdd: Int
    let protein: Macro
    let carbs: Macro
    let fat: Macro
    let facts: NutritionFacts

    var eaten: Int { food + alcohol + quickAdd }
    /// Negative when over.
    var left: Int { goal - eaten }

    /// Share of macro calories, so the three add up to 100%.
    func percentOfCalories(_ macro: Macro) -> Int {
        let total = protein.kcal + carbs.kcal + fat.kcal
        guard total > 0 else { return 0 }
        return Int((macro.kcal / total * 100).rounded())
    }

    init(goal: Int, food: Int, alcohol: Int, quickAdd: Int,
         proteinGrams: Double, facts: NutritionFacts,
         proteinTarget: Int, carbTarget: Int? = nil, fatTarget: Int? = nil, netCarbs: Bool = false) {
        self.goal = goal
        self.food = food
        self.alcohol = alcohol
        self.quickAdd = quickAdd
        self.facts = facts
        let split = Self.macroTargets(calories: goal, protein: proteinTarget, carbs: carbTarget, fat: fatTarget)
        protein = Macro(name: "Protein", grams: proteinGrams, target: Double(proteinTarget), kcalPerGram: 4)
        carbs = Macro(name: netCarbs ? "Net carbs" : "Carbs", grams: facts.carbs(net: netCarbs), target: split.carbs, kcalPerGram: 4)
        fat = Macro(name: "Fat", grams: facts.fatGrams, target: split.fat, kcalPerGram: 9)
    }

    init(day: DayLog, targets: DailyTargets) {
        self.init(goal: targets.calories, food: day.foodCalories, alcohol: day.alcoholCalories,
                  quickAdd: day.caloriesEaten, proteinGrams: Double(day.totalProtein),
                  facts: day.totalFacts, proteinTarget: targets.proteinGrams,
                  carbTarget: targets.carbGrams, fatTarget: targets.fatGrams, netCarbs: targets.netCarbs)
    }

    /// Carb and fat targets: the plan's when it has them (athlete
    /// mode, or goals of your own),
    /// otherwise the usual split — 30% of calories from fat, carbs filling
    /// what protein and fat leave.
    static func macroTargets(calories: Int, protein: Int, carbs: Int?, fat: Int?) -> (carbs: Double, fat: Double) {
        let f = fat.map(Double.init) ?? Double(calories) * 0.30 / 9
        let c = carbs.map(Double.init)
            ?? max(0, (Double(calories) - Double(protein) * 4 - f * 9) / 4)
        return (c, f)
    }
}
