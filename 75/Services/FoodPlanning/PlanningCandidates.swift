import Foundation

/// The main protein in a dish, worked out from its name and ingredients, so
/// swap choices offer something actually different rather than five chicken
/// dishes in a row.
enum ProteinKind: String, CaseIterable, Identifiable {
    case chicken, turkey, beef, pork, seafood, eggs, plant, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .chicken: return "Chicken"
        case .turkey: return "Turkey"
        case .beef: return "Beef"
        case .pork: return "Pork"
        case .seafood: return "Fish & Seafood"
        case .eggs: return "Eggs"
        case .plant: return "Beans, Lentils & Tofu"
        case .other: return "Something Else"
        }
    }

    private var words: [String] {
        switch self {
        case .chicken: return ["chicken"]
        case .turkey: return ["turkey"]
        case .beef: return ["beef", "steak", "brisket", "pot roast", "hamburger", "burger"]
        case .pork: return ["pork", "ham", "bacon", "sausage", "carnitas", "chorizo"]
        case .seafood: return ["salmon", "tuna", "shrimp", "cod", "tilapia", "fish", "prawn", "prawns"]
        case .eggs: return ["egg", "eggs", "frittata", "omelet", "omelette"]
        case .plant: return ["tofu", "tempeh", "lentil", "lentils", "chickpea", "chickpeas", "bean", "beans", "vegan", "vegetarian"]
        case .other: return []
        }
    }

    func isMentioned(in text: String) -> Bool { matches(text) }

    private func matches(_ text: String) -> Bool {
        words.contains { text.range(of: "\\b\($0)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Meats outrank beans and eggs: "Turkey & Black Bean Chili" is turkey.
    private static let precedence: [ProteinKind] = [.seafood, .turkey, .chicken, .beef, .pork, .plant, .eggs]

    static func of(title: String, ingredients: [String] = []) -> ProteinKind {
        if let kind = precedence.first(where: { $0.matches(title) }) { return kind }
        // "Chicken broth" in a lentil soup doesn't make it a chicken dish.
        let solid = ingredients.filter { $0.range(of: "broth|stock|bouillon", options: [.regularExpression, .caseInsensitive]) == nil }
        return precedence.first { kind in solid.contains { kind.matches($0) } } ?? .other
    }

    func isAllowed(by diets: Set<String>) -> Bool {
        if diets.contains("Vegan") { return self == .plant || self == .other }
        if diets.contains("Vegetarian") { return [.plant, .eggs, .other].contains(self) }
        if diets.contains("Pescatarian") { return [.seafood, .plant, .eggs, .other].contains(self) }
        if diets.contains("Halal") || diets.contains("Kosher") { return self != .pork }
        return true
    }
}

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
            || rejectedIdeas.contains { Self.same($0, title) }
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

/// Explicit restrictions, checked locally on everything a planner returns —
/// a list that only lives in a prompt isn't a list.
struct FoodRestrictions {
    let avoid: [String]
    let allergies: [String]
    let diets: Set<String>

    init(plan: Plan) {
        avoid = plan.dislikedFoods
        allergies = plan.foodPlanning.allergies
        diets = plan.foodPlanning.diets
    }

    init(avoid: [String], allergies: [String], diets: Set<String>) {
        self.avoid = avoid
        self.allergies = allergies
        self.diets = diets
    }

    private static let aliases: [String: [String]] = [
        "dairy": ["milk", "cheese", "butter", "cream", "yogurt", "whey", "feta", "parmesan", "mozzarella", "cheddar"],
        "gluten": ["wheat", "flour", "bread", "pasta", "barley", "rye", "couscous", "tortilla", "soy sauce", "noodle"],
        "shellfish": ["shrimp", "prawn", "crab", "lobster", "scallop", "clam", "mussel", "oyster"],
        "fish": ["salmon", "tuna", "cod", "tilapia", "anchovy", "sardine", "fish sauce"],
        "nuts": ["almond", "walnut", "pecan", "cashew", "pistachio", "hazelnut", "peanut"],
        "peanuts": ["peanut"],
        "eggs": ["egg", "mayonnaise", "mayo"],
        "egg": ["egg", "mayonnaise", "mayo"],
        "soy": ["soy", "tofu", "edamame", "tempeh", "miso"],
        "pork": ["bacon", "ham", "sausage", "prosciutto", "chorizo", "pork"],
        "red meat": ["beef", "steak", "lamb", "pork", "veal"],
        "sesame": ["sesame", "tahini"]
    ]

    private static func terms(for item: String) -> [String] {
        let key = item.lowercased().trimmingCharacters(in: .whitespaces)
        return [key] + (aliases[key] ?? [])
    }

    /// The first hard conflict found, as a phrase, or nil.
    func conflict(in texts: [String]) -> String? {
        let haystack = texts.joined(separator: " | ").lowercased()
        for item in allergies {
            if let hit = Self.terms(for: item).first(where: { haystack.contains($0) }) {
                return "contains \(hit) (allergy: \(item))"
            }
        }
        for item in avoid {
            if let hit = Self.terms(for: item).first(where: { haystack.contains($0) }) {
                return "contains \(hit)"
            }
        }
        let kind = ProteinKind.of(title: texts.first ?? "", ingredients: Array(texts.dropFirst()))
        if !kind.isAllowed(by: diets) { return "isn't \(diets.sorted().joined(separator: ", ").lowercased())" }
        return nil
    }

    var promptText: String {
        var parts: [String] = []
        if !diets.isEmpty { parts.append("Diet: \(diets.sorted().joined(separator: ", ")).") }
        if !allergies.isEmpty { parts.append("Allergies — must be strictly avoided, including as minor ingredients, garnishes, or in sauces: \(allergies.joined(separator: ", ")).") }
        if !avoid.isEmpty { parts.append("Never use: \(avoid.joined(separator: ", ")).") }
        return parts.isEmpty ? "No restrictions." : parts.joined(separator: " ")
    }

    var isEmpty: Bool { avoid.isEmpty && allergies.isEmpty && diets.isEmpty }
}

/// What a draft plan still gets wrong after one bounded repair.
struct PlanIssue: Hashable, Identifiable {
    enum Severity: String, Hashable { case blocking, reviewable }
    var id: String { severity.rawValue + message }
    let severity: Severity
    let message: String
    /// The assignment it concerns, when it's about one meal.
    let slotID: String?
}
