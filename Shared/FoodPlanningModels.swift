import Foundation
import SwiftData

// MARK: - Food planning: intent, preparation, and consumption, kept apart.
//
// The whole feature rests on these staying separate records:
//
//   SavedMeal (with recipe details)  how to make food, and what it's worth
//   MealAssignment                   food someone intends to eat at a date + meal
//   PrepSession                      cooking scheduled to produce a batch
//   PreparedBatch                    food that was actually made, and where it is
//   GroceryPurchase                  what was bought (or used up), as history
//   FoodLog                          what the Steady user actually ate
//
// Planning never writes a FoodLog. Cooking never writes a FoodLog. Only
// "Log meal" does, through `MealLoggingBridge`, and it links the two with an
// operation id so a retry can't log twice and Undo can reverse both sides.
//
// Complex value arrays are stored as JSON `Data` rather than composite
// attributes. They're immutable snapshots, they never need querying, and a
// blob migrates trivially when a field is added.

/// Amounts are stored in one base unit and converted only for display, so a
/// grocery list never has to reason about cups versus ounces.
enum FoodBaseUnit: String, Codable, CaseIterable, Hashable {
    case grams, milliliters, count

    var dimension: String {
        switch self {
        case .grams: return "mass"
        case .milliliters: return "volume"
        case .count: return "count"
        }
    }
}

enum GroceryCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case produce, protein, dairy, grains, canned, frozen, spices, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .produce: return "Produce"
        case .protein: return "Meat & Protein"
        case .dairy: return "Dairy & Eggs"
        case .grains: return "Grains & Bread"
        case .canned: return "Canned & Jarred"
        case .frozen: return "Frozen"
        case .spices: return "Oils & Spices"
        case .other: return "Other"
        }
    }
    var icon: String {
        switch self {
        case .produce: return "carrot.fill"
        case .protein: return "fish.fill"
        case .dairy: return "cup.and.saucer.fill"
        case .grains: return "basket.fill"
        case .canned: return "takeoutbag.and.cup.and.straw.fill"
        case .frozen: return "snowflake"
        case .spices: return "flame.fill"
        case .other: return "bag.fill"
        }
    }
}

/// How a dish is eaten — which matters for a work lunch with no microwave.
enum ServeStyle: String, Codable, CaseIterable, Hashable {
    case cold, reheat, either
    var label: String {
        switch self {
        case .cold: return "Eat cold"
        case .reheat: return "Reheat"
        case .either: return "Hot or cold"
        }
    }
}

/// One line of a recipe, as it's *bought*: "yellow onion", not "onion, diced".
///
/// `quantity` is nil when the source didn't give an amount we could read.
/// That row stays visible on the grocery list as something to check rather
/// than quietly turning into "1" or disappearing.
struct RecipeIngredient: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var quantity: Double?
    var unit: FoodBaseUnit
    var category: GroceryCategory
    /// Preparation words kept off the purchase name: "diced", "cooked".
    var note: String?
    /// The line exactly as the recipe wrote it, for reference.
    var originalText: String?
    /// What this ingredient is worth, once a food has been matched to it.
    /// Nil means unknown, which is different from zero.
    var food: MeasuredNutrition?

    init(id: UUID = UUID(), name: String, quantity: Double?, unit: FoodBaseUnit,
         category: GroceryCategory = .other, note: String? = nil, originalText: String? = nil,
         food: MeasuredNutrition? = nil) {
        self.food = food
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.category = category
        self.note = note
        self.originalText = originalText
    }

    var isResolved: Bool { (quantity ?? 0) > 0 }

    /// The nutrition of the amount in the recipe now. A food's numbers
    /// describe one amount, and scale from there, so typing a new amount
    /// never rounds on top of an earlier rounding.
    var nutrition: MeasuredNutrition? {
        guard let food else { return nil }
        guard let per = food.per, per > 0 else { return food }
        guard let quantity, quantity > 0 else { return nil }
        return food.scaled(by: quantity / per)
    }
}

