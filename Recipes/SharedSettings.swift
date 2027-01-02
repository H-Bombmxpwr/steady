import Foundation

/// What the share sheet needs to know from the app. It runs as its own
/// process and can't read the app's settings, so the app leaves a copy in the
/// App Group whenever it opens or closes.
enum SharedSettings {
    static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")
    static var store: UserDefaults { UserDefaults(suiteName: appGroupID) ?? .standard }

    /// What happens when a recipe is shared to Steady.
    enum ShareStyle: String, CaseIterable, Identifiable {
        case review, later
        var id: String { rawValue }
        var label: String {
            switch self {
            case .review: return "Review it right there"
            case .later: return "Save it for later"
            }
        }
        var detail: String {
            switch self {
            case .review: return "The recipe is read in the share sheet. Check it, change it and save it without leaving the app you're in."
            case .later: return "One tap and you're back. The recipe waits under To Review in Saved meals & recipes."
            }
        }
    }

    static let shareStyleKey = "recipes.shareStyle"
    static var shareStyle: ShareStyle {
        get { store.string(forKey: shareStyleKey).flatMap { ShareStyle(rawValue: $0) } ?? .review }
        set { store.set(newValue.rawValue, forKey: shareStyleKey) }
    }

    private static let restrictionsKey = "recipes.restrictions"
    private struct Restrictions: Codable { var avoid, allergies, diets: [String] }

    /// Allergies and diet, so the share sheet can warn about them too.
    static var restrictions: FoodRestrictions {
        guard let saved = store.data(forKey: restrictionsKey).flatMap({ try? JSONDecoder().decode(Restrictions.self, from: $0) })
        else { return FoodRestrictions(avoid: [], allergies: [], diets: []) }
        return FoodRestrictions(avoid: saved.avoid, allergies: saved.allergies, diets: Set(saved.diets))
    }

    private static let unitsKey = "recipes.units"
    static var units: FoodUnitSystem { store.string(forKey: unitsKey).flatMap { FoodUnitSystem(rawValue: $0) } ?? FoodPlanningPreferences().unitSystem }

    /// The recipe books there are, so the share sheet can offer them.
    static let booksKey = "recipes.books"
    static var books: [String] {
        get { store.stringArray(forKey: booksKey) ?? [] }
        set { store.set(newValue, forKey: booksKey) }
    }

    /// Called by the app. Someone's own key goes to the App Group only while
    /// AI is on; turning AI off takes the copy away. Without one, the share
    /// sheet gets the shared key for itself.
    static func publish(restrictions r: FoodRestrictions?, units: FoodUnitSystem? = nil) {
        guard !isExtension else { return }
        let key = AIFoodEstimator.isOn ? AIFoodEstimator.ownKey : ""
        if key.isEmpty { store.removeObject(forKey: AIFoodEstimator.apiKeyKey) } else { store.set(key, forKey: AIFoodEstimator.apiKeyKey) }
        store.set(AIFoodEstimator.isOn, forKey: AIFoodEstimator.onKey)
        store.set(UserDefaults.standard.bool(forKey: AIFoodEstimator.accurateModelKey), forKey: AIFoodEstimator.accurateModelKey)
        if let units { store.set(units.rawValue, forKey: unitsKey) }
        if let r, let data = try? JSONEncoder().encode(Restrictions(avoid: r.avoid, allergies: r.allergies, diets: r.diets.sorted())) {
            store.set(data, forKey: restrictionsKey)
        }
    }
}
