import Foundation

/// How an amount of food is measured on the portion screen.
///
/// Everything is stored in grams underneath — the nutrition math is per
/// 100 g — but nobody weighs a tortilla. A serving ("1 tortilla") is the
/// default whenever the food has one; ounces are for meat; cups are for
/// rice and anything else measured by volume.
enum FoodUnit: String, CaseIterable, Identifiable {
    case serving, grams, ounces, cups

    var id: String { rawValue }

    var label: String {
        switch self {
        case .serving: "Serving"
        case .grams: "g"
        case .ounces: "oz"
        case .cups: "cup"
        }
    }

    /// Stepper increment in this unit.
    var step: Double {
        switch self {
        case .serving: 0.25
        case .grams: 5
        case .ounces: 0.5
        case .cups: 0.25
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .serving: 0.25...50
        case .grams: 1...5000
        case .ounces: 0.25...200
        case .cups: 0.125...20
        }
    }
}

enum FoodMeasure {
    static let gramsPerOunce = 28.3495

    /// A serving size: what to call one, and what it weighs.
    struct Serving: Equatable {
        let label: String       // "1 tortilla (45 g)"
        let grams: Double
        /// True when the source didn't say and this is a common-food guess.
        let guessed: Bool
    }

    // MARK: Parsing a source's serving description