/// Nutrition for a known amount of something, unrounded so a long ingredient
/// list doesn't add up its own rounding errors.
struct MeasuredNutrition: Codable, Hashable {
    var calories: Double
    var protein: Double
    var facts: NutritionFacts
    /// How much of the ingredient, in its own unit, the numbers describe.
    /// Nil when they're for "some", like salt to taste.
    var per: Double?
    /// What that amount weighs, when known.
    var grams: Double?
    /// "usda", "off", "barcode", "custom", "ai"...
    var source: String = "custom"
    var density: String?
    /// Only macros are known.
    var partial: Bool = false

    static let zero = MeasuredNutrition(calories: 0, protein: 0, facts: NutritionFacts())

    func scaled(by factor: Double) -> MeasuredNutrition {
        var copy = self
        copy.calories *= factor
        copy.protein *= factor
        copy.facts = facts.scaled(by: factor)
        copy.per = per.map { $0 * factor }
        copy.grams = grams.map { $0 * factor }
        return copy
    }

    static func + (a: MeasuredNutrition, b: MeasuredNutrition) -> MeasuredNutrition {
        var sum = a
        sum.calories += b.calories
        sum.protein += b.protein
        sum.facts.add(b.facts)
        sum.partial = a.partial || b.partial
        return sum
    }
}

/// Where the planned food is going to come from.
enum MealSourceKind: String, Codable, CaseIterable, Hashable {
    /// Cooked from a recipe — produces groceries and a prep session.
    case cook
    /// Already made: a portion from a prepared batch.
    case ready
    /// A saved quick meal or template, logged as is. No cooking, no groceries.
    case saved
    /// Bought ready to eat at a grocery store.
    case buy
    /// Ordered at a restaurant. Produces no groceries and no prep.
    case eatOut
    /// A placeholder: "Dinner out", "Lunch on my own".
    case open

    var label: String {
        switch self {
        case .cook: return "Cook"
        case .ready: return "Ready"
        case .saved: return "Saved"
        case .buy: return "Buy"
        case .eatOut: return "Eat out"
        case .open: return "Open"
        }
    }

    var icon: String {
        switch self {
        case .cook: return "frying.pan.fill"
        case .ready: return "checkmark.seal.fill"
        case .saved: return "bookmark.fill"
        case .buy: return "cart.fill"
        case .eatOut: return "fork.knife"
        case .open: return "circle.dashed"
        }
    }
}

/// What became of a planned meal. Selection and consumption are separate
/// facts: a planned meal is never counted as eaten until it's logged.
enum AssignmentStatus: String, Codable, Hashable {
    case planned
    case logged
    /// Ate something else; the plan was released.
    case ateElse
    /// Skipped the meal entirely.
    case skipped
}

/// Where a portion physically is.
enum PortionStorage: String, Codable, Hashable {
    case fridge, freezer, thawing, packed

    var label: String {
        switch self {
        case .fridge: return "In the fridge"
        case .freezer: return "Frozen"
        case .thawing: return "Thawing in the fridge"
        case .packed: return "Packed"
        }
    }

    var icon: String {
        switch self {
        case .fridge: return "refrigerator.fill"
        case .freezer: return "snowflake"
        case .thawing: return "drop.fill"
        case .packed: return "bag.fill"
        }
    }
}

/// One thing that happened to a batch. History is appended, never rewritten:
/// moving a cook date doesn't move the day the food was actually made.
struct BatchEvent: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, Hashable {
        case cooked, froze, thawed, packed, eaten, givenAway, discarded, adjusted, returned
    }
    var id: UUID = UUID()
    var kind: Kind
    var date: Date
    var portions: Double
    var note: String?
    /// The logging operation, for eaten portions — so Undo can find it.
    var operationID: String?
}

/// Nutrition for one serving, carried with a plan so a later edit to the
/// recipe can't rewrite what was chosen (or eaten) last week.
struct ServingNutrition: Codable, Hashable {
    var calories: Int
    var protein: Int
    var facts: NutritionFacts
    /// True when only macros are known — sodium, iron and friends are
    /// "not provided", not zero.
    var partial: Bool

