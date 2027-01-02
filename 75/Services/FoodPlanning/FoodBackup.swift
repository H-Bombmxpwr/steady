import Foundation
import SwiftData

/// Food planning's part of a Steady backup: every canonical record, with
/// stable ids so the links between them survive (a meal → its recipe → the
/// batch that fed it → the log it became). Cached things — catalog feeds,
/// images, price lookups' raw replies — are regenerable and left out.
struct FoodBackup: Codable {
    struct Item: Codable {
        var name: String
        var orderIndex: Int
        var calories: Int
        var proteinGrams: Int
        var grams: Double?
        var source: String
        var density: String?
        var facts: NutritionFacts
    }

    struct Recipe: Codable {
        var uid: String
        var name: String
        var createdAt: Date
        var servings: Double
        var sourceURL: String?
        var notes: String?
        var defaultMealRaw: String?
        var items: [Item]
        var inLibrary: Bool
        var summary: String?
        var ingredients: [RecipeIngredient]
        var steps: [String]
        var activeMinutes: Int?
        var totalMinutes: Int?
        var freezes: Bool?
        var packable: Bool?
        var makeFresh: Bool
        var crockPot: Bool
        var serveRaw: String?
        var storageNotes: String?
        var packNotes: String?
        var imageURL: String?
        var sourceName: String?
        var originRaw: String?
        var tags: [String]
        var revision: Int
        var partialNutrition: Bool
        /// Missing from backups made before there were books.
        var books: [String]? = nil
    }

    struct Assignment: Codable {
        var uid, mealRaw, occurrenceKey, label, sourceRaw, title, statusRaw: String
        var date, createdAt: Date
        var windowID, recipeUID, restaurant, orderNote, sourceURL, imageURL, batchID, storageRaw, operationID, notes: String?
        var recipeRevision: Int
        var servings, householdPortions: Double
        var nutrition: ServingNutrition
        var targetCalories, targetProtein: Int
        var pinned: Bool
        var packedAt, loggedAt: Date?
    }

    struct Session: Codable {
        var uid, recipeUID, title: String
        var windowID, batchID: String?
        var plannedDate, createdAt: Date
        var portions: Double
        var assignmentIDs: [String]
        var completedAt, cancelledAt: Date?
        var stepsDone: [Int]
    }

    struct Batch: Codable {
        var uid, title: String
        var recipeUID, sessionID, imageURL: String?
        var preparedAt: Date
        var portionsMade, fridgePortions, freezerPortions: Double
        var freezes: Bool
        var nutrition: ServingNutrition
        var events: [BatchEvent]
        var finishedAt: Date?
    }

    struct Purchase: Codable {
        var uid, key, name, unitRaw, kindRaw: String
        var quantity: Double
        var store: String?
        var price: Double?
        var date: Date
        var operationID: String?
    }

    struct Extra: Codable {
        var uid, name, unitRaw, categoryRaw: String
        var quantity: Double
        var createdAt: Date
        var boughtAt: Date?
    }

    struct Window: Codable {
        var uid, statusRaw, note: String
        var startDate, endDate, createdAt: Date
        var prepDate: Date?
        var revision: Int
        var mealsRaw, warnings: [String]
        var cookTimes: [String: Int]
        var alternatives: [String: [RecipeIdea]]
        var reviewed: Bool
        var householdPortions: Double
    }

    var version = 1
    var recipes: [Recipe]
    var assignments: [Assignment]
    var sessions: [Session]
    var batches: [Batch]
    var purchases: [Purchase]
    var extras: [Extra]
    var windows: [Window]
    var preferences: FoodPlanningPreferences
    var preferredStores: [String]
    var dislikedFoods: [String]

    // MARK: Export

