import Foundation

/// Everything the meal planner remembers that isn't a record of its own:
/// how often you cook, what work lunches have to survive, your stores'
/// details and aisles, what's always in the cupboard, and what you thought
/// of things you made.
///
/// Stored as one JSON blob on `Plan` and decoded leniently: every field is
/// optional on the way in, so adding a setting never makes an older blob
/// unreadable. The user's stores and exclusions are *not* duplicated here —
/// `Plan.preferredStores` and `Plan.dislikedFoods` stay the one list, and
/// this only adds detail alongside them.
struct FoodPlanningPreferences: Codable, Equatable {
    /// Times to cook each meal (Meal.rawValue) across a plan. 0 = no-cook.
    var cookTimes: [String: Int] = [:]
    /// Calendar weekdays, 1 = Sunday.
    var workDays: Set<Int> = [2, 3, 4, 5, 6]
    var lunchOnWorkDaysOnly = false
    var workHasMicrowave = true
    var workHasFridge = true
    /// Portions cooked for other people at each planned meal. Shopping and
    /// cooking scale with it; the user's own intake never does.
    var householdPortions: Double = 0
    var maxPrepMinutes = 90
    var wantsCrockPot = true
    /// Strict, checked locally as well as in the prompt.
    var allergies: [String] = []
    var diets: Set<String> = []
    var cuisines = ""
    var remindersOn = true
    var reminderHour = 19
    var reminderMinute = 30

    // Shopping
    var maxStops = 2
    var extraStopMinSavings: Double = 15
    var weeklyBudget: Double?
    var primaryStore: String?
    var stores: [StoreInfo] = []
    /// Store name → grocery key → aisle note.
    var aisles: [String: [String: String]] = [:]
    /// Grocery keys that are always in the kitchen.
    var staples: Set<String> = []
    /// What's in the kitchen now, by grocery key. A nil quantity means
    /// "have enough"; a number is a partial amount in the key's base unit.
    var pantry: [String: PantryEntry] = [:]
    /// Grocery key → store name → quote.
    var prices: [String: [String: PriceQuote]] = [:]
    var unitSystem: FoodUnitSystem = Locale.current.measurementSystem == .metric ? .metric : .us

    // Taste
    var ratings: [RecipeRating] = []
    var rejectedIdeas: [String] = []
    /// Recipe books, in the order they were made. One can be empty.
    var recipeBooks: [String] = []
    var discover = DiscoverPreferences()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FoodPlanningPreferences.defaults
        cookTimes = (try? c.decodeIfPresent([String: Int].self, forKey: .cookTimes)) ?? nil ?? d.cookTimes
        workDays = (try? c.decodeIfPresent(Set<Int>.self, forKey: .workDays)) ?? nil ?? d.workDays
        lunchOnWorkDaysOnly = (try? c.decodeIfPresent(Bool.self, forKey: .lunchOnWorkDaysOnly)) ?? nil ?? d.lunchOnWorkDaysOnly
        workHasMicrowave = (try? c.decodeIfPresent(Bool.self, forKey: .workHasMicrowave)) ?? nil ?? d.workHasMicrowave
        workHasFridge = (try? c.decodeIfPresent(Bool.self, forKey: .workHasFridge)) ?? nil ?? d.workHasFridge
        householdPortions = (try? c.decodeIfPresent(Double.self, forKey: .householdPortions)) ?? nil ?? d.householdPortions
        maxPrepMinutes = (try? c.decodeIfPresent(Int.self, forKey: .maxPrepMinutes)) ?? nil ?? d.maxPrepMinutes
        wantsCrockPot = (try? c.decodeIfPresent(Bool.self, forKey: .wantsCrockPot)) ?? nil ?? d.wantsCrockPot
        allergies = (try? c.decodeIfPresent([String].self, forKey: .allergies)) ?? nil ?? d.allergies
        diets = (try? c.decodeIfPresent(Set<String>.self, forKey: .diets)) ?? nil ?? d.diets
        cuisines = (try? c.decodeIfPresent(String.self, forKey: .cuisines)) ?? nil ?? d.cuisines
        remindersOn = (try? c.decodeIfPresent(Bool.self, forKey: .remindersOn)) ?? nil ?? d.remindersOn
        reminderHour = (try? c.decodeIfPresent(Int.self, forKey: .reminderHour)) ?? nil ?? d.reminderHour
        reminderMinute = (try? c.decodeIfPresent(Int.self, forKey: .reminderMinute)) ?? nil ?? d.reminderMinute
        maxStops = (try? c.decodeIfPresent(Int.self, forKey: .maxStops)) ?? nil ?? d.maxStops
        extraStopMinSavings = (try? c.decodeIfPresent(Double.self, forKey: .extraStopMinSavings)) ?? nil ?? d.extraStopMinSavings
        weeklyBudget = (try? c.decodeIfPresent(Double.self, forKey: .weeklyBudget)) ?? nil
        primaryStore = (try? c.decodeIfPresent(String.self, forKey: .primaryStore)) ?? nil
        stores = (try? c.decodeIfPresent([StoreInfo].self, forKey: .stores)) ?? nil ?? d.stores
        aisles = (try? c.decodeIfPresent([String: [String: String]].self, forKey: .aisles)) ?? nil ?? d.aisles
        staples = (try? c.decodeIfPresent(Set<String>.self, forKey: .staples)) ?? nil ?? d.staples
        pantry = (try? c.decodeIfPresent([String: PantryEntry].self, forKey: .pantry)) ?? nil ?? d.pantry
        prices = (try? c.decodeIfPresent([String: [String: PriceQuote]].self, forKey: .prices)) ?? nil ?? d.prices
        unitSystem = (try? c.decodeIfPresent(FoodUnitSystem.self, forKey: .unitSystem)) ?? nil ?? d.unitSystem
        ratings = (try? c.decodeIfPresent([RecipeRating].self, forKey: .ratings)) ?? nil ?? d.ratings
        rejectedIdeas = (try? c.decodeIfPresent([String].self, forKey: .rejectedIdeas)) ?? nil ?? d.rejectedIdeas
        recipeBooks = (try? c.decodeIfPresent([String].self, forKey: .recipeBooks)) ?? nil ?? d.recipeBooks
        discover = (try? c.decodeIfPresent(DiscoverPreferences.self, forKey: .discover)) ?? nil ?? d.discover
    }

    private static let defaults = FoodPlanningPreferences()

    /// The default cook count: once for lunch and dinner, no cooking for
    /// breakfast and snacks — the shape most people actually prep in.
    func timesToCook(_ meal: Meal) -> Int {
        if let times = cookTimes[meal.rawValue] { return times }
        switch meal {
        case .lunch, .dinner: return 1
        default: return 0
        }
    }

    mutating func setTimesToCook(_ times: Int, for meal: Meal) {
        cookTimes[meal.rawValue] = max(0, min(times, CookSplitLimits.maxTimes))
    }

    func isWorkDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        workDays.contains(calendar.component(.weekday, from: date))
    }

    static let dietOptions = ["Vegetarian", "Vegan", "Pescatarian", "Gluten-free",
                              "Dairy-free", "Low-carb", "Halal", "Kosher"]
}

