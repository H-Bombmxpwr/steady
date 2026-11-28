import Foundation

// MARK: - Inputs

/// One ingredient's worth of demand from planned production.
struct GroceryDemand: Hashable {
    let key: String
    let name: String
    let category: GroceryCategory
    /// Nil = the recipe didn't say how much. Kept as an unresolved row.
    let quantity: Double?
    let unit: FoodBaseUnit
    let usedIn: String
}

/// One thing to buy, merged across every recipe and extra that needs it.
///
/// Three quantities are kept distinct, per unit:
///   needed  — what the plan's uncooked production asks for
///   covered — what's already in the kitchen (pantry + purchases not yet used)
///   toBuy   — needed − covered, never negative
/// Package rounding happens after that subtraction and never touches recipe
/// nutrition. Incompatible units (grams and a count of the same thing) stay
/// side by side rather than being guessed into each other.
struct GroceryLine: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let category: GroceryCategory
    let needed: [FoodBaseUnit: Double]
    let pantry: [FoodBaseUnit: Double]
    let purchased: [FoodBaseUnit: Double]
    let toBuy: [FoodBaseUnit: Double]
    /// Bought beyond what's needed now — food to keep for another meal.
    let surplus: [FoodBaseUnit: Double]
    /// Marked "have enough", with no amount.
    let haveAll: Bool
    let isStaple: Bool
    /// Ingredient lines that came without a readable amount.
    let unresolved: Int
    let usedIn: [String]
    let extraID: String?

    var isExtra: Bool { extraID != nil }
    var isCovered: Bool { haveAll || (toBuy.values.allSatisfy { $0 < 0.0001 } && unresolved == 0) }
    var hasPurchases: Bool { purchased.values.contains { $0 > 0.0001 } }
    var hasSurplus: Bool { surplus.values.contains { $0 > 0.0001 } }

    func text(_ amounts: [FoodBaseUnit: Double], _ system: FoodUnitSystem) -> String {
        [FoodBaseUnit.count, .grams, .milliliters].compactMap { unit in
            guard let value = amounts[unit], value > 0.0001 else { return nil }
            return QuantityFormatter.string(value, unit, in: system)
        }.joined(separator: " + ")
    }

    func toBuyText(_ system: FoodUnitSystem) -> String {
        let main = text(toBuy, system)
        if unresolved > 0 {
            let check = unresolved == 1 ? "1 amount to check" : "\(unresolved) amounts to check"
            return main.isEmpty ? check : "\(main) + \(check)"
        }
        return main
    }
}

// MARK: - Compiler