    static let zero = ServingNutrition(calories: 0, protein: 0, facts: NutritionFacts(), partial: true)

    func scaled(by factor: Double) -> ServingNutrition {
        ServingNutrition(calories: Int((Double(calories) * factor).rounded()),
                         protein: Int((Double(protein) * factor).rounded()),
                         facts: facts.scaled(by: factor),
                         partial: partial)
    }
}

extension NutritionFacts: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(carbsGrams)
        hasher.combine(fatGrams)
        hasher.combine(fiberGrams)
        hasher.combine(sodiumMg)
    }
}

enum FoodJSON {
    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(T.self, from: data)
    }
}

// MARK: - Assignment

/// Food someone intends to eat at one meal on one day.
///
/// The identity of the *occasion* is this record — never the recipe. The
/// same chili on Monday and Thursday is two assignments with two portions
/// that can differ (a long training day can carry more of it).
@Model
final class MealAssignment {
    var uid: String
    /// Local calendar day (start of day).
    var date: Date
    var mealRaw: String
    /// Stable across target changes: "slot-lunch", or a role key for the
    /// engine's synthetic training slots. See `FoodOccurrence`.
    var occurrenceKey: String
    var label: String
    var windowID: String?
    var sourceRaw: String
    var recipeUID: String?
    var recipeRevision: Int = 0
    var title: String
    var restaurant: String?
    var orderNote: String?
    var sourceURL: String?
    var imageURL: String?
    /// The Steady user's own portion. Logging counts exactly this.
    var servings: Double = 1
    /// Extra portions for other people at this meal. They inflate cooking and
    /// shopping, never the user's intake.
    var householdPortions: Double = 0
    /// One serving's nutrition, snapshotted when chosen.
    var nutritionData: Data?
    /// The meal target when it was chosen, so a later change can be named.
    var targetCalories: Int = 0
    var targetProtein: Int = 0
    var pinned: Bool = false
    /// The batch reserving this meal's portion, once it's been cooked.
    var batchID: String?
    var storageRaw: String?
    var packedAt: Date?
    var statusRaw: String = AssignmentStatus.planned.rawValue
    var loggedAt: Date?
    /// The logging operation that consumed this meal.
    var operationID: String?
    var createdAt: Date = Date()
    var notes: String?

    init(date: Date, meal: Meal, occurrenceKey: String, label: String,
         source: MealSourceKind, title: String, nutrition: ServingNutrition,
         servings: Double = 1, recipeUID: String? = nil, recipeRevision: Int = 0,
         windowID: String? = nil) {
        self.uid = UUID().uuidString
        self.date = Calendar.current.startOfDay(for: date)
        self.mealRaw = meal.rawValue
        self.occurrenceKey = occurrenceKey
        self.label = label
        self.sourceRaw = source.rawValue
        self.title = title
        self.nutritionData = FoodJSON.encode(nutrition)
        self.servings = servings
        self.recipeUID = recipeUID
        self.recipeRevision = recipeRevision
        self.windowID = windowID
        self.createdAt = Date()
    }

    var meal: Meal {
        get { Meal(rawValue: mealRaw) ?? .lunch }
        set { mealRaw = newValue.rawValue }
    }

    var source: MealSourceKind {
        get { MealSourceKind(rawValue: sourceRaw) ?? .saved }
        set { sourceRaw = newValue.rawValue }
    }

    var status: AssignmentStatus {
        get { AssignmentStatus(rawValue: statusRaw) ?? .planned }
        set { statusRaw = newValue.rawValue }
    }

    var storage: PortionStorage? {
        get { storageRaw.flatMap(PortionStorage.init(rawValue:)) }
        set { storageRaw = newValue?.rawValue }
    }

    var perServing: ServingNutrition {
        get { FoodJSON.decode(ServingNutrition.self, from: nutritionData) ?? .zero }
        set { nutritionData = FoodJSON.encode(newValue) }
    }

