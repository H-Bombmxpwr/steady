import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Describe Your Meal without Gemini.
///
/// Two jobs, kept apart because they need different things. Splitting "two
/// eggs, toast with butter" into foods and amounts is language, which Apple's
/// on-device model does well and a small parser does passably. What an egg
/// contains is a fact, and small models invent those, so the numbers only ever
/// come from your own log, USDA, and Open Food Facts.
enum LocalMealEstimator {

    /// One food someone said they ate, before anyone knows what's in it.
    struct Mention: Equatable {
        var name: String
        var quantity: Double
        var unit: String?      // singular: "cup", "slice"… nil = just a count
    }

    typealias Lookup = @Sendable (String) async -> [FoodItem]

    /// Itemised estimate from databases. Throws `.badResponse` when nothing
    /// in the description could be matched.
    static func breakdown(description: String, history: [FoodItem] = [],
                          useModel: Bool = true,
                          lookup: @escaping Lookup = { (try? await FoodSearchService.search($0)) ?? [] },
                          everyday: @escaping Lookup = { await FoodDataCentral.search($0, pageSize: 50, asEaten: true) })
    async throws -> AIFoodEstimator.MealBreakdown {
        var mentions: [Mention] = []
        if useModel { mentions = await modelMentions(description) }
        if mentions.isEmpty { mentions = parse(description) }
        guard !mentions.isEmpty else { throw AIFoodEstimator.EstimatorError.badResponse }

        let found = await withTaskGroup(of: (Int, FoodItem?).self) { group in
            for (i, m) in mentions.prefix(12).enumerated() {
                group.addTask {
                    if let own = best(for: m.name, in: history, own: true) { return (i, own) }
                    // Ordinary foods first; then everything, for brands and
                    // restaurants. A near miss beats nothing at all.
                    let text = EverydayFoods.searchText(m.name)
                    let near = EverydayFoods.best(for: text, in: await everyday(text))
                    if let near, near.distance < 1 { return (i, near.food) }
                    let all = await lookup(m.name)
                    if let exact = best(for: m.name, in: all, own: false), near == nil || FoodSearch.match(FoodSearch.query(m.name), name: exact.n).extra == 0 {
                        return (i, exact)
                    }
                    return (i, near?.food)
                }
            }
            var out: [Int: FoodItem] = [:]
            for await (i, item) in group { out[i] = item }
            return out
        }
        try Task.checkCancellation()

        var items: [AIFoodEstimator.MealItem] = []
        var missing: [String] = []
        for (i, m) in mentions.enumerated() {
            if let food = found[i] { items.append(item(m, food)) } else { missing.append(m.name) }
        }
        guard !items.isEmpty else { throw AIFoodEstimator.EstimatorError.badResponse }
        return AIFoodEstimator.MealBreakdown(
            items: items, assumed: "Matched to your own foods and public food databases.",
            origin: .databases, missing: missing)
    }

    // MARK: Matching

    /// The entry that is this food rather than something made with it. Generic
    /// USDA entries beat a brand nobody mentioned.
    static func best(for name: String, in items: [FoodItem], own: Bool) -> FoodItem? {
        let q = FoodSearch.query(name)
        guard !q.isEmpty else { return nil }
        let full = items.map { (item: $0, match: FoodSearch.match(q, name: $0.n)) }.filter { $0.match.all && $0.match.penalty == 0 }
        if own { return full.filter { $0.match.extra <= 1 }.min { $0.match < $1.match }?.item }
        let generic = full.filter { $0.item.src == "usda" && !$0.item.n.contains(" — ") }
        return (generic.isEmpty ? full : generic).min { $0.match < $1.match }?.item
    }

    // MARK: Amounts

