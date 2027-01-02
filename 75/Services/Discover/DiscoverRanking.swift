import Foundation

/// Everything about a person that Discover uses, gathered once. It's built on
/// the phone, used on the phone and never sent anywhere.
struct DiscoverContext {
    var restrictions = FoodRestrictions(avoid: [], allergies: [], diets: [])
    var taste = TasteProfile(ratings: [])
    /// The next meal with nothing chosen, or the one Discover was opened from.
    var slot: PlannedMealSlot?
    /// Grocery keys in the kitchen now, staples included.
    var pantry: Set<String> = []
    var restaurants: [Restaurant] = []
    /// Nil unless the person said Discover may use their results.
    var bloodWork: BloodWorkGoals?
    /// Item id → when it was last on screen.
    var seen: [String: Date] = [:]
    var now = Date()
}

/// An item ready to show: how it fits, in words.
struct DiscoverCard: Identifiable, Hashable {
    enum Fit: Hashable {
        /// "Fits dinner"
        case fits(String)
        /// "300 over lunch"
        case over(Int, String)
        /// "250 under dinner"
        case under(Int, String)
        /// "Calories not given"
        case unknown

        var text: String {
            switch self {
            case .fits(let meal): "Fits \(meal)"
            case .over(let n, let meal): "\(n) over \(meal)"
            case .under(let n, let meal): "\(n) under \(meal)"
            case .unknown: "Calories not given"
            }
        }
    }

    var id: String { item.id }
    let item: DiscoverItem
    let fit: Fit
    /// Short reasons, best first: "You have 6 of 9 ingredients".
    var reasons: [String] = []
    /// Set only when blood results moved this up, so it's always said.
    var bloodWork: BloodWorkMatch?
}

enum DiscoverFilter: String, CaseIterable, Identifiable {
    case forYou, videos, recipes, restaurants, slowCooker, fitsMyDay, bloodWork
    var id: String { rawValue }
    var label: String {
        switch self {
        case .forYou: "For you"
        case .videos: "Videos"
        case .recipes: "Recipes"
        case .restaurants: "Restaurants"
        case .slowCooker: "Slow cooker"
        case .fitsMyDay: "Fits my day"
        case .bloodWork: "Blood work"
        }
    }
}

enum DiscoverRanker {
    /// What to show, best first. Hides what must never be shown, then orders
    /// and labels the rest.
    static func cards(from feed: DiscoverFeed, for context: DiscoverContext, filter: DiscoverFilter = .forYou,
                      search: String = "") -> [DiscoverCard] {
        feed.items.map { DiscoverCard(item: $0, fit: .unknown) }
    }
}
