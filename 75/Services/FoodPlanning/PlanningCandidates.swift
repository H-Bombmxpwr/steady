import Foundation

/// What your ratings add up to. Plans lean toward what you loved, and dishes
/// you've said no to are removed before the AI ever sees them.
///
/// Taste is kept apart from exclusions: "not again" for one dish is about
/// that dish, not a ban on every ingredient in it.
struct TasteProfile {
    let ratings: [RecipeRating]
    var rejectedIdeas: [String] = []

    private func named(_ verdict: Verdict) -> [RecipeRating] { ratings.filter { $0.verdict == verdict } }
    var loved: [RecipeRating] { named(.loved) }
    var rejected: [RecipeRating] { named(.notAgain) }

    func rating(uid: String?, name: String) -> RecipeRating? {
        if let uid, let byID = ratings.last(where: { $0.recipeUID == uid }) { return byID }
        return ratings.last { Self.same($0.recipeName, name) }
    }

    func rejects(_ title: String, uid: String? = nil) -> Bool {
        if let uid, rejected.contains(where: { $0.recipeUID == uid }) { return true }
        return rejected.contains { Self.same($0.recipeName, title) }
            || hides(title)
    }

    /// "Not for me" was said about this dish by name, so "Chili" hides Chili
    /// and not every chili. A rating after cooking is broader: see `same`.
    func hides(_ title: String) -> Bool {
        let name = Self.normalized(title)
        return !name.isEmpty && rejectedIdeas.contains { Self.normalized($0) == name }
    }

    static func normalized(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// "Turkey Chili" and "Healthy Turkey Chili" are the same dish.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = simplify(a), y = simplify(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }

    private static func simplify(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)
    }