    static func grams(_ m: Mention, _ food: FoodItem) -> (grams: Double, note: String) {
        let serving = FoodMeasure.serving(name: food.n, description: food.pd, grams: food.pg)
        let cup = FoodMeasure.gramsPerCup(name: food.n, description: food.pd, servingGrams: food.pg)?.grams
        func note(_ unit: String) -> String { "\(FoodMeasure.format(m.quantity)) \(unit)" }
        // "A cookie" is one cookie. USDA's usual helping of them is two.
        if m.unit == nil, m.quantity == 1, let one = FoodMeasure.single(m.name) { return (one.grams, "1 × \(one.label)") }
        // A weight is a weight; anything else, USDA may have weighed.
        if let portions = food.portions, !["g", "oz", "lb"].contains(m.unit ?? ""),
           let p = EverydayFoods.portion(quantity: m.quantity, unit: m.unit, of: m.name, in: portions) { return p }
        switch m.unit {
        case "g": return (m.quantity, note("g"))
        case "oz": return (m.quantity * FoodMeasure.gramsPerOunce, note("oz"))
        case "lb": return (m.quantity * 453.6, note("lb"))
        case "cup": return (m.quantity * (cup ?? 200), note("cup"))
        case "glass": return (m.quantity * (cup ?? 240), note("glass"))
        case "bowl": return (m.quantity * (cup ?? 200) * 1.5, note("bowl (1½ cups)"))
        case "tbsp": return (m.quantity * (cup.map { $0 / 16 } ?? 15), note("tbsp"))
        case "tsp": return (m.quantity * (cup.map { $0 / 48 } ?? 5), note("tsp"))
        case "can": return (m.quantity * 355, note("can"))
        case "handful": return (m.quantity * 30, note("handful"))
        default:
            // The typed name knows it's an egg even when the database's
            // serving is "1 cup, chopped".
            if let natural = FoodMeasure.serving(name: m.name, description: nil, grams: nil) {
                return (m.quantity * natural.grams, "\(FoodMeasure.format(m.quantity)) × \(natural.label)")
            }
            if let serving { return (m.quantity * serving.grams, "\(FoodMeasure.format(m.quantity)) × \(serving.label)") }
            // A plate of something is more than 100 g; a rich snack isn't.
            let guess: Double = food.calories(grams: 100) < 300 ? 150 : 100
            return (m.quantity * guess, "\(FoodMeasure.format(m.quantity)) × \(Int(guess)) g, a guess")
        }
    }

    private static func item(_ m: Mention, _ food: FoodItem) -> AIFoodEstimator.MealItem {
        let (g, note) = food.servingOnly
            ? (m.quantity * (food.pg ?? 100), "\(FoodMeasure.format(m.quantity)) × your usual")
            : grams(m, food)
        return AIFoodEstimator.MealItem(
            name: food.n, calories: food.calories(grams: g), proteinGrams: food.protein(grams: g),
            grams: food.servingOnly ? nil : g, facts: food.facts(grams: g),
            density: food.servingOnly ? nil : food.densityBucket?.rawValue, assumed: note)
    }

    // MARK: Splitting the sentence, without a model