    /// What the user's portion is worth.
    var portionNutrition: ServingNutrition { perServing.scaled(by: servings) }

    /// Portions this meal needs made: the user's plus everyone else's.
    var productionPortions: Double { servings + householdPortions }

    var isOpen: Bool { status == .planned }
}

// MARK: - Preparation

/// Cooking that's scheduled to produce one batch of one recipe.
///
/// Planned dates move; `completedAt` is when it actually happened, and
/// nothing reschedules that.
@Model
final class PrepSession {
    var uid: String
    var windowID: String?
    var plannedDate: Date
    var recipeUID: String
    var title: String
    /// Planned production, including other people's portions.
    var portions: Double
    var assignmentIDs: [String] = []
    var completedAt: Date?
    var batchID: String?
    var stepsDone: [Int] = []
    var cancelledAt: Date?
    var createdAt: Date = Date()

    init(plannedDate: Date, recipeUID: String, title: String, portions: Double,
         assignmentIDs: [String], windowID: String?) {
        self.uid = UUID().uuidString
        self.plannedDate = Calendar.current.startOfDay(for: plannedDate)
        self.recipeUID = recipeUID
        self.title = title
        self.portions = portions
        self.assignmentIDs = assignmentIDs
        self.windowID = windowID
        self.createdAt = Date()
    }

    var isOpen: Bool { completedAt == nil && cancelledAt == nil }
}

/// Food that was actually made, and where its portions are now.
@Model
final class PreparedBatch {
    var uid: String
    var recipeUID: String?
    var sessionID: String?
    var title: String
    var imageURL: String?
    var preparedAt: Date
    var portionsMade: Double
    var fridgePortions: Double
    var freezerPortions: Double
    var freezes: Bool = false
    var nutritionData: Data?
    var eventsData: Data?
    /// Set when the batch is gone: eaten, given away, or thrown out.
    var finishedAt: Date?

    init(title: String, recipeUID: String?, sessionID: String?, preparedAt: Date,
         portions: Double, freezerPortions: Double, freezes: Bool,
         nutrition: ServingNutrition, imageURL: String?) {
        self.uid = UUID().uuidString
        self.title = title
        self.recipeUID = recipeUID
        self.sessionID = sessionID
        self.preparedAt = preparedAt
        self.portionsMade = portions
        self.freezerPortions = min(portions, max(0, freezerPortions))
        self.fridgePortions = max(0, portions - min(portions, max(0, freezerPortions)))
        self.freezes = freezes
        self.nutritionData = FoodJSON.encode(nutrition)
        self.imageURL = imageURL
        self.events = [BatchEvent(kind: .cooked, date: preparedAt, portions: portions)]
    }

    var perServing: ServingNutrition {
        get { FoodJSON.decode(ServingNutrition.self, from: nutritionData) ?? .zero }
        set { nutritionData = FoodJSON.encode(newValue) }
    }

    var events: [BatchEvent] {
        get { FoodJSON.decode([BatchEvent].self, from: eventsData) ?? [] }
        set { eventsData = FoodJSON.encode(newValue) }
    }

    var remaining: Double { max(0, fridgePortions) + max(0, freezerPortions) }
    var isEmpty: Bool { remaining < 0.01 }

    /// Days since it was cooked — the fridge clock, measured from the real
    /// cook time rather than any planned date.
    func daysOld(now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: preparedAt),
                                to: calendar.startOfDay(for: now)).day ?? 0
    }

    func record(_ event: BatchEvent) {
        var all = events
        all.append(event)
        events = all
    }
}

// MARK: - Groceries

/// A purchase is history, not a checkbox: it stays true when the plan that
/// prompted it changes. "used" entries record what cooking consumed, so the
/// ledger knows what's still in the kitchen.
@Model
final class GroceryPurchase {
    var uid: String
    var key: String
    var name: String
    var quantity: Double
    var unitRaw: String
    var kindRaw: String = "bought"
    var store: String?
    var price: Double?
    var date: Date
    var operationID: String?

