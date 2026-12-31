import Foundation
import SwiftData

/// A meal worth repeating — a named snapshot of logged foods ("my usual
/// breakfast", "chipotle order") that re-logs in one tap from Add Food.
@Model
final class SavedMeal {
    var name: String
    var createdAt: Date

    // Additive and defaulted — meals saved before recipes existed are simply
    // one-serving meals with no source, which is exactly what they were.

    /// How many servings the stored items add up to. A meal snapshotted from
    /// a day's log is one serving by definition; a recipe usually isn't, and
    /// storing the batch with its yield is what lets "I ate a third of it"
    /// be a stepper rather than mental arithmetic.
    var servings: Double = 1
    /// Where a recipe came from, so it can be opened again.
    var sourceURL: String?
    /// The cook's notes / method, kept verbatim when a recipe was imported.
    var notes: String?
    /// Which meal this usually gets logged under, pre-selecting the picker.
    var defaultMealRaw: String?

    @Relationship(deleteRule: .cascade) var items: [SavedMealItem] = []

    // MARK: Recipe details (food planning)
    //
    // All optional or defaulted, so every meal saved before planning existed
    // is still a perfectly good quick-log template. A saved meal only becomes
    // a *cooking* recipe once it has ingredients you'd buy — and that's never
    // invented from its calories. `items` stays the one nutrition source.

    /// Stable identity for plans and batches to point at. Assigned lazily
    /// (see `ensureUID`) so existing rows don't all share one default value.
    var uidRaw: String?
    /// False for recipes a meal plan generated that nobody chose to keep.
    /// They stay out of Saved Meals until saved, but remain readable while a
    /// plan uses them.
    var inLibrary: Bool = true
    var summary: String?
    var ingredientsData: Data?
    var steps: [String] = []
    var activeMinutes: Int?
    var totalMinutes: Int?
    var freezes: Bool?
    var packable: Bool?
    /// Thrown together just before eating: no prep session, no leftover clock.
    var makeFresh: Bool = false
    var crockPot: Bool = false
    var serveRaw: String?
    var storageNotes: String?
    var packNotes: String?
    var imageURL: String?
    var sourceName: String?
    /// "imported", "ai", "adapted", "manual", "eatright", "saved".
    var originRaw: String?
    var tags: [String] = []
    /// The books it's in, by name. Read with `RecipeBooks`.
    var books: [String] = []
    var equipment: [String] = []
    /// Bumped on every edit to the recipe, so a plan can say it changed.
    var revision: Int = 1
    /// Only macros are known (calories, protein, carbs, fat, fiber); every
    /// other nutrient is "not provided" rather than zero.
    var partialNutrition: Bool = false

    init(name: String, servings: Double = 1, sourceURL: String? = nil,
         notes: String? = nil, defaultMeal: Meal? = nil) {
        self.name = name
        self.createdAt = Date()
        self.servings = max(0.25, servings)
        self.sourceURL = sourceURL
        self.notes = notes
        self.defaultMealRaw = defaultMeal?.rawValue
    }

    var orderedItems: [SavedMealItem] {
        items.sorted { $0.orderIndex < $1.orderIndex }
    }

    var defaultMeal: Meal? {
        get { defaultMealRaw.flatMap(Meal.init(rawValue:)) }
        set { defaultMealRaw = newValue?.rawValue }
    }

    var isRecipe: Bool { servings > 1 || !(sourceURL ?? "").isEmpty || hasRecipeDetails }

    /// Totals for the whole batch as stored.
    var totalCalories: Int { items.reduce(0) { $0 + $1.calories } }
    var totalProtein: Int { items.reduce(0) { $0 + $1.proteinGrams } }
    var totalFacts: NutritionFacts {
        items.reduce(into: NutritionFacts()) { $0.add($1.facts) }
    }

    /// Totals for one serving — what the row in Add Food should actually say.
    var caloriesPerServing: Int { Int((Double(totalCalories) / max(0.25, servings)).rounded()) }
    var proteinPerServing: Int { Int((Double(totalProtein) / max(0.25, servings)).rounded()) }

