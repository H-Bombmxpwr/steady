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

/// Explicit restrictions, checked locally on everything a planner returns —
/// a list that only lives in a prompt isn't a list.
struct FoodRestrictions {
    let avoid: [String]
    let allergies: [String]
    let diets: Set<String>

    init(avoid: [String], allergies: [String], diets: Set<String>) {
        self.avoid = avoid
        self.allergies = allergies
        self.diets = diets
    }

    private static let dairy = ["milk", "cheese", "butter", "buttermilk", "cream", "yogurt", "whey", "feta", "parmesan", "mozzarella",
                                "cheddar", "ricotta", "ghee", "mascarpone", "brie", "gouda", "paneer", "pesto", "half-and-half", "custard"]
    private static let gluten = ["wheat", "flour", "bread", "breadcrumb", "pasta", "barley", "rye", "couscous", "tortilla", "soy sauce", "noodle",
                                 "panko", "spaghetti", "macaroni", "penne", "linguine", "fettuccine", "lasagna", "orzo", "ramen", "udon",
                                 "bulgur", "farro", "seitan", "teriyaki", "cracker", "bun", "pita", "naan", "bagel", "semolina"]
    private static let shellfish = ["shrimp", "prawn", "crab", "lobster", "scallop", "clam", "mussel", "oyster", "crawfish"]
    private static let fish = ["fish", "salmon", "tuna", "cod", "tilapia", "anchovy", "anchovies", "sardine", "halibut", "trout", "mahi", "worcestershire"]
    private static let pork = ["bacon", "ham", "sausage", "prosciutto", "chorizo", "pork", "pancetta", "lard", "pepperoni"]
    private static let egg = ["egg", "mayonnaise", "mayo", "aioli", "meringue"]
    private static let meat = pork + ["beef", "steak", "lamb", "veal", "chicken", "turkey", "duck", "meat", "gelatin",
                                      "chicken broth", "beef broth", "bone broth", "chicken stock", "beef stock"]

    private static let aliases: [String: [String]] = [
        "dairy": dairy, "milk": dairy, "lactose": dairy,
        "gluten": gluten, "wheat": gluten,
        "shellfish": shellfish, "fish": fish,
        "nuts": ["nut", "almond", "walnut", "pecan", "cashew", "pistachio", "hazelnut", "peanut", "macadamia", "praline", "pesto"],
        "tree nuts": ["almond", "walnut", "pecan", "cashew", "pistachio", "hazelnut", "macadamia", "praline", "pesto"],
        "peanuts": ["peanut"],
        "eggs": egg, "egg": egg,
        "soy": ["soy", "tofu", "edamame", "tempeh", "miso", "tamari", "teriyaki", "hoisin"],
        "pork": pork,
        "red meat": ["beef", "steak", "lamb", "pork", "veal"],
        "sesame": ["sesame", "tahini", "hummus"]
    ]

    /// What each diet rules out by ingredient, whatever the main protein is.
    private static let dietBans: [String: [String]] = [
        "vegan": meat + fish + shellfish + dairy + egg + ["honey"],
        "vegetarian": meat + fish + shellfish,
        "pescatarian": meat,
        "gluten-free": gluten,
        "dairy-free": dairy,
        "halal": pork, "kosher": pork + shellfish
    ]

    /// Names that contain an ingredient they aren't made of.
    private static let falseFriends: [(pattern: String, for: [String])] = [
        (#"\b(coconut|almond|oat|soy|cashew|rice|plant|vegan|dairy-free|non-dairy)[- ](based )?(milk|cream|yogurt|butter|cheese)"#, dairy),
        (#"\b(peanut|almond|cashew|nut|sunflower|apple|cocoa|cacao|seed) butter|\bbutter (beans?|lettuce)|\bbutternut|\bcream of tartar"#, dairy),
        (#"\bgluten[- ]free [a-z]+( [a-z]+)?|\b(rice|glass|zucchini|shirataki|kelp) noodles?|\bcorn tortillas?|\b(almond|coconut|rice|oat|chickpea|corn|tapioca) flour|\bbuckwheat"#, gluten),
        (#"\b(vegan|egg-free) mayo(nnaise)?"#, egg)
    ]

    private static func terms(for item: String) -> [String] {
        let key = item.lowercased().trimmingCharacters(in: .whitespaces)
        return Array(Set([key, key.hasSuffix("s") ? String(key.dropLast()) : key] + (aliases[key] ?? []))).filter { !$0.isEmpty }.sorted()
    }

    /// Whole words only, singular or plural: "egg" isn't in eggplant, and
    /// "ham" isn't in hamburger.
    private static func firstHit(_ terms: [String], in text: String) -> String? {
        var text = text
        // One food typed in by hand ("butter"), rather than a kind of food.
        let isOneWord = terms.count <= 2
        for friend in falseFriends where friend.for.allSatisfy(terms.contains) || (isOneWord && terms.contains(where: friend.for.contains)) {
            // Only for the whole group it misleads. Pesto is dairy and nuts,
            // and that once let "peanut butter" pass as "not dairy" for a nut
            // allergy.
            text = text.replacingOccurrences(of: friend.pattern, with: " ", options: .regularExpression)
        }
        return terms.first {
            text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: $0))(s|es)?\\b", options: .regularExpression) != nil
        }
    }

    /// The first hard conflict found, as a phrase, or nil.
    func conflict(in texts: [String]) -> String? {
        let haystack = texts.joined(separator: " | ").lowercased()
        for item in allergies {
            if let hit = Self.firstHit(Self.terms(for: item), in: haystack) { return "contains \(hit) (allergy: \(item))" }
        }
        for item in avoid {
            if let hit = Self.firstHit(Self.terms(for: item), in: haystack) { return "contains \(hit)" }
        }
        let kind = ProteinKind.of(title: texts.first ?? "", ingredients: Array(texts.dropFirst()))
        if !kind.isAllowed(by: diets) { return "isn't \(diets.sorted().joined(separator: ", ").lowercased())" }
        for diet in diets.sorted() {
            // "Vegan sausage" says so itself.
            let text = haystack.replacingOccurrences(of: #"\b(vegan|vegetarian|plant-based|meatless) [a-z]+"#, with: " ", options: .regularExpression)
            if let bans = Self.dietBans[diet.lowercased()], let hit = Self.firstHit(bans, in: text) {
                return "contains \(hit) (not \(diet.lowercased()))"
            }
        }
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
