import Foundation

enum QuantityFormatter {
    static func string(_ quantity: Double, _ unit: FoodBaseUnit, in system: FoodUnitSystem) -> String {
        switch unit {
        case .count: return fraction(quantity)
        case .grams: return system == .metric ? metricWeight(quantity) : usWeight(quantity)
        case .milliliters: return system == .metric ? metricVolume(quantity) : usVolume(quantity)
        }
    }

    private static func metricWeight(_ g: Double) -> String {
        g >= 1000 ? "\(trim(g / 1000)) kg" : "\(Int(g.rounded())) g"
    }

    private static func metricVolume(_ ml: Double) -> String {
        ml >= 1000 ? "\(trim(ml / 1000)) L" : "\(Int(ml.rounded())) ml"
    }

    private static func usWeight(_ g: Double) -> String {
        let oz = g / 28.3495
        if oz >= 16 { return "\(trim(oz / 16)) lb" }
        return "\(fraction(oz, minimum: 0.25)) oz"
    }

    private static func usVolume(_ ml: Double) -> String {
        // Just under a tablespoon, so that one isn't shown as 3 tsp.
        if ml < 14.7 { return "\(fraction(ml / 4.92892, minimum: 0.25)) tsp" }
        if ml < 59 { return "\(fraction(ml / 14.7868, minimum: 0.5)) tbsp" }
        // Nobody measures flour in quarts, so not until there's a lot.
        if ml >= 1890 { return "\(trim(ml / 946.353)) qt" }
        let cups = fraction(ml / 236.588, minimum: 0.25)
        return "\(cups) \(["¼", "⅓", "½", "⅔", "¾", "1"].contains(cups) ? "cup" : "cups")"
    }

    private static func trim(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// Rounds to the nearest kitchen fraction.
    static func fraction(_ value: Double, minimum: Double = 0) -> String {
        let v = max(value, minimum)
        var whole = Int(v)
        let rest = v - Double(whole)
        let marks: [(Double, String)] = [(0, ""), (0.25, "¼"), (1.0 / 3, "⅓"), (0.5, "½"),
                                         (2.0 / 3, "⅔"), (0.75, "¾"), (1, "")]
        let nearest = marks.min { abs($0.0 - rest) < abs($1.0 - rest) } ?? marks[0]
        if nearest.0 == 1 { whole += 1 }
        if whole == 0 { return nearest.1.isEmpty ? "0" : nearest.1 }
        return "\(whole)\(nearest.1)"
    }

    /// "1.5 servings" without trailing noise.
    static func servings(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// What an amount is typed in. Underneath it's always grams, millilitres or a
/// count.
enum KitchenMeasure: String, CaseIterable, Identifiable {
    case cup, tbsp, tsp, oz, lb, g, ml, count
    var id: String { rawValue }

    var base: FoodBaseUnit {
        switch self {
        case .cup, .tbsp, .tsp, .ml: .milliliters
        case .oz, .lb, .g: .grams
        case .count: .count
        }
    }
    /// How much of `base` one of these is.
    var factor: Double { RecipeAmount.unit(rawValue)?.factor ?? 1 }

    /// To the hundredth, which is as far as the field shows.
    func shown(_ quantity: Double) -> Double { (quantity / factor * 100).rounded() / 100 }

    static func natural(_ quantity: Double?, _ unit: FoodBaseUnit, in system: FoodUnitSystem) -> KitchenMeasure {
        switch unit {
        case .count: return .count
        case .grams:
            guard system == .us else { return .g }
            return (quantity ?? 0) >= 453 ? .lb : .oz
        case .milliliters:
            guard system == .us else { return .ml }
            guard let quantity, quantity > 0 else { return .cup }
            return quantity < 14.7 ? .tsp : quantity < 59 ? .tbsp : .cup
        }
    }

    static func choices(in system: FoodUnitSystem) -> [KitchenMeasure] {
        system == .us ? allCases : [.g, .ml, .count, .cup, .tbsp, .tsp, .oz, .lb]
    }
}
