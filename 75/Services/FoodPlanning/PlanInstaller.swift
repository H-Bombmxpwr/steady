import Foundation
import SwiftData

extension FoodPlanningStore {
    /// Accept a reviewed draft: its recipes join the store (out of Saved
    /// Meals until kept), each meal gets a portion sized to its own target,
    /// and the cooking sessions follow. Pinned or already-eaten meals in the
    /// same slots are never replaced.
    @discardableResult
    func install(_ draft: DraftPlan, request: PlanRequest, prepDate: Date, note: String,
                 servings overrides: [String: Double] = [:]) throws -> MealPlanWindow {
        let dates = request.slots.map(\.date)
        let window = MealPlanWindow(startDate: dates.min() ?? now(), endDate: dates.max() ?? now(),
                                    meals: Array(Set(request.slots.map(\.meal))).sorted { $0.typicalMinutesOfDay < $1.typicalMinutesOfDay },
                                    note: note)
        window.prepDate = calendar.startOfDay(for: prepDate)
        window.householdPortions = request.household
        window.cookTimes = Dictionary(uniqueKeysWithValues: request.cookTimes.map { ($0.key.rawValue, $0.value) })
        window.warnings = draft.issues.map(\.message)
        context.insert(window)

        var recipes: [String: SavedMeal] = [:]
        for draftRecipe in draft.recipes {
            let saved = draftRecipe.makeSavedMeal(inLibrary: false)
            context.insert(saved)
            recipes[draftRecipe.key] = saved
        }
        for (key, uid) in draft.savedKeys {
            if let saved = recipe(uid) { recipes[key] = saved }
        }
        var alternatives: [String: [RecipeIdea]] = [:]
        for (key, ideas) in draft.alternatives {
            if let uid = recipes[key]?.ensureUID() { alternatives[uid] = ideas }
        }
        window.alternatives = alternatives

        let slots = Dictionary(uniqueKeysWithValues: request.slots.map { ($0.id, $0) })
        for placement in draft.placements {
            guard let slot = slots[placement.slotID], let saved = recipes[placement.recipeKey] else { continue }
            if assignments(on: slot.date).contains(where: { $0.occurrenceKey == slot.occurrenceKey && ($0.pinned || $0.status != .planned) }) {
                continue
            }
            var choice = self.choice(for: saved, servings: overrides[slot.id]
                                     ?? PortionFit.servings(for: slot.calories, perServing: saved.caloriesPerServing))
            choice.source = saved.hasRecipeDetails ? .cook : .saved
            try assign(choice, date: slot.date, meal: slot.meal, occurrenceKey: slot.occurrenceKey, label: slot.label,
                       targetCalories: slot.calories, targetProtein: slot.proteinGrams,
                       windowID: window.uid, household: request.household, resync: false)
        }
        resyncSessions()
        try commit()
        return window
    }

    enum SwapScope { case one, allUses }

    /// Swap a planned meal for another recipe — just this one, or every
    /// remaining use of the old recipe in the same plan. Cooked food, logged
    /// meals, and pinned meals stay as they are; purchases stay purchases,
    /// and the grocery list changes by the difference.
    func swap(_ assignment: MealAssignment, to newRecipe: SavedMeal, scope: SwapScope, keepOld: Bool = true) throws {
        let targets: [MealAssignment]
        switch scope {
        case .one:
            targets = [assignment]
        case .allUses:
            targets = allAssignments().filter {
                $0.windowID == assignment.windowID && $0.recipeUID == assignment.recipeUID
                    && $0.status == .planned && $0.batchID == nil && !$0.pinned
            }
        }
        if keepOld, let oldUID = assignment.recipeUID, let window = window(assignment.windowID), let old = recipe(oldUID) {
            var alts = window.alternatives
            var list = alts[newRecipe.ensureUID()] ?? []
            list.removeAll { $0.recipeUID == oldUID }
            list.insert(RecipeIdea(title: old.name, why: "What you had before.", calories: old.caloriesPerServing,
                                   protein: old.proteinPerServing, sourceName: old.sourceName, sourceURL: old.sourceURL,
                                   imageURL: old.imageURL, recipeUID: oldUID), at: 0)
            alts[newRecipe.ensureUID()] = list
            window.alternatives = alts
        }
        for target in targets where target.status == .planned && target.batchID == nil {
            target.recipeUID = newRecipe.ensureUID()
            target.recipeRevision = newRecipe.revision
            target.title = newRecipe.name
            target.perServing = newRecipe.servingNutrition
            target.source = newRecipe.hasRecipeDetails ? .cook : .saved
            target.imageURL = newRecipe.imageURL
            target.sourceURL = newRecipe.sourceURL
            target.notes = nil
            if target.targetCalories > 0 {
                target.servings = PortionFit.servings(for: target.targetCalories, perServing: newRecipe.caloriesPerServing)
            }
        }
        resyncSessions()
        try commit()
    }