    var summary: String? {
        var parts: [String] = []
        if !loved.isEmpty { parts.append("More like \(loved.suffix(2).map(\.recipeName).joined(separator: ", "))") }
        if !rejected.isEmpty { parts.append("avoiding \(rejected.suffix(2).map(\.recipeName).joined(separator: ", "))") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    var promptText: String {
        func describe(_ rating: RecipeRating) -> String {
            var line = "- \(rating.recipeName)"
            if !rating.ingredients.isEmpty { line += " (\(rating.ingredients.prefix(6).joined(separator: ", ")))" }
            if !rating.reasons.isEmpty { line += ". Why: \(rating.reasons.joined(separator: ", "))" }
            if let note = rating.note, !note.isEmpty { line += ". They said: \(note)" }
            return line
        }
        var parts: [String] = []
        if !loved.isEmpty {
            parts.append("They made and loved these. Lean toward similar flavors, and repeat them when it fits:\n"
                         + loved.suffix(10).map(describe).joined(separator: "\n"))
        }
        if !rejected.isEmpty {
            parts.append("They made these and don't want them again. Never use these dishes; take any reasons into account:\n"
                         + rejected.suffix(10).map(describe).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n")
    }
}

/// What someone typed before generating: "all chicken", "eggs for breakfast".
struct SeedRequest {
    let text: String

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var lower: String { text.lowercased() }
    private var isMeatFree: Bool { lower.contains("vegetarian") || lower.contains("vegan") || lower.contains("meatless") }

    var kinds: [ProteinKind] {
        ProteinKind.allCases.filter { $0 != .other && $0.isMentioned(in: text) }
    }

    /// Real catalog recipes matching the request go first.
    func ranked(_ ideas: [RecipeIdea]) -> [RecipeIdea] {
        guard !kinds.isEmpty, !isMeatFree else { return ideas }
        let matching = ideas.filter { kinds.contains(ProteinKind.of(title: $0.title, ingredients: $0.ingredients ?? [])) }
        return matching + ideas.filter { idea in !matching.contains { $0.id == idea.id } }
    }

    /// Checks a finished draft, so a request that was ignored gets flagged.
    func issues(recipes: [(name: String, ingredients: [String])]) -> [String] {
        guard !isEmpty, !isMeatFree, !kinds.isEmpty else { return [] }
        return recipes.compactMap { recipe in
            let found = kinds.contains { kind in
                kind.isMentioned(in: recipe.name) || recipe.ingredients.contains { kind.isMentioned(in: $0) }
            }
            return found ? nil : "You asked for “\(text)”, but “\(recipe.name)” doesn't have \(kinds.map { $0.label.lowercased() }.joined(separator: " or "))."
        }
    }

    static func suggestions(for meal: Meal?) -> [String] {
        switch meal {
        case .breakfast: return ["Eggs", "Oats", "Greek yogurt", "Savory", "Grab and go"]
        case .lunch: return ["All chicken", "Turkey", "Salads and bowls", "Good cold", "Wraps"]
        case .dinner: return ["All chicken", "Beef", "Fish", "Crock pot", "Comfort food", "Vegetarian"]
        case .morningSnack, .afternoonSnack, .dessert: return ["Sweet", "Crunchy", "High protein"]
        case nil: return ["All chicken", "Beef", "Fish", "Crock pot", "Vegetarian", "Comfort food", "Cheap week", "Quick"]
        }
    }
}

/// A lunch or dinner should be a real meal, not a pile of chicken — the
/// model doesn't reliably manage this. Checked only where it makes sense:
/// generated lunches and dinners in weight-loss and general-health modes.
/// Snacks, pre-session meals, restaurant orders, and your own imported
/// recipes are left alone.
enum MealBalance {
    private static let aromatics = ["onion", "shallot", "scallion", "garlic", "ginger", "leek", "chive", "cilantro", "parsley",
                                    "basil", "herb", "lime", "lemon", "chile", "chili", "jalapeno", "jalapeño"]
    private static let fruit = ["apple", "berry", "berries", "banana", "pear", "peach", "mango", "pineapple", "grape", "orange", "date"]
    private static let vegetables = ["tomato", "spinach", "kale", "carrot", "pepper", "broccoli", "cauliflower", "zucchini",
                                     "squash", "cabbage", "green bean", "pea", "peas", "corn", "lettuce", "cucumber", "mushroom",
                                     "asparagus", "brussels", "celery", "eggplant", "beet", "arugula", "greens", "slaw", "okra"]
    private static let carbs = ["rice", "potato", "quinoa", "pasta", "noodle", "macaroni", "spaghetti", "penne", "bread", "tortilla",
                                "couscous", "barley", "farro", "oat", "bean", "lentil", "chickpea", "bun", "pita", "wrap", "corn", "bulgur", "orzo"]

    private static func has(_ words: [String], in name: String) -> Bool {
        words.contains { name.range(of: "\\b\($0)(s|es)?\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static func applies(meal: Meal, role: String?, mode: AppMode) -> Bool {
        guard meal == .lunch || meal == .dinner, role == nil else { return false }
        return mode != .athlete
    }

    static func problems(with ingredients: [RecipeIngredient]) -> [String] {
        guard !ingredients.isEmpty else { return [] }
        var problems: [String] = []
        let hasVegetable = ingredients.contains { item in
            guard !has(aromatics, in: item.name), !has(fruit, in: item.name), item.category != .spices else { return false }
            return item.category == .produce || item.category == .frozen || has(vegetables, in: item.name)
        }
        if !hasVegetable { problems.append("a vegetable") }
        if !ingredients.contains(where: { $0.category == .grains || has(carbs, in: $0.name) }) {
            problems.append("a carb")
        }
        return problems
    }
}

/// What a draft plan still gets wrong after one bounded repair.
struct PlanIssue: Hashable, Identifiable {
    enum Severity: String, Hashable { case blocking, reviewable }
    var id: String { severity.rawValue + message }
    let severity: Severity
    let message: String
    /// The assignment it concerns, when it's about one meal.
    let slotID: String?
    /// The dish to replace, when a different one would settle it. Nil for
    /// things to know about, like protein a little under: those are shown in
    /// the review and never worth another request.
    var replace: String?
}

extension FoodRecommendationPolicy {
    static func accepts(_ recipe: DraftRecipe, label: String) -> Bool {
        let ingredients = recipe.ingredients.filter { $0.category != .spices }.map(\.name)
        return !ingredients.isEmpty && recipe.steps.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && accepts(name: recipe.name, calories: recipe.perPortion.calories, label: label, ingredients: ingredients)
            && recipe.perPortion.protein >= 0
    }
}
