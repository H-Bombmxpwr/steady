import Foundation
import SwiftData

/// Turns a dish from Discover into a saved recipe.
///
/// A page that gives the whole recipe is kept as it's written, with no AI. AI
/// fills in only what a page leaves out.
struct RecipeSaver {
    enum Problem: LocalizedError, Equatable {
        /// A video or a menu item: its title alone would be made into a recipe
        /// that isn't the one shown.
        case notARecipePage
        var errorDescription: String? { "That isn't a recipe page, so it can't be saved as one." }
    }

    var client: FoodAIClient = GeminiFoodAI()
    var fetch: @Sendable (URL) async throws -> Data = RecipePage.fetch

    /// A recipe ready for the library, not yet in it. `servings` is used only
    /// when AI writes it up; a page's own recipe keeps its own yield.
    func recipe(from idea: RecipeIdea, servings: Int = 4, restrictions: FoodRestrictions) async throws -> SavedMeal {
        let page = await read(idea.sourceURL)
        if let found = page?.found, found.isComplete {
            return try asWritten(found, image: page?.image, idea: idea, restrictions: restrictions)
        }
        do {
            let data = page?.data
            let draft = try await MealPlannerAI(client: client).recipe(from: idea, for: nil, servings: servings, restrictions: restrictions) { _ in
                // Already opened, or already refused: not asked twice.
                guard let data else { throw URLError(.cannotLoadFromNetwork) }
                return data
            }
            let meal = draft.makeSavedMeal(inLibrary: true)
            meal.origin = .adapted
            return meal
        } catch {
            try Task.checkCancellation()
            // Short of only its protein: better that, marked as incomplete,
            // than nothing.
            if !(error is MealPlannerAI.RestrictionError), var found = page?.found, found.protein == nil {
                found.protein = 0
                let usable = found.isComplete
                found.protein = nil
                if usable { return try asWritten(found, image: page?.image, idea: idea, restrictions: restrictions) }
            }
            throw error
        }
    }

    /// The same for an item in the feed. Videos go through recipe import.
    func recipe(from item: DiscoverItem, servings: Int = 4, restrictions: FoodRestrictions) async throws -> SavedMeal {
        guard item.kind == .recipe else { throw Problem.notARecipePage }
        return try await recipe(from: RecipeIdea(item), servings: servings, restrictions: restrictions)
    }

    /// Saves it to the library, in the book its source suggests.
    @MainActor @discardableResult
    func save(_ idea: RecipeIdea, plan: Plan, in context: ModelContext) async throws -> SavedMeal {
        try store(try await recipe(from: idea, restrictions: FoodRestrictions(plan: plan)), plan: plan, in: context)
    }

    @MainActor @discardableResult
    func save(_ item: DiscoverItem, plan: Plan, in context: ModelContext) async throws -> SavedMeal {
        try store(try await recipe(from: item, restrictions: FoodRestrictions(plan: plan)), plan: plan, in: context)
    }

    @MainActor
    private func store(_ meal: SavedMeal, plan: Plan, in context: ModelContext) throws -> SavedMeal {
        let library = (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
        if let name = RecipeBooks.suggestion(origin: meal.origin, link: meal.sourceURL) {
            meal.books = [plan.recipeBooks(library).first { RecipeBooks.same($0, name) } ?? name]
        }
        context.insert(meal)
        do { try context.save() } catch { context.delete(meal); throw error }
        return meal
    }

    // MARK: The page

    private func read(_ link: String?) async -> (data: Data, found: RecipePage.Found?, image: String?)? {
        guard let url = link.flatMap(URL.init(string:)), !RecipePage.isDiscussion(url), let data = try? await fetch(url) else { return nil }
        let html = String(decoding: data, as: UTF8.self)
        return (data, RecipePage.extract(from: html), RecipePage.image(in: html))
    }

    private func asWritten(_ found: RecipePage.Found, image: String?, idea: RecipeIdea, restrictions: FoodRestrictions) throws -> SavedMeal {
        let name = found.name.isEmpty ? idea.title : found.name
        if let conflict = restrictions.conflict(in: [name] + found.ingredients) {
            throw MealPlannerAI.RestrictionError(message: "“\(name)” \(conflict), so it wasn't added.")
        }
        var draft = RecipeDraft()
        draft.name = name
        draft.servings = Double(found.servings ?? 1)
        draft.ingredients = found.ingredients.compactMap(RecipeAmount.ingredient)
        draft.steps = found.steps.filter { !$0.isBlank }.map { .init(text: $0) }
        draft.stated = found.perPortion?.scaled(by: draft.servings)
        draft.statedBy = .recipe
        draft.totalMinutes = found.minutes ?? idea.minutes
        draft.crockPot = idea.crockPot == true
        draft.tags = idea.tags ?? []
        draft.origin = .imported
        draft.sourceName = idea.sourceName
        draft.sourceURL = idea.sourceURL
        draft.imageURL = idea.imageURL ?? image
        // Its own words, kept so an amount read wrongly can be checked.
        draft.sourceText = (["Ingredients:"] + found.ingredients + ["Instructions:"] + found.steps).joined(separator: "\n")
        return draft.makeSavedMeal()
    }
}

extension RecipeIdea {
    /// A feed item as an idea, for the planner and for saving.
    init(_ item: DiscoverItem) {
        func whole(_ value: Double?) -> Int? { value.flatMap { $0.isFinite && abs($0) < 1_000_000 ? Int($0.rounded()) : nil } }
        self.init(title: item.title, why: "", calories: whole(item.nutrition?.calories), protein: whole(item.nutrition?.protein),
                  minutes: item.minutes, sourceName: item.source, sourceURL: AIFoodEstimator.validLink(item.url),
                  imageURL: AIFoodEstimator.validLink(item.image), ingredients: item.ingredients,
                  partialIngredients: item.partialIngredients, crockPot: item.crockPot, tags: item.tags,
                  publishedAt: item.publishedAt)
    }
}
