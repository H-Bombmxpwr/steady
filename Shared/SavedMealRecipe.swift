import Foundation
import SwiftData

/// The cooking side of a saved meal: ingredients to buy, a method, how it
/// keeps. One library holds quick-log templates and full recipes alike; a
/// recipe is simply a saved meal that knows how it's made.
extension SavedMeal {
    enum Origin: String, Codable {
        case imported, ai, adapted, manual, eatright, saved
    }

    /// The stable id plans and batches use. Assigned the first time anything
    /// asks, then saved with the record.
    @discardableResult
    func ensureUID() -> String {
        if let uidRaw, !uidRaw.isEmpty { return uidRaw }
        let fresh = UUID().uuidString
        uidRaw = fresh
        return fresh
    }

    var ingredients: [RecipeIngredient] {
        get { FoodJSON.decode([RecipeIngredient].self, from: ingredientsData) ?? [] }
        set { ingredientsData = newValue.isEmpty ? nil : FoodJSON.encode(newValue) }
    }

    /// A recipe you could shop for. Legacy saved meals without ingredients
    /// still log fine; they just can't drive a grocery list until someone
    /// adds the details.
    var hasRecipeDetails: Bool { ingredientsData != nil && !ingredients.isEmpty }

    /// A recipe kept to look back at: a name, and maybe a link, a photo and
    /// some words. It can go on a plan, and adds nothing to calories or
    /// groceries until someone fills it in.
    var isReference: Bool { items.isEmpty && !hasRecipeDetails }

    var serve: ServeStyle {
        get { serveRaw.flatMap(ServeStyle.init(rawValue:)) ?? .either }
        set { serveRaw = newValue.rawValue }
    }

    var origin: Origin? {
        get { originRaw.flatMap(Origin.init(rawValue:)) }
        set { originRaw = newValue?.rawValue }
    }

    /// Says plainly where a recipe came from — and when the AI made it up.
    var sourceLabel: String {
        switch origin {
        case .ai:
            if let sourceName, !sourceName.isEmpty { return "Adapted from \(sourceName)" }
            return "Created by Steady's AI"
        case .adapted:
            return "Adapted from \(sourceName ?? "a recipe")"
        case .imported, .eatright:
            if let sourceName, !sourceName.isEmpty { return sourceName }
            return "Your recipe"
        case .manual, .saved, .none:
            if let sourceName, !sourceName.isEmpty { return sourceName }
            if let host = sourceURL.flatMap(URL.init(string:))?.host {
                return host.replacingOccurrences(of: "www.", with: "")
            }
            return "Your saved meal"
        }
    }

    var isAIOriginal: Bool { origin == .ai && (sourceName ?? "").isEmpty }

    /// One serving, as a snapshot a plan can carry.
    var servingNutrition: ServingNutrition {
        ServingNutrition(calories: caloriesPerServing, protein: proteinPerServing,
                         facts: factsPerServing, partial: partialNutrition)
    }

    /// Hands-on minutes, or the honest unknown.
    var activeMinutesValue: Int { activeMinutes ?? 30 }

    /// When the food is actually ready, not just how long you're at the stove:
    /// a crock pot with ten minutes of chopping is still six hours away.
    var elapsedMinutes: Int { max(totalMinutes ?? activeMinutesValue, activeMinutesValue) }

    var keepsFrozen: Bool { freezes ?? false }
    var packsWell: Bool { packable ?? true }

    /// Call after changing any recipe detail, so plans can see it moved.
    func noteEdited() {
        revision += 1
    }

    /// Build a recipe from per-portion nutrition — the shape AI plans and
    /// most recipe sites use. Steady stores a batch's *total* as its items
    /// and divides by the yield, so this multiplies once and only once: four
    /// portions at 500 cal is a 2,000-cal batch, and one portion logs 500.
    static func recipe(name: String, servings: Int, perPortion: ServingNutrition,
                       ingredients: [RecipeIngredient], steps: [String]) -> SavedMeal {
        let yield = Double(max(1, servings))
        let meal = SavedMeal(name: name, servings: yield)
        meal.ensureUID()
        meal.ingredients = ingredients
        meal.steps = steps
        meal.partialNutrition = perPortion.partial
        let total = perPortion.scaled(by: yield)
        meal.items.append(SavedMealItem(name: name, orderIndex: 0,
                                        calories: total.calories,
                                        proteinGrams: total.protein,
                                        source: "recipe",
                                        facts: total.facts))
        return meal
    }

    /// Replace the batch nutrition from a per-portion figure, keeping the
    /// yield. Used when a recipe is (re)written up.
    func setPerPortion(_ perPortion: ServingNutrition) {
        let total = perPortion.scaled(by: max(0.25, servings))
        for item in items { modelContext?.delete(item) }
        items = [SavedMealItem(name: name, orderIndex: 0, calories: total.calories,
                               proteinGrams: total.protein, source: "recipe",
                               facts: total.facts)]
        partialNutrition = perPortion.partial
    }
}

extension NutritionFacts {
    /// Facts from the five numbers recipe sources usually publish. The rest
    /// stay zero in storage but are flagged partial by whoever holds this.
    static func macros(carbs: Double, fat: Double, fiber: Double) -> NutritionFacts {
        var facts = NutritionFacts()
        facts.carbsGrams = carbs
        facts.fatGrams = fat
        facts.fiberGrams = fiber
        return facts
    }
}