    init(key: String, name: String, quantity: Double, unit: FoodBaseUnit,
         kind: String = "bought", store: String? = nil, price: Double? = nil,
         date: Date = Date(), operationID: String? = nil) {
        self.uid = UUID().uuidString
        self.key = key
        self.name = name
        self.quantity = quantity
        self.unitRaw = unit.rawValue
        self.kindRaw = kind
        self.store = store
        self.price = price
        self.date = date
        self.operationID = operationID
    }

    var unit: FoodBaseUnit { FoodBaseUnit(rawValue: unitRaw) ?? .count }
    var isUse: Bool { kindRaw == "used" }
}

/// Something on the list that no recipe asked for: coffee, paper towels.
/// Kept apart from recipe demand so swapping a meal never deletes it.
@Model
final class GroceryExtra {
    var uid: String
    var name: String
    var quantity: Double
    var unitRaw: String
    var categoryRaw: String
    var createdAt: Date
    var boughtAt: Date?

    init(name: String, quantity: Double = 1, unit: FoodBaseUnit = .count,
         category: GroceryCategory = .other) {
        self.uid = UUID().uuidString
        self.name = name
        self.quantity = quantity
        self.unitRaw = unit.rawValue
        self.categoryRaw = category.rawValue
        self.createdAt = Date()
    }

    var unit: FoodBaseUnit { FoodBaseUnit(rawValue: unitRaw) ?? .count }
    var category: GroceryCategory { GroceryCategory(rawValue: categoryRaw) ?? .other }
}

// MARK: - Planning window

/// A stretch of dates someone planned at once: three work lunches, or a
/// week. Not tied to seven days, and not the same thing as Steady's `Plan`
/// (which owns the whole fitness programme).
@Model
final class MealPlanWindow {
    var uid: String
    var startDate: Date
    var endDate: Date
    var statusRaw: String = "active"
    var revision: Int = 1
    var mealsRaw: [String] = []
    var cookTimesData: Data?
    var note: String = ""
    var warnings: [String] = []
    /// recipe uid → other dishes that could fill the same role.
    var alternativesData: Data?
    var createdAt: Date = Date()
    var reviewed: Bool = false
    /// The day the first batches get cooked — the plan's shop-and-cook day.
    var prepDate: Date?
    /// Cooking for other people too, for this plan.
    var householdPortions: Double = 0

    init(startDate: Date, endDate: Date, meals: [Meal], note: String = "") {
        self.uid = UUID().uuidString
        self.startDate = Calendar.current.startOfDay(for: startDate)
        self.endDate = Calendar.current.startOfDay(for: endDate)
        self.mealsRaw = meals.map(\.rawValue)
        self.note = note
        self.createdAt = Date()
    }

    var meals: [Meal] { mealsRaw.compactMap(Meal.init(rawValue:)) }

    var cookTimes: [String: Int] {
        get { FoodJSON.decode([String: Int].self, from: cookTimesData) ?? [:] }
        set { cookTimesData = FoodJSON.encode(newValue) }
    }

    var alternatives: [String: [RecipeIdea]] {
        get { FoodJSON.decode([String: [RecipeIdea]].self, from: alternativesData) ?? [:] }
        set { alternativesData = FoodJSON.encode(newValue) }
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= startDate && day <= endDate
    }
}

/// A dish idea that isn't a recipe yet: a catalog entry, an alternative, a
/// swap option. Written up into a full recipe only when chosen.
struct RecipeIdea: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var why: String
    var calories: Int?
    var protein: Int?
    var minutes: Int?
    var sourceName: String?
    var sourceURL: String?
    var imageURL: String?
    var ingredients: [String]?
    /// The source lists more than is here, so it can't be vouched for.
    var partialIngredients: Bool? = nil
    var crockPot: Bool?
    var tags: [String]?
    /// "trending", "allTime", "crockPot", nil for an alternative.
    var list: String?
    /// A saved recipe this option points at, when it came from the library.
    var recipeUID: String?
    /// When its source posted it, if the source says.
    var publishedAt: Date?
}