    /// Next week is this week again: new meals and tasks on new dates, with
    /// nothing copied that was true only of the old week — no consumed or
    /// ready status, no old purchases, no old reminders. Portions are refit
    /// to the new days' targets.
    @discardableResult
    func repeatWindow(_ old: MealPlanWindow, startingOn start: Date, profile: UserProfile) throws -> MealPlanWindow {
        let offset = PrepPlanner.days(from: old.startDate, to: start, calendar)
        let span = PrepPlanner.days(from: old.startDate, to: old.endDate, calendar)
        let window = MealPlanWindow(startDate: start,
                                    endDate: calendar.date(byAdding: .day, value: span, to: calendar.startOfDay(for: start)) ?? start,
                                    meals: old.meals, note: old.note)
        window.cookTimes = old.cookTimes
        window.alternatives = old.alternatives
        window.householdPortions = old.householdPortions
        window.prepDate = old.prepDate.flatMap { calendar.date(byAdding: .day, value: offset, to: $0) }
        window.reviewed = true
        context.insert(window)

        let source = allAssignments().filter { $0.windowID == old.uid }
        let newDates = Set(source.compactMap { calendar.date(byAdding: .day, value: offset, to: $0.date) })
        var targets: [Date: [FoodPlanningContextBuilder.TargetWithLead]] = [:]
        for date in newDates {
            targets[date] = FoodPlanningContextBuilder.mealTargets(on: date, plan: plan, profile: profile, now: now())
        }
        for a in source {
            guard let date = calendar.date(byAdding: .day, value: offset, to: a.date) else { continue }
            let target = targets[date]?.first { FoodOccurrence.key(for: $0.target) == a.occurrenceKey }?.target
            let recipe = recipe(a.recipeUID)
            var choice = recipe.map { self.choice(for: $0) }
                ?? Choice(source: a.source == .ready ? .cook : a.source, title: a.title, nutrition: a.perServing)
            if choice.source == .ready { choice.source = .cook }
            choice.restaurant = a.restaurant
            choice.orderNote = a.orderNote
            let calories = target?.calories ?? a.targetCalories
            choice.servings = calories > 0 ? PortionFit.servings(for: calories, perServing: choice.nutrition.calories) : a.servings
            try assign(choice, date: date, meal: a.meal, occurrenceKey: a.occurrenceKey, label: target?.label ?? a.label,
                       targetCalories: calories, targetProtein: target?.proteinGrams ?? a.targetProtein,
                       windowID: window.uid, household: a.householdPortions, resync: false)
        }
        resyncSessions()
        try commit()
        return window
    }

    /// Drop a plan: its open meals, sessions, and reminders go. What was
    /// eaten (FoodLogs), what was cooked (batches), what was bought, and any
    /// recipe someone saved all stay.
    func deleteWindow(_ window: MealPlanWindow) throws {
        for a in allAssignments() where a.windowID == window.uid && a.status == .planned {
            context.delete(a)
        }
        for s in sessions() where s.windowID == window.uid && s.isOpen {
            context.delete(s)
        }
        window.statusRaw = "archived"
        resyncSessions()
        try commit()
    }

    /// Which targets on a date have drifted from what was planned against
    /// them — a workout moved, a session called off. The food stays chosen;
    /// this only says what changed.
    func driftNotes(on date: Date, targets: [MealPlanEngine.MealTarget]) -> [String: String] {
        var notes: [String: String] = [:]
        for a in assignments(on: date) where a.status == .planned && a.targetCalories > 0 {
            guard let t = targets.first(where: { FoodOccurrence.key(for: $0) == a.occurrenceKey }) else { continue }
            let diff = t.calories - a.targetCalories
            if abs(diff) >= max(80, a.targetCalories / 6) {
                notes[a.uid] = "This meal's aim moved \(diff > 0 ? "up" : "down") about \(abs(diff)) cal since you chose it."
            }
        }
        return notes
    }
}