    private static let units: [String: String] = [
        "g": "g", "gram": "g", "grams": "g", "oz": "oz", "ounce": "oz", "ounces": "oz",
        "lb": "lb", "lbs": "lb", "pound": "lb", "pounds": "lb", "cup": "cup", "cups": "cup",
        "tbsp": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp",
        "tsp": "tsp", "teaspoon": "tsp", "teaspoons": "tsp",
        "slice": "slice", "slices": "slice", "piece": "piece", "pieces": "piece",
        "serving": "serving", "servings": "serving", "scoop": "scoop", "scoops": "scoop",
        "glass": "glass", "glasses": "glass", "bowl": "bowl", "bowls": "bowl",
        "can": "can", "cans": "can", "handful": "handful", "handfuls": "handful"
    ]
    private static let numbers: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "dozen": 12, "half": 0.5, "couple": 2, "few": 3
    ]
    /// One food each, whatever the "and" suggests.
    private static let joined = ["mac and cheese", "macaroni and cheese", "half and half", "fish and chips",
                                 "peanut butter and jelly", "biscuits and gravy", "rice and beans"]

    static func canonicalUnit(_ text: String?) -> String? {
        text.flatMap { units[$0.lowercased().trimmingCharacters(in: .whitespaces)] }
    }

    static func parse(_ text: String) -> [Mention] {
        var t = " " + text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") + " "
        for phrase in joined { t = t.replacingOccurrences(of: phrase, with: phrase.replacingOccurrences(of: " and ", with: "_and_")) }
        t = t.replacingOccurrences(of: #"\b(i|we) (just )?(had|ate|drank)\b|\bfor (breakfast|lunch|dinner|dessert|a snack)\b"#,
                                   with: " ", options: .regularExpression)
        // Periods end sentences, but not inside "1.5".
        t = t.replacingOccurrences(of: #"\.(?!\d)"#, with: ",", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s(and|with|plus|topped with|on top of|on|&|\+)\s"#, with: " , ", options: .regularExpression)
        return t.split(whereSeparator: { ",;\n".contains($0) }).compactMap { mention(String($0)) }
    }

    private static func mention(_ chunk: String) -> Mention? {
        // "200g" → "200 g"
        let spaced = chunk.replacingOccurrences(of: #"(\d)(g|oz|lb)\b"#, with: "$1 $2", options: .regularExpression)
        var ws = spaced.split(separator: " ").map(String.init)
        var quantity: Double?
        while let w = ws.first {
            if let n = number(w) {
                // "half a cup" is a half; "a dozen" is twelve; "1 1/2" adds.
                if let q = quantity { quantity = (n < 1 && w.contains("/")) ? q + n : q * n } else { quantity = n }
            } else if !["of", "the", "some", "about", "around", "my", "another", "large", "small", "medium", "big"].contains(w) { break }
            ws.removeFirst()
        }
        var unit: String?
        if ws.count > 1, let u = units[ws[0]] {
            unit = u; ws.removeFirst()
            if ws.first == "of" { ws.removeFirst() }
        }
        let name = ws.joined(separator: " ").replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        guard name.contains(where: \.isLetter) else { return nil }
        return Mention(name: name, quantity: quantity ?? 1, unit: unit)
    }

    private static func number(_ w: String) -> Double? {
        if let n = numbers[w] ?? Double(w) { return n > 0 ? n : nil }
        let glyphs: [String: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3]
        if let g = glyphs[w] { return g }
        let bits = w.split(separator: "/").compactMap { Double($0) }
        return bits.count == 2 && w.contains("/") && bits[1] > 0 ? bits[0] / bits[1] : nil
    }

    // MARK: Splitting it with Apple's on-device model

    /// Whether this phone can use the on-device model right now.
    static var hasOnDeviceModel: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// Shown word for word on the prompts screen.
    static let modelInstructions = """
    You split a description of a meal into the separate foods eaten. \
    List each food once with how much of it there was. Use plain food \
    names a nutrition database would have. Never add foods that weren't mentioned.
    """

    private static func modelMentions(_ text: String) async -> [Mention] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions: modelInstructions)
            if let reply = try? await session.respond(to: text, generating: ParsedMeal.self) {
                return reply.content.foods.compactMap {
                    let name = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return nil }
                    return Mention(name: name, quantity: $0.quantity > 0 ? min($0.quantity, 5000) : 1,
                                   unit: canonicalUnit($0.unit))
                }
            }
        }
        #endif
        return []
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct ParsedMeal {
    @Guide(description: "Every separate food or drink mentioned")
    let foods: [ParsedFood]
}

@available(iOS 26.0, *)
@Generable
private struct ParsedFood {
    @Guide(description: "Short generic food name, such as scrambled eggs")
    let name: String
    @Guide(description: "How many of the unit; 1 when not stated")
    let quantity: Double
    @Guide(description: "One of: g, oz, lb, cup, tbsp, tsp, slice, piece, scoop, glass, bowl, can, handful, serving")
    let unit: String
}
#endif

// MARK: - Whichever route can answer

/// What the food screens call. A described meal goes to Gemini, which judges
/// portions and restaurant food better, and is worked out on this phone when
/// Gemini can't answer, AI is off, or the setting asks for it. Photos always
/// need Gemini.
enum MealEstimates {
    /// Whether described meals start on this phone. Off unless turned on.
    static let onPhoneKey = "ai.meals.onPhone"
    static var prefersPhone: Bool { UserDefaults.standard.object(forKey: onPhoneKey) as? Bool ?? false }
    static var startsOnPhone: Bool { startsOnPhone(ai: AIFoodEstimator.isOn, model: LocalMealEstimator.hasOnDeviceModel, preferred: prefersPhone) }
    static func startsOnPhone(ai: Bool, model: Bool, preferred: Bool) -> Bool { ai && model && preferred }
    /// Whether there's anything to offer when the phone's answer falls short.
    static var canAskGemini: Bool { AIFoodEstimator.isOn }