    /// The fraction of the stored batch represented by `count` servings.
    func factor(forServings count: Double) -> Double {
        count / max(0.25, servings)
    }

    /// Servings ⇄ percent of the batch. Meal prep gets logged both ways: a
    /// tray divided into four is servings, and the container you took half of
    /// is a percentage. They're the same arithmetic from opposite ends, so the
    /// sheet offers both rather than making anyone convert.
    func servings(forPercent percent: Double) -> Double {
        max(0.25, servings) * percent / 100
    }

    func percent(forServings count: Double) -> Double {
        guard servings > 0 else { return 100 }
        return count / servings * 100
    }

    /// Change what the batch makes, keeping the stored totals put — this is a
    /// correction to the yield ("it was really six, not four"), so every
    /// per-serving number moves and nothing about the batch does.
    func setServings(_ count: Double) {
        servings = min(48, max(0.25, count))
        try? modelContext?.save()
    }

    /// The nutrition panel for one serving.
    var factsPerServing: NutritionFacts {
        totalFacts.scaled(by: 1 / max(0.25, servings))
    }

    /// Fresh logs for however many servings are being eaten. Every number —
    /// calories, protein, the whole micronutrient panel — scales together.
    func makeLogs(servings count: Double, meal: Meal?) -> [FoodLog] {
        let f = factor(forServings: count)
        return orderedItems.map {
            let log = $0.makeLog(scaledBy: f, meal: meal)
            log.partialNutrition = partialNutrition
            return log
        }
    }

    /// What's in it, order-free — two saves of the same foods match.
    static func signature(of items: [(name: String, calories: Int, protein: Int)]) -> String {
        items.map { "\($0.name.lowercased().trimmingCharacters(in: .whitespaces))|\($0.calories)|\($0.protein)" }
            .sorted()
            .joined(separator: ";")
    }

    var itemSignature: String {
        Self.signature(of: items.map { ($0.name, $0.calories, $0.proteinGrams) })
    }

    /// "Serves 4 · 520 cal each"
    var servingSummary: String {
        if isReference { return "Reference · no calories yet" }
        let each = "\(caloriesPerServing) cal · \(proteinPerServing) g protein each"
        guard servings > 1 else { return "\(totalCalories) cal · \(totalProtein) g protein" }
        return "Serves \(servings.formatted()) · \(each)"
    }
}

/// One food inside a saved meal — everything needed to mint a fresh
/// FoodLog, including the full nutrition panel.
@Model
final class SavedMealItem {
    var name: String
    var orderIndex: Int = 0
    var calories: Int
    var proteinGrams: Int
    var grams: Double?
    var source: String
    var density: String?
    var facts: NutritionFacts = NutritionFacts()

    init(name: String, orderIndex: Int = 0, calories: Int, proteinGrams: Int,
         grams: Double? = nil, source: String = "custom", density: String? = nil,
         facts: NutritionFacts = NutritionFacts()) {
        self.name = name
        self.orderIndex = orderIndex
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.grams = grams
        self.source = source
        self.density = density
        self.facts = facts
    }

    /// Snapshot a logged food.
    convenience init(food: FoodLog, orderIndex: Int) {
        self.init(name: food.name, orderIndex: orderIndex,
                  calories: food.calories, proteinGrams: food.proteinGrams,
                  grams: food.grams, source: food.source, density: food.density,
                  facts: food.facts)
    }

    /// Mint a fresh log entry from this saved item, optionally scaled to a
    /// fraction of the stored batch.
    func makeLog(scaledBy factor: Double = 1, meal: Meal? = nil) -> FoodLog {
        FoodLog(name: name,
                calories: Int((Double(calories) * factor).rounded()),
                proteinGrams: Int((Double(proteinGrams) * factor).rounded()),
                grams: grams.map { $0 * factor },
                source: source,
                density: density,
                meal: meal,
                facts: facts.scaled(by: factor))
    }
}
