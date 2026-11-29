import Foundation

/// Rules for suggesting food, not for logging it. Water and condiments can
/// still be recorded normally; they cannot stand in for a meal recommendation.
enum FoodRecommendationPolicy {
    static let instruction = """
    Suggest actual, nourishing food appropriate to the meal. Never offer water, ice, \
    steam, plain tea or coffee, seasonings, or other negligible-calorie items as meals. \
    Lunch and dinner must be real dishes, not drinks or token bites. Nutrition must \
    describe the actual ingredients; never invent calories to meet a target.
    """

    // Product thresholds for useful recommendations, not dietary prescriptions.
    static func minimumCalories(for label: String) -> Int {
        let label = label.lowercased()
        if label.contains("snack") || label.contains("pre-workout") { return 50 }
        return ["breakfast", "lunch", "dinner"].contains(where: label.contains) ? 200 : 50
    }

    static func hasSmallBudget(_ calories: Int, label: String) -> Bool {
        calories < minimumCalories(for: label)
    }

    static func budgetNote(calories: Int, label: String) -> String? {
        guard hasSmallBudget(calories, label: label) else { return nil }
        let food = minimumCalories(for: label) == 200 ? "a light, nourishing meal" : "a small, nourishing snack"
        return "There’s little or no calorie budget left. These ideas are for \(food) and may go over your target."
    }

    static func fallbackPrompt(label: String) -> String {
        let main = minimumCalories(for: label) == 200
        return """
        The available target is too small for a useful food suggestion. For their \(label.lowercased()), \
        suggest \(main ? "a light but complete meal, around 300–400 calories" : "a small nourishing snack, around 150–250 calories"). \
        It is okay to exceed the remaining budget; explain that honestly. Do not try \
        to meet zero or near-zero calorie or macro targets, or suggest skipping food.
        """
    }

    static func accepts(name: String, calories: Int, label: String, ingredients: [String] = []) -> Bool {
        guard calories >= minimumCalories(for: label),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        // Inspect ingredients where available so falsely assigning 400 calories
        // to a glass of water doesn't bypass the numeric check. Do not reject
        // real recipes just because they also use water, salt, or ice.
        let contents = ingredients.isEmpty ? [name] : ingredients
        return contents.contains { !isNonMeal($0) }
    }

    private static func isNonMeal(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        let pattern = #"^(?:(?:[\d./]+|g|ml|oz|cups?|tbsp|tsp|of|plain|tap|filtered|sparkling|bottled|hot|cold|warm|steamed|frozen|zero[- ]calorie|unsweetened|black|fresh|ground|sea|table)\s+)*(?:water(?:\s+vapo[u]?r)?|ice(?:\s+cubes?)?|steam|air|tea|coffee|salt|pepper)(?:\s*\([^)]*\)|\s+to taste)?[.!]?$"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func accepts(_ recipe: DraftRecipe, label: String) -> Bool {
        let ingredients = recipe.ingredients.filter { $0.category != .spices }.map(\.name)
        return !ingredients.isEmpty && recipe.steps.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && accepts(name: recipe.name, calories: recipe.perPortion.calories, label: label, ingredients: ingredients)
            && recipe.perPortion.protein >= 0
    }
}