    struct Result {
        let meal: AIFoodEstimator.MealBreakdown
        /// Who worked it out: Gemini, or this phone and the databases.
        var note: String?
        /// Gemini hasn't seen it, and could be asked.
        var couldAskGemini = false
    }

    /// Nothing in it was in a food database. Not sent on by itself.
    struct NoMatch: LocalizedError {
        var errorDescription: String? { "None of that matched a food database." }
    }

    static func meal(_ description: String, photo: UIImage? = nil, fresh: Bool = false,
                     askGemini: Bool = false, history: [FoodItem]) async throws -> Result {
        if photo == nil, !askGemini, startsOnPhone {
            guard let local = try? await LocalMealEstimator.breakdown(description: description, history: history) else {
                try Task.checkCancellation()
                throw NoMatch()
            }
            return Result(meal: local, note: "Split into foods on this phone. The numbers come from your own foods and public databases, so check the portions.",
                          couldAskGemini: canAskGemini)
        }
        do {
            if let photo {
                return Result(meal: try await AIFoodEstimator.mealBreakdown(photo: photo, notes: description), note: "Gemini read your photo.")
            }
            return Result(meal: try await AIFoodEstimator.mealBreakdown(description: description, fresh: fresh), note: "Gemini worked this out from your words.")
        } catch let error as AIFoodEstimator.EstimatorError where error.isBusy || error.isOffline {
            // A photo with no words has nothing to match against a database.
            guard !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PhotoBusy(reason: error)
            }
            guard let local = try? await LocalMealEstimator.breakdown(description: description, history: history, useModel: AIFoodEstimator.isOn) else {
                try Task.checkCancellation()
                throw error
            }
            let why = !AIFoodEstimator.isOn ? "AI is off" : error.isOffline ? "You're offline" : error.lacksKey ? "Steady's shared Gemini key couldn't be reached" : "Gemini is busy"
            return Result(meal: local, note: photo == nil
                          ? "\(why), so these numbers come from your own foods and public databases. Check the portions."
                          : "\(why), so your photo wasn't read. These numbers match your words to your own foods and public databases. Check the portions.",
                          couldAskGemini: canAskGemini)
        }
    }

    /// One food by name, for Custom Food.
    static func food(_ name: String, history: [FoodItem] = []) async throws -> AIFoodEstimator.Estimate {
        do {
            return try await AIFoodEstimator.estimate(food: name)
        } catch let error as AIFoodEstimator.EstimatorError where error.isBusy {
            guard let meal = try? await LocalMealEstimator.breakdown(description: name, history: history, useModel: AIFoodEstimator.isOn) else {
                try Task.checkCancellation()
                throw error
            }
            let grams = meal.items.compactMap(\.grams).reduce(0, +)
            let calories = meal.items.reduce(0) { $0 + $1.calories }
            return AIFoodEstimator.Estimate(
                name: name, calories: calories,
                proteinGrams: meal.items.reduce(0) { $0 + $1.proteinGrams },
                grams: grams > 0 ? grams : nil,
                facts: meal.items.reduce(into: NutritionFacts()) { $0.add($1.facts) },
                density: grams > 0 ? FoodDensity(caloriesPer100g: Double(calories) / grams * 100)?.rawValue : nil,
                assumed: meal.items.compactMap { i in i.assumed.map { "\(i.name), \($0)" } }.joined(separator: "; "),
                origin: .databases)
        }
    }

    struct PhotoBusy: LocalizedError {
        let reason: AIFoodEstimator.EstimatorError
        var errorDescription: String? {
            if case .turnedOff = reason {
                return "Photos need AI, and it's off. Type what's on the plate above and it'll be matched against food databases instead."
            }
            return "Photos need Gemini, and it can't take this one right now. Type what's on the plate above and it'll be matched against food databases instead."
        }
    }
}
