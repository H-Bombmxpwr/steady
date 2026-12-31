import Foundation
import SwiftData

/// A recipe being written, imported or edited. Nothing here touches the
/// library until it's saved, so Cancel really is cancel.
///
/// Nutrition has two possible sources and only ever uses one of them, so an
/// imported total can't be counted on top of the foods that replace it:
/// - `stated`: a figure for the whole batch, from the recipe itself, an
///   estimate, or typed in.
/// - otherwise the sum of the ingredients that have a food matched.
struct RecipeDraft: Codable, Hashable, Identifiable {
    struct Step: Codable, Hashable, Identifiable {
        var id = UUID()
        var text: String
    }

    /// Who `stated` belongs to.
    enum StatedBy: String, Codable { case recipe, estimate, person, saved }

    var id = UUID()
    var name = ""
    var summary = ""
    var servings: Double = 1
    var ingredients: [RecipeIngredient] = []
    var steps: [Step] = []
    /// For the whole batch.
    var stated: MeasuredNutrition?
    var statedBy: StatedBy = .estimate
    /// The ingredients changed after `stated` was set.
    var statedIsOld = false

    var activeMinutes: Int?
    var totalMinutes: Int?
    var freezes: Bool?
    var packable: Bool?
    var makeFresh = false
    var crockPot = false
    var serve: ServeStyle = .either
    var storageNotes = ""
    var packNotes = ""
    var tags: [String] = []
    /// Books to save it in. Nil until one is suggested or chosen, and in
    /// drafts written before there were books.
    var bookNames: [String]?
    var books: [String] {
        get { bookNames ?? [] }
        set { bookNames = newValue }
    }

    var origin: SavedMeal.Origin = .manual
    var sourceName: String?
    var sourceURL: String?
    var imageURL: String?
    /// The caption or text it was read from, so nothing's lost if the reading
    /// was wrong.
    var sourceText: String?
    /// What was guessed.
    var assumptions: [String] = []

    /// Being saved without ingredients or numbers. Optional so drafts shared
    /// by an older version still open.
    var asReference: Bool?
    var isReference: Bool { asReference == true }
    var hasIngredients: Bool { ingredients.contains { !$0.name.isBlank } }

    /// Keeps whatever there is: the link, the photo and the words.
    mutating func becomeReference() {
        asReference = true
        if trimmedName.isEmpty, let line = sourceText?.split(whereSeparator: \.isNewline).first {
            name = RecipeTextParser.title(String(line))
        }
    }