enum GroceryPlanner {
    /// Builds the list:
    ///
    ///   ingredients for uncooked planned production
    ///   + deliberate extras
    ///   − compatible pantry quantities
    ///   − purchases not yet used by cooking
    ///   = still to buy
    static func lines(demand: [GroceryDemand],
                      extras: [GroceryExtra],
                      pantry: [String: PantryEntry],
                      staples: Set<String>,
                      purchases: [GroceryPurchase]) -> [GroceryLine] {
        struct Partial {
            var name: String
            var category: GroceryCategory
            var needed: [FoodBaseUnit: Double] = [:]
            var unresolved = 0
            var usedIn: [String] = []
            var extraID: String?
        }
        var merged: [String: Partial] = [:]
        var order: [String] = []

        for item in demand {
            let key = item.key.isEmpty ? normalize(item.name) : item.key
            guard !key.isEmpty else { continue }
            if merged[key] == nil { order.append(key) }
            var partial = merged[key] ?? Partial(name: item.name, category: item.category)
            if let quantity = item.quantity, quantity > 0, quantity.isFinite {
                partial.needed[item.unit, default: 0] += quantity
            } else {
                partial.unresolved += 1
            }
            if !partial.usedIn.contains(item.usedIn) { partial.usedIn.append(item.usedIn) }
            merged[key] = partial
        }
        for extra in extras where extra.boughtAt == nil {
            // Extras keep their own row so a recipe swap can never eat them.
            let key = "extra:" + extra.uid
            order.append(key)
            var partial = Partial(name: extra.name, category: extra.category)
            partial.needed[extra.unit] = max(0, extra.quantity)
            partial.extraID = extra.uid
            merged[key] = partial
        }

        // The ledger: bought minus used, per key and unit.
        var ledger: [String: [FoodBaseUnit: Double]] = [:]
        for purchase in purchases {
            let sign = purchase.isUse ? -1.0 : 1.0
            ledger[purchase.key, default: [:]][purchase.unit, default: 0] += sign * purchase.quantity
        }

        // Bought for a plan that no longer needs it: keep it visible as food
        // on hand rather than letting the purchase silently disappear.
        var names: [String: String] = [:]
        for purchase in purchases where !purchase.isUse { names[purchase.key] = purchase.name }
        for (key, amounts) in ledger where merged[key] == nil && amounts.values.contains(where: { $0 > 0.0001 }) {
            order.append(key)
            merged[key] = Partial(name: names[key] ?? key, category: .other)
        }

        return order.compactMap { key -> GroceryLine? in
            guard let partial = merged[key] else { return nil }
            let entry = pantry[key]
            let isStaple = staples.contains(key)
            let haveAll = isStaple || (entry != nil && entry?.quantity == nil)
            var pantryAmounts: [FoodBaseUnit: Double] = [:]
            if let entry, let quantity = entry.quantity, let unit = entry.unit {
                pantryAmounts[unit] = max(0, quantity)
            }
            let bought = (ledger[key] ?? [:]).mapValues { max(0, $0) }
            var toBuy: [FoodBaseUnit: Double] = [:]
            var surplus: [FoodBaseUnit: Double] = [:]
            for unit in FoodBaseUnit.allCases {
                let need = partial.needed[unit] ?? 0
                let covered = (pantryAmounts[unit] ?? 0) + (bought[unit] ?? 0)
                var rest = haveAll ? 0 : max(0, need - covered)
                // You can't buy half a lemon — rounding happens after the
                // subtraction, so a partial count on hand still counts.
                if unit == .count, rest > 0 { rest = rest.rounded(.up) }
                if rest > 0.0001 { toBuy[unit] = rest }
                let extra = (bought[unit] ?? 0) - max(0, need - (pantryAmounts[unit] ?? 0))
                if extra > 0.0001 { surplus[unit] = extra }
            }
            let name = partial.name.prefix(1).uppercased() + partial.name.dropFirst()
            return GroceryLine(key: key, name: name, category: partial.category,
                               needed: partial.needed, pantry: pantryAmounts,
                               purchased: bought, toBuy: toBuy, surplus: surplus,
                               haveAll: haveAll, isStaple: isStaple,
                               unresolved: haveAll ? 0 : partial.unresolved,
                               usedIn: partial.usedIn, extraID: partial.extraID)
        }
        .sorted { ($0.category.label, $0.name) < ($1.category.label, $1.name) }
    }

    /// "Yellow Onions, diced" and "yellow onion" are the same purchase. "Dry
    /// rice" and "cooked rice" are not — forms that change what you buy are
    /// kept, and only preparation words after a comma or in brackets go.
    static func normalize(_ name: String) -> String {
        var head = name.split(separator: ",", maxSplits: 1).first.map(String.init) ?? name
        head = head.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        let prepWords: Set<String> = ["diced", "chopped", "minced", "sliced", "grated", "shredded",
                                      "fresh", "large", "small", "medium", "boneless", "skinless",
                                      "finely", "roughly", "thinly", "peeled", "trimmed"]
        var words = head.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9\s\-']"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !prepWords.contains($0) }
        guard let last = words.popLast() else { return "" }
        words.append(singular(last))
        let joined = words.joined(separator: " ")
        return synonyms[joined] ?? joined
    }

    private static let synonyms: [String: String] = [
        "green onion": "scallion",
        "spring onion": "scallion",
        "garbanzo bean": "chickpea",
        "cilantro leave": "cilantro",
        "coriander leave": "cilantro",
        "courgette": "zucchini",
        "aubergine": "eggplant",
        "capsicum": "bell pepper"
    ]