    @MainActor
    static func export(plan: Plan, context: ModelContext) -> FoodBackup {
        func all<T: PersistentModel>(_ type: T.Type) -> [T] { (try? context.fetch(FetchDescriptor<T>())) ?? [] }
        let recipes = all(SavedMeal.self).map { m -> Recipe in
            Recipe(uid: m.ensureUID(), name: m.name, createdAt: m.createdAt, servings: m.servings, sourceURL: m.sourceURL,
                   notes: m.notes, defaultMealRaw: m.defaultMealRaw,
                   items: m.orderedItems.map { Item(name: $0.name, orderIndex: $0.orderIndex, calories: $0.calories,
                                                    proteinGrams: $0.proteinGrams, grams: $0.grams, source: $0.source,
                                                    density: $0.density, facts: $0.facts) },
                   inLibrary: m.inLibrary, summary: m.summary, ingredients: m.ingredients, steps: m.steps,
                   activeMinutes: m.activeMinutes, totalMinutes: m.totalMinutes, freezes: m.freezes, packable: m.packable,
                   makeFresh: m.makeFresh, crockPot: m.crockPot, serveRaw: m.serveRaw, storageNotes: m.storageNotes,
                   packNotes: m.packNotes, imageURL: m.imageURL, sourceName: m.sourceName, originRaw: m.originRaw,
                   tags: m.tags, revision: m.revision, partialNutrition: m.partialNutrition,
                   books: m.books.isEmpty ? nil : m.books)
        }
        let assignments = all(MealAssignment.self).map { a in
            Assignment(uid: a.uid, mealRaw: a.mealRaw, occurrenceKey: a.occurrenceKey, label: a.label, sourceRaw: a.sourceRaw,
                       title: a.title, statusRaw: a.statusRaw, date: a.date, createdAt: a.createdAt, windowID: a.windowID,
                       recipeUID: a.recipeUID, restaurant: a.restaurant, orderNote: a.orderNote, sourceURL: a.sourceURL,
                       imageURL: a.imageURL, batchID: a.batchID, storageRaw: a.storageRaw, operationID: a.operationID,
                       notes: a.notes, recipeRevision: a.recipeRevision, servings: a.servings,
                       householdPortions: a.householdPortions, nutrition: a.perServing, targetCalories: a.targetCalories,
                       targetProtein: a.targetProtein, pinned: a.pinned, packedAt: a.packedAt, loggedAt: a.loggedAt)
        }
        let sessions = all(PrepSession.self).map { s in
            Session(uid: s.uid, recipeUID: s.recipeUID, title: s.title, windowID: s.windowID, batchID: s.batchID,
                    plannedDate: s.plannedDate, createdAt: s.createdAt, portions: s.portions, assignmentIDs: s.assignmentIDs,
                    completedAt: s.completedAt, cancelledAt: s.cancelledAt, stepsDone: s.stepsDone)
        }
        let batches = all(PreparedBatch.self).map { b in
            Batch(uid: b.uid, title: b.title, recipeUID: b.recipeUID, sessionID: b.sessionID, imageURL: b.imageURL,
                  preparedAt: b.preparedAt, portionsMade: b.portionsMade, fridgePortions: b.fridgePortions,
                  freezerPortions: b.freezerPortions, freezes: b.freezes, nutrition: b.perServing, events: b.events,
                  finishedAt: b.finishedAt)
        }
        let purchases = all(GroceryPurchase.self).map { p in
            Purchase(uid: p.uid, key: p.key, name: p.name, unitRaw: p.unitRaw, kindRaw: p.kindRaw, quantity: p.quantity,
                     store: p.store, price: p.price, date: p.date, operationID: p.operationID)
        }
        let extras = all(GroceryExtra.self).map { e in
            Extra(uid: e.uid, name: e.name, unitRaw: e.unitRaw, categoryRaw: e.categoryRaw, quantity: e.quantity,
                  createdAt: e.createdAt, boughtAt: e.boughtAt)
        }
        let windows = all(MealPlanWindow.self).map { w in
            Window(uid: w.uid, statusRaw: w.statusRaw, note: w.note, startDate: w.startDate, endDate: w.endDate,
                   createdAt: w.createdAt, prepDate: w.prepDate, revision: w.revision, mealsRaw: w.mealsRaw,
                   warnings: w.warnings, cookTimes: w.cookTimes, alternatives: w.alternatives, reviewed: w.reviewed,
                   householdPortions: w.householdPortions)
        }
        try? context.save()   // persists any uids assigned above
        return FoodBackup(recipes: recipes, assignments: assignments, sessions: sessions, batches: batches,
                          purchases: purchases, extras: extras, windows: windows, preferences: plan.foodPlanning,
                          preferredStores: plan.preferredStores, dislikedFoods: plan.dislikedFoods)
    }