    /// A typed link opens whether or not it was typed with its "https://".
    mutating func tidyLink() {
        let typed = (sourceURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { sourceURL = nil; sourceName = nil; return }
        sourceURL = typed.contains("://") ? typed : "https://" + typed
        if sourceName == nil { sourceName = sourceURL.flatMap(URL.init(string:)).map(RecipeImporter.siteName) }
    }

    // MARK: Nutrition

    /// Ingredients that should count but have no numbers. Seasonings with no
    /// amount are left out: they're close to nothing.
    var unknown: [RecipeIngredient] {
        ingredients.filter { !$0.name.isBlank && $0.nutrition == nil && !($0.category == .spices && !$0.isResolved) }
    }

    var ingredientTotal: MeasuredNutrition {
        var sum = ingredients.compactMap(\.nutrition).reduce(.zero, +)
        if !unknown.isEmpty { sum.partial = true }
        return sum
    }

    var usesIngredients: Bool { stated == nil }
    /// For the whole batch.
    var total: MeasuredNutrition { stated ?? ingredientTotal }
    /// Divided by the yield once, here and nowhere else.
    var perServing: MeasuredNutrition { total.scaled(by: 1 / max(0.25, servings)) }
    var hasNutrition: Bool { total.calories > 0 }

    /// Every ingredient has numbers, so their sum can stand in for a total.
    var canUseIngredients: Bool { !ingredients.isEmpty && unknown.isEmpty && ingredientTotal.calories > 0 }

    /// Call after adding, removing, replacing or re-measuring an ingredient.
    /// An outside total gives way as soon as the ingredients can replace it
    /// whole. Until then it stays, marked as out of date.
    mutating func ingredientsChanged() {
        guard stated != nil else { return }
        if canUseIngredients, statedBy != .person {
            stated = nil
            statedIsOld = false
        } else {
            statedIsOld = true
        }
    }

    mutating func useIngredients() {
        stated = nil
        statedIsOld = false
    }

    /// Numbers typed in for one serving.
    mutating func setPerServing(calories: Double, protein: Double, carbs: Double, fat: Double) {
        var one = perServing
        one.calories = max(0, calories)
        one.protein = max(0, protein)
        one.facts.carbsGrams = max(0, carbs)
        one.facts.fatGrams = max(0, fat)
        one.partial = true
        stated = one.scaled(by: max(0.25, servings))
        statedBy = .person
        statedIsOld = false
    }

    // MARK: Ingredients

    /// A food picked in food search becomes an ingredient, in the amount
    /// chosen there. A food with no weight counts in servings.
    static func ingredient(from log: FoodLog) -> RecipeIngredient {
        let grams = (log.grams ?? 0) > 0 ? log.grams : nil
        let quantity = grams ?? 1
        return RecipeIngredient(name: log.name, quantity: quantity, unit: grams == nil ? .count : .grams,
                                category: GroceryCategory.guess(for: log.name),
                                note: grams == nil ? "serving" : nil,
                                food: MeasuredNutrition(calories: Double(log.calories), protein: Double(log.proteinGrams), facts: log.facts,
                                                        per: quantity, grams: grams, source: log.source, density: log.density,
                                                        partial: log.partialNutrition))
    }

    mutating func add(_ foods: [FoodLog]) {
        ingredients += foods.map(Self.ingredient)
        ingredientsChanged()
    }

    /// Puts a food behind an ingredient that's already there. The same thing
    /// under another name ("2 eggs", matched to "Egg, whole, raw") keeps the
    /// recipe's wording and amount and only gains the numbers. Anything else
    /// is a swap, and takes over the line.
    mutating func match(_ id: UUID, with food: FoodLog) {
        guard let i = ingredients.firstIndex(where: { $0.id == id }) else { return }
        var new = Self.ingredient(from: food)
        new.id = id
        let old = ingredients[i]
        let known = Set(FoodWords.of(old.name))
        if old.isResolved, !known.isEmpty, !known.isDisjoint(with: FoodWords.of(food.name)) {
            new.name = old.name
            new.category = old.category
            new.note = old.note
            new.originalText = old.originalText
            // Measured in grams on both sides: the amount picked is the
            // correction. Otherwise the numbers describe the recipe's amount.
            if !(old.unit == .grams && new.unit == .grams) {
                new.quantity = old.quantity
                new.unit = old.unit
                new.food?.per = old.quantity
            }
        }
        ingredients[i] = new
        ingredientsChanged()
    }

    // MARK: Saving

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why this can't be saved yet, or nil.
    var problem: String? {
        if trimmedName.isEmpty { return "Give it a name." }
        if !isReference, !hasIngredients { return "Add at least one ingredient, or save it as a reference." }
        return nil
    }

    var isEmpty: Bool {
        trimmedName.isEmpty && !hasIngredients && steps.allSatisfy(\.text.isBlank) && summary.isBlank
    }

    private var cleanSteps: [String] {
        steps.flatMap { $0.text.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The recipe's one nutrition record: the batch, whole.
    private var item: SavedMealItem {
        let t = total
        return SavedMealItem(name: trimmedName, orderIndex: 0, calories: Int(t.calories.rounded()), proteinGrams: Int(t.protein.rounded()),
                             source: "recipe", facts: t.facts)
    }

    func makeSavedMeal() -> SavedMeal {
        let meal = SavedMeal(name: trimmedName, servings: servings)
        meal.ensureUID()
        meal.inLibrary = true
        if !isReference {
            meal.items.append(item)
            meal.partialNutrition = total.partial
        }
        write(to: meal)
        return meal
    }

    /// Puts an edited draft back into the recipe it came from.
    func apply(to meal: SavedMeal) {
        // The stored foods stay exactly as they were unless the numbers moved.
        let before = MeasuredNutrition(savedTotal: meal), after = total
        if isReference != meal.items.isEmpty || abs(before.calories - after.calories) >= 0.5 || abs(before.protein - after.protein) >= 0.5 || before.facts != after.facts {
            for old in meal.items { meal.modelContext?.delete(old) }
            meal.items = isReference ? [] : [item]
            meal.partialNutrition = !isReference && after.partial
        }
        meal.name = trimmedName
        meal.servings = min(48, max(0.25, servings))
        meal.ensureUID()
        write(to: meal)
        meal.noteEdited()
    }

    private func write(to meal: SavedMeal) {
        meal.ingredients = isReference ? [] : ingredients.filter { !$0.name.isBlank }
        meal.steps = cleanSteps
        meal.summary = summary.isBlank ? nil : summary
        meal.activeMinutes = activeMinutes
        meal.totalMinutes = totalMinutes
        meal.freezes = freezes
        meal.packable = packable
        meal.makeFresh = makeFresh
        meal.crockPot = crockPot
        meal.serve = serve
        meal.storageNotes = storageNotes.isBlank ? nil : storageNotes
        meal.packNotes = packNotes.isBlank ? nil : packNotes
        meal.tags = tags
        meal.books = books
        meal.origin = isReference && (sourceURL != nil || sourceText != nil) ? .imported : origin
        meal.sourceName = sourceName
        meal.sourceURL = sourceURL
        meal.imageURL = imageURL
        if let sourceText, !sourceText.isBlank { meal.notes = sourceText }
    }

    /// A saved meal or recipe, opened for editing.
    init(meal: SavedMeal) {
        name = meal.name
        summary = meal.summary ?? ""
        servings = meal.servings
        steps = meal.steps.map { Step(text: $0) }
        activeMinutes = meal.activeMinutes
        totalMinutes = meal.totalMinutes
        freezes = meal.freezes
        packable = meal.packable
        makeFresh = meal.makeFresh
        crockPot = meal.crockPot
        serve = meal.serve
        storageNotes = meal.storageNotes ?? ""
        packNotes = meal.packNotes ?? ""
        tags = meal.tags
        bookNames = meal.books
        origin = meal.origin ?? .manual
        sourceName = meal.sourceName
        sourceURL = meal.sourceURL
        imageURL = meal.imageURL
        sourceText = meal.origin == .imported ? meal.notes : nil
        if meal.isReference { asReference = true }
        ingredients = meal.ingredients
        let saved = MeasuredNutrition(savedTotal: meal)
        if ingredients.isEmpty {
            // A quick meal already knows its foods, so they're the start of
            // the ingredient list.
            let foods = meal.orderedItems
            ingredients = foods.map { food in
                let grams = (food.grams ?? 0) > 0 ? food.grams : nil
                return RecipeIngredient(name: food.name, quantity: grams ?? 1, unit: grams == nil ? .count : .grams,
                                        category: GroceryCategory.guess(for: food.name), note: grams == nil ? "serving" : nil,
                                        food: MeasuredNutrition(calories: Double(food.calories), protein: Double(food.proteinGrams), facts: food.facts,
                                                                per: grams ?? 1, grams: grams, source: food.source, density: food.density,
                                                                partial: meal.partialNutrition))
            }
        }
        // Their sum is the saved total, give or take rounding: carry on from
        // the ingredients. Otherwise the saved total stands.
        let sum = ingredientTotal
        let adds = ingredients.contains { $0.food != nil } && abs(sum.calories - saved.calories) <= 1 && abs(sum.protein - saved.protein) <= 1
        if !adds, saved.calories > 0 {
            stated = saved
            statedBy = .saved
        }
    }

    init() {}
}

extension MeasuredNutrition {
    /// What a saved meal's whole batch is worth.
    init(savedTotal meal: SavedMeal) {
        self.init(calories: Double(meal.totalCalories), protein: Double(meal.totalProtein), facts: meal.totalFacts,
                  source: "recipe", partial: meal.partialNutrition)
    }
}

extension SavedMeal {
    /// Ingredients missing from a total that was added up from ingredients.
    /// Empty when the nutrition came from somewhere else, or is complete.
    var ingredientsWithoutNutrition: [String] {
        let draft = RecipeDraft(meal: self)
        guard draft.usesIngredients, hasRecipeDetails else { return [] }
        return draft.unknown.map(\.name)
    }
}

extension String {
    var isBlank: Bool { allSatisfy { $0.isWhitespace || $0.isNewline } }
}

/// The words in a food's name that say what it is.
enum FoodWords {
    private static let filler: Set<String> = ["the", "and", "with", "raw", "cooked", "fresh", "whole", "large", "small", "medium", "organic", "of",
                                              "dry", "dried", "ground", "sliced", "diced", "chopped", "boneless", "skinless", "lean", "low", "fat",
                                              "free", "plain", "generic", "all", "purpose", "white", "red", "green", "yellow", "black", "brown", "oil",
                                              "sauce", "powder", "extra", "light", "reduced", "baby", "frozen", "canned"]

    static func of(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 && !filler.contains($0) }
            .map { word in
                if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
                if word.hasSuffix("oes") { return String(word.dropLast(2)) }
                return word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
            }
    }
}

extension GroceryCategory {
    /// A first guess at the aisle, which stays editable.
    static func guess(for name: String) -> GroceryCategory {
        let text = name.lowercased()
        func has(_ words: String) -> Bool { text.range(of: "\\b(\(words))(s|es)?\\b", options: .regularExpression) != nil }
        if has("salt|pepper|oil|cumin|paprika|cinnamon|oregano|basil|thyme|seasoning|spice|powder|vinegar|vanilla|extract|flakes") { return .spices }
        if has("frozen") { return .frozen }
        if has("canned|can|broth|stock|salsa|paste|jar") { return .canned }
        if has("chicken|beef|turkey|pork|fish|salmon|tuna|shrimp|steak|bacon|sausage|tofu|tempeh|lamb|ham|protein") { return .protein }
        if has("milk|cheese|yogurt|yoghurt|butter|cream|egg|mozzarella|cheddar|parmesan|feta") { return .dairy }
        if has("rice|bread|pasta|oat|flour|tortilla|noodle|quinoa|bagel|cereal|bun|wrap|granola") { return .grains }
        if has("onion|garlic|tomato|tomatoe|potato|potatoe|carrot|broccoli|spinach|lettuce|apple|banana|berry|berrie|lemon|lime|avocado|cucumber|zucchini|mushroom|celery|kale|ginger|cilantro|parsley|fruit|squash|cabbage|corn|bean sprout") { return .produce }
        return .other
    }
}
