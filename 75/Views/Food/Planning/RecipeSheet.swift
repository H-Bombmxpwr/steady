import SwiftData
import SwiftUI

/// The recipe flow inside the app: food search on hand, saved straight to the
/// library.
struct RecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let start: RecipeIntakeView.Start
    let plan: Plan
    var editing: SavedMeal?
    var saveTitle = "Save"
    var onDelete: (() -> Void)?
    var onSaved: (SavedMeal) -> Void = { _ in }
    @Query private var library: [SavedMeal]

    var body: some View {
        RecipeIntakeView(start: start, importer: RecipeImporter(restrictions: FoodRestrictions(plan: plan)), system: plan.foodPlanning.unitSystem,
                         picker: RecipeFoodPicker { request, take in
                             AnyView(NavigationStack { FoodSearchView(searchingFor: request.name, onPick: take) }.themedRoot())
                         },
                         books: plan.recipeBooks(library),
                         saveTitle: saveTitle,
                         onDelete: onDelete,
                         onSave: { draft in
                             onSaved(try Self.save(draft, to: editing, in: context))
                             dismiss()
                         },
                         onCancel: { dismiss() })
    }

    /// All of it or none of it: a save that fails leaves the library as it
    /// was, and the draft on screen.
    @discardableResult
    static func save(_ draft: RecipeDraft, to existing: SavedMeal? = nil, in context: ModelContext) throws -> SavedMeal {
        if let existing {
            try context.save()
            draft.apply(to: existing)
            do { try context.save() } catch { context.rollback(); throw error }
            if let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first {
                try? FoodPlanningStore(context: context, plan: plan).fillInReferences(to: existing)
            }
            return existing
        }
        let meal = draft.makeSavedMeal()
        context.insert(meal)
        do { try context.save() } catch { context.delete(meal); throw error }
        return meal
    }
}