    private static func singular(_ word: String) -> String {
        guard word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("oes") || word.hasSuffix("ches") || word.hasSuffix("shes") { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// Plain text for sharing: what's still to buy, by store when there is one.
    static func shareText(trip: TripPlan, system: FoodUnitSystem) -> String {
        var blocks: [String] = []
        for stop in trip.stops {
            let rows = stop.items.map { "- \($0.line.name) (\($0.line.toBuyText(system)))" }
            if !rows.isEmpty { blocks.append(([stop.store] + rows).joined(separator: "\n")) }
        }
        if !trip.unassigned.isEmpty {
            let rows = trip.unassigned.map { "- \($0.name) (\($0.toBuyText(system)))" }
            blocks.append(((trip.stops.isEmpty ? [] : ["Anywhere"]) + rows).joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }
}

// MARK: - Formatting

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
        if ml < 14.8 { return "\(fraction(ml / 4.92892, minimum: 0.25)) tsp" }
        if ml < 59 { return "\(fraction(ml / 14.7868, minimum: 0.5)) tbsp" }
        if ml >= 946 { return "\(trim(ml / 946.353)) qt" }
        return "\(fraction(ml / 236.588, minimum: 0.25)) cup"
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

enum Money {
    static func string(_ value: Double, code: String, approximate: Bool = false) -> String {
        let text = value.formatted(.currency(code: code).precision(.fractionLength(value >= 100 ? 0 : 2)))
        return approximate ? "~\(text)" : text
    }

    static var localCode: String { Locale.current.currency?.identifier ?? "USD" }
}

// MARK: - Aisles

/// Puts a store's items in walking order: aisles you've noted first, by
/// number, then the order most supermarkets are laid out in.
enum AisleOrder {
    private static let layout: [GroceryCategory] = [.produce, .protein, .dairy, .grains, .canned, .spices, .other, .frozen]

    static func sorted(_ lines: [GroceryLine], aisles: [String: String]) -> [GroceryLine] {
        lines.sorted { a, b in
            let x = aisles[a.key], y = aisles[b.key]
            switch (x, y) {
            case let (x?, y?):
                let order = x.localizedStandardCompare(y)
                return order == .orderedSame ? a.name < b.name : order == .orderedAscending
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil):
                let i = layout.firstIndex(of: a.category) ?? 0, j = layout.firstIndex(of: b.category) ?? 0
                return i == j ? a.name < b.name : i < j
            }
        }
    }

    /// "7" reads as "Aisle 7"; a section someone typed, like "Back wall", stays.
    static func label(_ aisle: String) -> String {
        aisle.first?.isNumber == true ? "Aisle \(aisle)" : aisle
    }

    static func short(_ aisle: String) -> String {
        aisle.first?.isNumber == true ? "A\(aisle)" : String(aisle.prefix(8))
    }
}

// MARK: - Store selection

struct TripItem: Identifiable, Hashable {
    var id: String { line.key }
    let line: GroceryLine
    /// The estimate for what's still to buy, when there's a quote.
    let price: Double?
    let package: String?
    let basis: PriceQuote.Basis?
}

struct TripStop: Identifiable, Hashable {
    var id: String { store }
    let store: String
    let items: [TripItem]
    var subtotal: Double { items.compactMap(\.price).reduce(0, +) }
    var unpriced: Int { items.filter { $0.price == nil }.count }
}

struct TripPlan: Hashable {
    let stops: [TripStop]
    /// Items not assigned to a store: no store chosen, or nobody quoted them.
    /// They're still on the list and still count.
    let unassigned: [GroceryLine]
    /// Sum of known prices only. Never presented as the week's cost when
    /// `unpricedCount > 0`.
    let knownTotal: Double
    let unpricedCount: Int
    /// What one more stop would have saved, when the threshold ruled it out.
    let skippedSavings: Double?
    /// Stops added only because an item was pinned to a store outside the
    /// best set — so the trip exceeds the stop limit and says so.
    let forcedStops: [String]

    var isPriceComplete: Bool { unpricedCount == 0 && !stops.isEmpty }
    var itemCount: Int { stops.map(\.items.count).reduce(0, +) + unassigned.count }

    static let empty = TripPlan(stops: [], unassigned: [], knownTotal: 0, unpricedCount: 0,
                                skippedSavings: nil, forcedStops: [])
}

/// Chooses which stores to visit: as few as possible. A store is only added
/// when it carries something the others can't, or saves more than the
/// extra-stop threshold. With a handful of stores and a few stops, trying
/// every combination is exact and instant.
///
/// Adapted from EatRight with three corrections: a missing quote is "price
/// unknown", never zero cost and never "not sold"; an item pinned to a store
/// outside the winning set adds that stop explicitly (and reports it) rather
/// than quietly exceeding the limit; and with no stores at all, every item
/// stays on the list, unassigned.
enum TripOptimizer {
    static func plan(lines: [GroceryLine],
                     prices: [String: [String: PriceQuote]],
                     overrides: [String: String],
                     stores: [String],
                     primary: String?,
                     maxStops: Int,
                     extraStopThreshold: Double) -> TripPlan {
        let needed = lines.filter { !$0.isCovered }
        guard !stores.isEmpty else {
            return TripPlan(stops: [], unassigned: needed, knownTotal: 0,
                            unpricedCount: needed.count, skippedSavings: nil, forcedStops: [])
        }

        func quote(_ line: GroceryLine, at store: String) -> PriceQuote? { prices[line.key]?[store] }

        struct Candidate {
            let stores: [String]
            let missing: Int
            let cost: Double
        }

        func evaluate(_ subset: [String]) -> Candidate {
            var missing = 0
            var cost = 0.0
            for line in needed where overrides[line.key] == nil {
                let quotes = subset.compactMap { quote(line, at: $0).map { scaled($0, for: line) } }
                if let best = quotes.min() {
                    cost += best
                } else if prices[line.key]?.isEmpty == false {
                    missing += 1   // quoted elsewhere but not here
                }
            }
            return Candidate(stores: subset, missing: missing, cost: cost)
        }

        func isBetter(_ a: Candidate, than b: Candidate) -> Bool {
            if a.missing != b.missing { return a.missing < b.missing }
            let scoreA = a.cost + Double(a.stores.count - 1) * extraStopThreshold
            let scoreB = b.cost + Double(b.stores.count - 1) * extraStopThreshold
            if abs(scoreA - scoreB) > 0.001 { return scoreA < scoreB }
            if a.stores.count != b.stores.count { return a.stores.count < b.stores.count }
            // Ties go to the primary store.
            return a.stores.contains(primary ?? "") && !b.stores.contains(primary ?? "")
        }

        let limit = max(1, min(maxStops, stores.count))
        let hasAnyPrice = needed.contains { prices[$0.key]?.isEmpty == false }
        var best: Candidate
        if hasAnyPrice {
            let candidates = combinations(of: stores, upTo: limit).map(evaluate)
            best = candidates.dropFirst().reduce(candidates[0]) { isBetter($1, than: $0) ? $1 : $0 }
        } else {
            // No prices at all: one trip to the primary store.
            best = Candidate(stores: [primary.flatMap { stores.contains($0) ? $0 : nil } ?? stores[0]],
                             missing: 0, cost: 0)
        }

        let home = best.stores.contains(primary ?? "") ? primary! : best.stores[0]
        var buckets: [String: [TripItem]] = [:]
        var unassigned: [GroceryLine] = []
        var forced: [String] = []
        var total = 0.0
        var unpriced = 0

        for line in needed {
            var target: String?
            if let pinned = overrides[line.key], stores.contains(pinned) {
                target = pinned
                if !best.stores.contains(pinned), !forced.contains(pinned) { forced.append(pinned) }
            } else {
                let quotes = best.stores.compactMap { store in quote(line, at: store).map { (store, scaled($0, for: line)) } }
                if let cheapest = quotes.min(by: { $0.1 < $1.1 }) {
                    target = cheapest.0
                } else if prices[line.key]?.isEmpty != false {
                    target = home   // no price data: keep it on the main trip
                } else {
                    target = nil    // only quoted somewhere not on this trip
                }
            }
            guard let target else { unassigned.append(line); continue }
            let q = quote(line, at: target)
            let price = q.map { scaled($0, for: line) }
            if let price { total += price } else { unpriced += 1 }
            buckets[target, default: []].append(TripItem(line: line, price: price, package: q?.package, basis: q?.basis))
        }
        unpriced += unassigned.count

        let stops = (best.stores + forced).compactMap { store in
            buckets[store].map { TripStop(store: store, items: $0) }
        }.sorted { a, b in
            if a.store == home { return true }
            if b.store == home { return false }
            return a.items.count > b.items.count
        }

        var skipped: Double?
        if hasAnyPrice, best.stores.count < stores.count {
            let wider = combinations(of: stores, upTo: best.stores.count + 1)
                .filter { $0.count == best.stores.count + 1 }
                .map(evaluate)
                .filter { $0.missing <= best.missing }
            if let cheapest = wider.map(\.cost).min(), best.cost - cheapest >= 1 {
                skipped = best.cost - cheapest
            }
        }

        return TripPlan(stops: stops, unassigned: unassigned, knownTotal: total,
                        unpricedCount: unpriced, skippedSavings: skipped, forcedStops: forced)
    }

    /// A quote covers a quantity; when the list now needs a different amount,
    /// scale it rather than showing a stale total.
    static func scaled(_ quote: PriceQuote, for line: GroceryLine) -> Double {
        guard let covers = quote.coversQuantity, covers > 0 else { return quote.amount }
        let now = line.toBuy.values.reduce(0, +)
        guard now > 0 else { return 0 }
        // Never below one package's worth.
        return max(quote.amount * now / covers, quote.amount * 0.5)
    }

    private static func combinations(of stores: [String], upTo size: Int) -> [[String]] {
        var result: [[String]] = []
        func walk(_ start: Int, _ current: [String]) {
            if !current.isEmpty { result.append(current) }
            guard current.count < size else { return }
            for index in start..<stores.count { walk(index + 1, current + [stores[index]]) }
        }
        walk(0, [])
        return result
    }
}