    // MARK: Restore

    /// Brings records back, skipping any whose id already exists, so
    /// restoring twice never duplicates. Committed in one save.
    @MainActor
    @discardableResult
    func restore(into plan: Plan, context: ModelContext) throws -> Int {
        func existing<T: PersistentModel>(_ type: T.Type, _ id: (T) -> String?) -> Set<String> {
            Set(((try? context.fetch(FetchDescriptor<T>())) ?? []).compactMap(id))
        }
        var added = 0
        let haveRecipes = existing(SavedMeal.self) { $0.uidRaw }
        for r in recipes where !haveRecipes.contains(r.uid) {
            let m = SavedMeal(name: r.name, servings: r.servings, sourceURL: r.sourceURL, notes: r.notes)
            m.createdAt = r.createdAt
            m.uidRaw = r.uid
            m.defaultMealRaw = r.defaultMealRaw
            m.items = r.items.map { SavedMealItem(name: $0.name, orderIndex: $0.orderIndex, calories: $0.calories,
                                                  proteinGrams: $0.proteinGrams, grams: $0.grams, source: $0.source,
                                                  density: $0.density, facts: $0.facts) }
            m.inLibrary = r.inLibrary
            m.summary = r.summary
            m.ingredients = r.ingredients
            m.steps = r.steps
            m.activeMinutes = r.activeMinutes
            m.totalMinutes = r.totalMinutes
            m.freezes = r.freezes
            m.packable = r.packable
            m.makeFresh = r.makeFresh
            m.crockPot = r.crockPot
            m.serveRaw = r.serveRaw
            m.storageNotes = r.storageNotes
            m.packNotes = r.packNotes
            m.imageURL = r.imageURL
            m.sourceName = r.sourceName
            m.originRaw = r.originRaw
            m.tags = r.tags
            m.revision = r.revision
            m.partialNutrition = r.partialNutrition
            m.books = r.books ?? []
            context.insert(m)
            added += 1
        }
        let haveWindows = existing(MealPlanWindow.self) { $0.uid }
        for w in windows where !haveWindows.contains(w.uid) {
            let window = MealPlanWindow(startDate: w.startDate, endDate: w.endDate,
                                        meals: w.mealsRaw.compactMap(Meal.init(rawValue:)), note: w.note)
            window.uid = w.uid
            window.statusRaw = w.statusRaw
            window.createdAt = w.createdAt
            window.prepDate = w.prepDate
            window.revision = w.revision
            window.warnings = w.warnings
            window.cookTimes = w.cookTimes
            window.alternatives = w.alternatives
            window.reviewed = w.reviewed
            window.householdPortions = w.householdPortions
            context.insert(window)
            added += 1
        }
        let haveAssignments = existing(MealAssignment.self) { $0.uid }
        for a in assignments where !haveAssignments.contains(a.uid) {
            let m = MealAssignment(date: a.date, meal: Meal(rawValue: a.mealRaw) ?? .lunch, occurrenceKey: a.occurrenceKey,
                                   label: a.label, source: MealSourceKind(rawValue: a.sourceRaw) ?? .saved, title: a.title,
                                   nutrition: a.nutrition, servings: a.servings, recipeUID: a.recipeUID,
                                   recipeRevision: a.recipeRevision, windowID: a.windowID)
            m.uid = a.uid
            m.createdAt = a.createdAt
            m.statusRaw = a.statusRaw
            m.restaurant = a.restaurant
            m.orderNote = a.orderNote
            m.sourceURL = a.sourceURL
            m.imageURL = a.imageURL
            m.batchID = a.batchID
            m.storageRaw = a.storageRaw
            m.operationID = a.operationID
            m.notes = a.notes
            m.householdPortions = a.householdPortions
            m.targetCalories = a.targetCalories
            m.targetProtein = a.targetProtein
            m.pinned = a.pinned
            m.packedAt = a.packedAt
            m.loggedAt = a.loggedAt
            context.insert(m)
            added += 1
        }
        let haveSessions = existing(PrepSession.self) { $0.uid }
        for s in sessions where !haveSessions.contains(s.uid) {
            let m = PrepSession(plannedDate: s.plannedDate, recipeUID: s.recipeUID, title: s.title, portions: s.portions,
                                assignmentIDs: s.assignmentIDs, windowID: s.windowID)
            m.uid = s.uid
            m.createdAt = s.createdAt
            m.batchID = s.batchID
            m.completedAt = s.completedAt
            m.cancelledAt = s.cancelledAt
            m.stepsDone = s.stepsDone
            context.insert(m)
            added += 1
        }
        let haveBatches = existing(PreparedBatch.self) { $0.uid }
        for b in batches where !haveBatches.contains(b.uid) {
            let m = PreparedBatch(title: b.title, recipeUID: b.recipeUID, sessionID: b.sessionID, preparedAt: b.preparedAt,
                                  portions: b.portionsMade, freezerPortions: b.freezerPortions, freezes: b.freezes,
                                  nutrition: b.nutrition, imageURL: b.imageURL)
            m.uid = b.uid
            m.fridgePortions = b.fridgePortions
            m.freezerPortions = b.freezerPortions
            m.events = b.events
            m.finishedAt = b.finishedAt
            context.insert(m)
            added += 1
        }
        let havePurchases = existing(GroceryPurchase.self) { $0.uid }
        for p in purchases where !havePurchases.contains(p.uid) {
            let m = GroceryPurchase(key: p.key, name: p.name, quantity: p.quantity,
                                    unit: FoodBaseUnit(rawValue: p.unitRaw) ?? .count, kind: p.kindRaw,
                                    store: p.store, price: p.price, date: p.date, operationID: p.operationID)
            m.uid = p.uid
            context.insert(m)
            added += 1
        }
        let haveExtras = existing(GroceryExtra.self) { $0.uid }
        for e in extras where !haveExtras.contains(e.uid) {
            let m = GroceryExtra(name: e.name, quantity: e.quantity, unit: FoodBaseUnit(rawValue: e.unitRaw) ?? .count,
                                 category: GroceryCategory(rawValue: e.categoryRaw) ?? .other)
            m.uid = e.uid
            m.createdAt = e.createdAt
            m.boughtAt = e.boughtAt
            context.insert(m)
            added += 1
        }
        // Setting up picks the units, which isn't the same as having chosen
        // any food preferences of your own.
        var unset = FoodPlanningPreferences()
        let units = plan.foodPlanning.unitSystem
        unset.unitSystem = units
        if plan.foodPlanningData == nil {
            plan.foodPlanning = preferences
        } else if plan.foodPlanning == unset {
            plan.foodPlanning = preferences
            plan.updateFoodPlanning { $0.unitSystem = units }
        }
        plan.updateFoodPlanning { mine in preferences.discover.restaurants.forEach { mine.discover.add($0) } }
        plan.preferredStores = FoodPreferences.clean(plan.preferredStores + preferredStores)
        plan.dislikedFoods = FoodPreferences.clean(plan.dislikedFoods + dislikedFoods)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return added
    }
}