    /// The gram weight in a serving description: "1 tortilla (45 g)",
    /// "45g", "2 tbsp (32 g)", "1 cup (240 ml)" (ml ≈ g). Nil when it's
    /// only a household measure.
    static func grams(inServingSize text: String?) -> Double? {
        guard let text, !text.isEmpty else { return nil }
        let pattern = #"(\d+(?:[.,]\d+)?)\s*(g|gr|grams?|ml|mL|oz)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let number = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: ".")
            let unit = ns.substring(with: match.range(at: 2)).lowercased()
            guard let value = Double(number), value > 0 else { continue }
            return unit == "oz" ? value * gramsPerOunce : value
        }
        return nil
    }

    /// How many cups a serving description is: "1 cup", "1/2 cup (120 ml)",
    /// "0.75 cups". Nil when it isn't measured in cups.
    static func cups(inServingSize text: String?) -> Double? {
        guard let text = text?.lowercased(), text.contains("cup") else { return nil }
        let pattern = #"(\d+\s*/\s*\d+|\d+(?:\.\d+)?)\s*cups?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(match.range(at: 1), in: text) else { return nil }
        let token = text[r].replacingOccurrences(of: " ", with: "")
        if let slash = token.firstIndex(of: "/") {
            guard let n = Double(token[..<slash]), let d = Double(token[token.index(after: slash)...]), d > 0 else { return nil }
            return n / d
        }
        return Double(token)
    }

    // MARK: Common foods

    private static func words(_ name: String) -> Set<String> {
        let parts = name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        var out = Set(parts)
        // Plurals match their singular: "tortillas", "eggs", "berries".
        for w in parts {
            if w.hasSuffix("ies") { out.insert(String(w.dropLast(3)) + "y") }
            if w.hasSuffix("es") { out.insert(String(w.dropLast(2))) }
            if w.hasSuffix("s") { out.insert(String(w.dropLast())) }
        }
        return out
    }

    /// Foods that come in a natural unit, for when the source gives no
    /// serving size. First match wins, so more specific entries go first.
    private static let unitFoods: [(keys: [String], label: String, grams: Double)] = [
        (["corn tortilla"], "1 tortilla", 26),
        (["tortilla", "wrap"], "1 tortilla", 45),
        (["english muffin"], "1 muffin", 57),
        (["bagel"], "1 bagel", 105),
        (["egg white"], "1 egg white", 33),
        (["egg"], "1 large egg", 50),
        (["bread", "toast"], "1 slice", 30),
        (["bun", "roll"], "1 bun", 55),
        (["pita"], "1 pita", 60),
        (["naan"], "1 naan", 90),
        (["pizza"], "1 slice", 110),
        (["bacon"], "1 slice", 10),
        (["string cheese"], "1 stick", 28),
        (["cheese slice", "american cheese"], "1 slice", 21),
        (["hot dog", "frank"], "1 hot dog", 50),
        (["sausage link"], "1 link", 45),
        (["waffle"], "1 waffle", 38),
        (["pancake"], "1 pancake", 40),
        (["muffin"], "1 muffin", 113),
        (["donut", "doughnut"], "1 donut", 60),
        (["cookie"], "1 cookie", 30),
        (["protein bar", "granola bar", "bar"], "1 bar", 60),
        (["banana"], "1 medium banana", 118),
        (["apple"], "1 medium apple", 182),
        (["orange"], "1 medium orange", 131),
        (["avocado"], "1 avocado", 150),
        (["sweet potato"], "1 medium sweet potato", 130),
        (["potato"], "1 medium potato", 173),
        (["peach"], "1 medium peach", 150),
        (["pear"], "1 medium pear", 178),
        (["kiwi"], "1 kiwi", 70),
        (["clementine", "mandarin", "cutie"], "1 clementine", 74),
        (["date"], "1 date", 24),
        (["scoop", "whey", "protein powder"], "1 scoop", 31),
    ]

    /// What one of something weighs, when the name says one: "cookie" or
    /// "chocolate chip cookie", not "cookies" and not "toast", which is
    /// counted in slices.
    static func single(_ name: String) -> (grams: Double, label: String)? {
        guard let last = name.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init),
              // The last word is the food: "chocolate chip cookie" isn't a chip.
              let (label, grams) = match(name, in: unitFoods.map { (keys: $0.keys, value: ($0.label, $0.grams)) }),
              label.split(separator: " ").contains(Substring(last)) else { return nil }
        return (grams, "\(label) (≈\(Int(grams)) g)")
    }

    /// Grams in one cup for foods measured by volume.
    private static let cupFoods: [(keys: [String], grams: Double)] = [
        (["uncooked rice", "dry rice", "raw rice"], 185),
        (["rice"], 158),
        (["oat", "oatmeal"], 81),
        (["quinoa"], 185),
        (["pasta", "spaghetti", "macaroni", "noodle", "penne"], 140),
        (["granola"], 120),
        (["cereal", "flake", "cheerio"], 35),
        (["milk", "kefir"], 245),
        (["yogurt", "yoghurt"], 245),
        (["cottage cheese"], 226),
        (["shredded cheese", "cheddar", "mozzarella"], 113),
        (["bean", "chickpea", "lentil"], 172),
        (["flour"], 125),
        (["sugar"], 200),
        (["blueberry", "raspberry", "blackberry", "berry"], 148),
        (["strawberry"], 152),
        (["grape"], 151),
        (["spinach"], 30),
        (["lettuce", "salad", "greens"], 47),
        (["broccoli"], 91),
        (["corn"], 154),
        (["pea"], 145),
        (["almond", "peanut", "cashew", "nut", "walnut"], 143),
        (["juice"], 248),
        (["soup", "broth", "chili"], 245),
        (["smoothie", "shake"], 240),
        (["water"], 237),
    ]

    private static func match<T>(_ name: String, in table: [(keys: [String], value: T)]) -> T? {
        let lower = name.lowercased()
        let ws = words(name)
        for entry in table {
            for key in entry.keys {
                let hit = key.contains(" ") ? lower.contains(key) : ws.contains(key)
                if hit { return entry.value }
            }
        }
        return nil
    }

    /// One natural serving of this food, from the source when it says, or a
    /// common-food guess when it doesn't.
    static func serving(name: String, description: String?, grams: Double?) -> Serving? {
        let g = grams ?? Self.grams(inServingSize: description)
        if let g, g > 0 {
            let desc = description?.trimmingCharacters(in: .whitespaces) ?? ""
            let label: String
            if desc.isEmpty {
                label = "1 serving (\(Int(g.rounded())) g)"
            } else if Self.grams(inServingSize: desc) != nil {
                label = desc                       // already "1 tortilla (45 g)"
            } else {
                label = "\(desc) (\(Int(g.rounded())) g)"
            }
            return Serving(label: label, grams: g, guessed: false)
        }
        // A drink or a sauce made of something isn't one of that something.
        let notUnits: Set<String> = ["juice", "smoothie", "shake", "sauce", "dressing", "soda",
                                     "drink", "jam", "jelly", "spread", "chip"]
        let table = unitFoods.map { (keys: $0.keys, value: ($0.label, $0.grams)) }
        if words(name).isDisjoint(with: notUnits), let (label, g) = match(name, in: table) {
            return Serving(label: "\(label) (≈\(Int(g)) g)", grams: g, guessed: true)
        }
        return nil
    }

    /// Grams in one cup — from the serving description when it's in cups,
    /// else from a table of common foods. Nil when nobody knows.
    static func gramsPerCup(name: String, description: String?, servingGrams: Double?) -> (grams: Double, guessed: Bool)? {
        if let cups = cups(inServingSize: description), cups > 0,
           let g = servingGrams ?? grams(inServingSize: description), g > 0 {
            return (g / cups, false)
        }
        let table = cupFoods.map { (keys: $0.keys, value: $0.grams) }
        return match(name, in: table).map { ($0, true) }
    }

    // MARK: Food kinds — whose unit habits carry over

    enum Kind: String { case meat, grain, other }

    static func kind(of name: String) -> Kind {
        let ws = words(name)
        let meat: Set<String> = ["chicken", "beef", "steak", "pork", "turkey", "ham", "salmon", "tuna",
                                 "fish", "shrimp", "lamb", "bison", "venison", "sausage", "brisket",
                                 "tilapia", "cod", "mince", "meat", "ribeye", "sirloin", "tenderloin",
                                 "thigh", "breast", "drumstick", "wing", "jerky", "chop"]
        if !ws.isDisjoint(with: meat) || name.lowercased().contains("ground ") { return .meat }
        let grain: Set<String> = ["rice", "oat", "oatmeal", "quinoa", "pasta", "spaghetti", "noodle",
                                  "macaroni", "couscous", "farro", "barley", "grits"]
        if !ws.isDisjoint(with: grain) { return .grain }
        return .other
    }

    // MARK: Remembering how you measure things

    private static let defaults = UserDefaults.standard

    private static func foodKey(_ name: String) -> String {
        "foodUnit.food." + name.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// The unit last used for this food, then for its kind (meat in ounces,
    /// rice in cups) — "other" foods don't inherit, so a tortilla stays a
    /// tortilla even if you weighed your cheese.
    static func rememberedUnit(for name: String) -> FoodUnit? {
        if let raw = defaults.string(forKey: foodKey(name)), let u = FoodUnit(rawValue: raw) { return u }
        let k = kind(of: name)
        guard k != .other, let raw = defaults.string(forKey: "foodUnit.kind." + k.rawValue) else { return nil }
        return FoodUnit(rawValue: raw)
    }

    static func remember(_ unit: FoodUnit, for name: String) {
        defaults.set(unit.rawValue, forKey: foodKey(name))
        let k = kind(of: name)
        if k != .other { defaults.set(unit.rawValue, forKey: "foodUnit.kind." + k.rawValue) }
    }

    /// "1.5", "0.25", "120" — amounts read the way you'd say them.
    static func format(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2)))
    }
}