enum CookSplitLimits {
    static let maxTimes = 7
}

enum FoodUnitSystem: String, Codable, CaseIterable, Identifiable {
    case us, metric
    var id: String { rawValue }
    var label: String { self == .us ? "US" : "Metric" }
}

struct StoreInfo: Codable, Hashable, Identifiable {
    var id: String { name.lowercased() + "|" + address }
    var name: String
    var address: String = ""
    var latitude: Double?
    var longitude: Double?
}

struct PantryEntry: Codable, Hashable {
    /// Nil = "have enough of this". Otherwise an amount in `unit`.
    var quantity: Double?
    var unitRaw: String?
    var updatedAt: Date = Date()

    var unit: FoodBaseUnit? { unitRaw.flatMap(FoodBaseUnit.init(rawValue:)) }
}

/// What something costs at one store, and how we know.
struct PriceQuote: Codable, Hashable {
    enum Basis: String, Codable, Hashable {
        /// A model's general knowledge.
        case estimate
        /// A model with web search attached. Still an estimate.
        case searched
        /// Typed in by the user from a receipt or shelf tag.
        case actual
    }
    var amount: Double
    var currency: String
    /// What to buy: "3 × 1 lb packs".
    var package: String?
    var basis: Basis
    var observedAt: Date
    /// The quantity (in the line's base unit) this price covers, so it can be
    /// rescaled when the list changes rather than silently going stale.
    var coversQuantity: Double?
}

enum Verdict: String, Codable, CaseIterable, Identifiable, Hashable {
    case loved, fine, notAgain
    var id: String { rawValue }
    var label: String {
        switch self {
        case .loved: return "Loved it"
        case .fine: return "It was fine"
        case .notAgain: return "Not again"
        }
    }
    var symbol: String {
        switch self {
        case .loved: return "heart.fill"
        case .fine: return "hand.thumbsup.fill"
        case .notAgain: return "hand.thumbsdown.fill"
        }
    }
}

/// What you thought of something after making it. Keyed by the recipe's
/// stable id when there is one, with the name as a fallback for ideas.
struct RecipeRating: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var recipeUID: String?
    var recipeName: String
    var verdict: Verdict
    /// Why not again, when given: "too much work", "not tasty"…
    var reasons: [String] = []
    var note: String?
    var ingredients: [String] = []
    var date: Date = Date()

    static let reasonOptions = ["Too much work", "Not tasty", "Too expensive",
                                "Bad for work", "Didn't keep well", "Not filling"]
}

extension Plan {
    /// Read-modify-write the planning preferences in one place.
    var foodPlanning: FoodPlanningPreferences {
        get { FoodJSON.decode(FoodPlanningPreferences.self, from: foodPlanningData) ?? FoodPlanningPreferences() }
        set { foodPlanningData = FoodJSON.encode(newValue) }
    }

    func updateFoodPlanning(_ change: (inout FoodPlanningPreferences) -> Void) {
        var prefs = foodPlanning
        change(&prefs)
        foodPlanning = prefs
    }

    /// "Not for me" on one dish. Undone by `showDish`.
    func hideDish(_ title: String) {
        updateFoodPlanning { p in
            if !p.rejectedIdeas.contains(title) { p.rejectedIdeas.append(title) }
        }
    }

    func showDish(_ title: String) {
        updateFoodPlanning { $0.rejectedIdeas.removeAll { $0 == title } }
    }

    /// Everything that must never be suggested: the existing exclusion list
    /// plus anything marked as an allergy.
    var hardFoodExclusions: [String] {
        FoodPreferences.clean(dislikedFoods + foodPlanning.allergies)
    }
}
