import Foundation

/// Picks the USDA entry someone means by an ordinary name: "an apple" is the
/// raw one, not the candied one, and "salmon" isn't salmon salad.
enum EverydayFoods {
    /// Said about a food without making it a different one.
    private static let plain: Set<String> = [
        "nfs", "ns", "as", "to", "or", "and", "of", "the", "with", "on", "from", "for", "a", "in", "no", "not", "any", "all", "type", "fat", "added", "cooking",
        "method", "skin", "eaten", "plain", "cooked", "raw", "brewed", "regular", "medium", "size", "fresh", "whole",
        "made", "source", "fish", "without", "restaurant", "fast", "food", "coating"
    ]
    /// A way of preparing it: a little further off than the plain food.
    private static let prepared: Set<String> = ["raw", "baked", "broiled", "grilled", "roasted", "boiled", "poached", "steamed", "sauteed", "fried", "stewed", "canned",
                                                "frozen", "unsalted", "salted", "restaurant", "nonfat", "low", "reduced"]
    /// What people call something, where USDA files it under another name.
    private static let called: [String: String] = ["toast": "bread toasted", "pizza": "pizza cheese", "fries": "french fries", "oj": "orange juice", "coke": "soft drink cola", "cola": "soft drink cola", "soda": "soft drink nfs",
                                                "steak": "beef steak"]

    static func searchText(_ name: String) -> String {
        let words = name.lowercased().split(separator: " ").map(String.init)
        if let whole = called[name.lowercased()] { return whole }
        // "sourdough toast" is toasted sourdough bread; French toast is its own dish.
        if words.last == "toast", !words.contains("french") {
            var bread = Array(words.dropLast())
            if !bread.contains("bread") { bread.append("bread") }
            return (bread + ["toasted"]).joined(separator: " ")
        }
        return name
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    private static func stem(_ w: String) -> String {
        if w.count > 4, w.hasSuffix("ies") { return w.dropLast(3) + "y" }
        if w.count > 4, w.hasSuffix("oes") { return String(w.dropLast(2)) }
        return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
    }

    /// How far an entry is from what was said. Under 1 is the food itself; nil
    /// is something else.
    static func distance(_ typed: String, _ name: String) -> Double? {
        let asked = Set(words(typed).filter { !["of", "the", "a", "with", "and"].contains($0) }.map(stem))
        // "NS as to type of milk" says nothing about milk.
        let have = words(name.replacing(/NS as to [^,]*/, with: "NS"))
        guard !asked.isEmpty, asked.isSubset(of: Set(have.map(stem))) else { return nil }
        var cost = 0.0
        for word in have where !asked.contains(stem(word)) {
            if word == "raw" { cost += 0.05 } else if prepared.contains(word) { cost += 0.1 } else if !plain.contains(word) { cost += 1 }
        }
        if have.contains("ingredient") || have.contains("baby") || have.contains("toddler") { cost += 3 }
        // USDA's own entry for when no more was said. It breaks ties, but
        // doesn't turn ravioli in tomato sauce into tomato sauce.
        if cost < 1, have.contains("nfs") || name.contains("NS as to") { cost -= 0.5 }
        if name.contains("not eaten") || name.contains("no added") { cost -= 0.01 }
        return cost
    }

    static func best(for typed: String, in foods: [FoodItem]) -> (food: FoodItem, distance: Double)? {
        foods.compactMap { food in distance(typed, food.n).map { (food, $0) } }.min { $0.1 < $1.1 }
    }

    // MARK: Portions

    /// USDA's weight for "2 slices", or for "some" when no amount was given.
    static func portion(quantity: Double, unit: String?, of typed: String, in portions: [FoodItem.Portion]) -> (grams: Double, note: String)? {
        func note(_ text: String) -> String { "\(FoodMeasure.format(quantity)) × \(text)" }
        // "1 oz yields" and "guideline amount" aren't helpings.
        let real = portions.filter { p in
            !["guideline", "yield", "cubic inch", "surface inch", "oz", "topping from"].contains { p.t.lowercased().contains($0) }
        }
        func one(_ words: [String]) -> FoodItem.Portion? {
            let found = real.filter { p in
                let have = Self.words(p.t).map(stem)
                return have.first == "1" && words.contains { have.contains($0) } && (words.contains("cup") || !have.contains("cup"))
            }
            return found.first { p in !Set(Self.words(p.t)).isDisjoint(with: ["regular", "medium", "nfs", "any"]) } ?? found.first
        }
        if let unit, unit != "serving" {
            guard let p = one([unit]) else { return nil }
            return (quantity * p.g, note(String(p.t.drop { $0 == "1" || $0 == " " })))
        }
        // "3 strawberries" are three of them; "strawberries" is a helping.
        if unit == nil, quantity != 1, let last = words(typed).last {
            if let p = one([stem(last)]) ?? one(["whole", "fruit", "nut", "piece", "item"]) {
                return (quantity * p.g, note(String(p.t.drop { $0 == "1" || $0 == " " })))
            }
            // Half of "a helping" may be half of a slice of it.
            if quantity < 1 { return nil }
        }
        guard let usual = portions.first(where: { $0.t == Self.unspecified }) else { return nil }
        return (quantity * usual.g, "\(FoodMeasure.format(quantity)) × a usual helping (\(Int(usual.g.rounded())) g)")
    }

    static let unspecified = "Quantity not specified"
}
