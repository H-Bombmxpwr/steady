import SwiftUI

/// Noom-style calorie-density buckets: green under 1 kcal/g, orange up to
/// 2.4, red above. Computed from per-100g data, or supplied by the AI for
/// described meals.
enum FoodDensity: String {
    case green, orange, red

    init?(caloriesPer100g: Double) {
        guard caloriesPer100g > 0 else { return nil }
        switch caloriesPer100g / 100 {
        case ..<1.0: self = .green
        case ..<2.4: self = .orange
        default: self = .red
        }
    }

    var color: Color {
        switch self {
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        }
    }

    var label: String {
        switch self {
        case .green: return "Green — low calorie density"
        case .orange: return "Orange — moderate calorie density"
        case .red: return "Red — high calorie density"
        }
    }
}
