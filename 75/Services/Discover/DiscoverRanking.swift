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

extension DiscoverContext {
    /// Gathers it from Steady's own records. Make one when Discover opens and
    /// keep it while it's open: `seen` changes as someone scrolls, and the
    /// order shouldn't.
    @MainActor
    static func make(plan: Plan, profile: UserProfile, slot: PlannedMealSlot? = nil, assignments: [MealAssignment] = [],
                     seen: [String: Date]? = nil, labsEnabled: Bool = UserDefaults.standard.bool(forKey: "labs.enabled"),
                     now: Date = Date()) -> DiscoverContext {
        let prefs = plan.foodPlanning
        var context = DiscoverContext(restrictions: FoodRestrictions(plan: plan),
                                      taste: TasteProfile(ratings: prefs.ratings, rejectedIdeas: prefs.rejectedIdeas),
                                      restaurants: prefs.discover.restaurants,
                                      bloodWork: bloodWork(plan: plan, profile: profile, labsEnabled: labsEnabled, now: now),
                                      seen: seen ?? DiscoverStore.shared.seen, now: now)
        context.slot = slot ?? nextOpenMeal(plan: plan, profile: profile, assignments: assignments, now: now)
        // A nil amount means "have enough"; a number is what's left.
        context.pantry = prefs.staples.union(prefs.pantry.filter { ($0.value.quantity ?? 1) > 0 }.keys)
        return context
    }

    /// The next breakfast, lunch or dinner still to come with nothing chosen
    /// or eaten. A snack only when no meal is left, and tomorrow after that.
    @MainActor
    static func nextOpenMeal(plan: Plan, profile: UserProfile, assignments: [MealAssignment], now: Date = Date()) -> PlannedMealSlot? {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: today) else { return nil }
        var prefs = plan.foodPlanning
        // That setting is for batch cooking. Saturday's lunch still gets eaten.
        prefs.lunchOnWorkDaysOnly = false
        let minute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        for date in [today, tomorrow] {
            let chosen = Set(assignments.filter { cal.isDate($0.date, inSameDayAs: date) && $0.status != .ateElse }.map(\.occurrenceKey))
            let open = FoodPlanningContextBuilder.slots(for: [date], meals: Set(Meal.allCases), plan: plan, profile: profile, prefs: prefs, now: now)
                .filter { !$0.isPast && !chosen.contains($0.occurrenceKey) && $0.remainingCalories * 2 > $0.calories }
                .filter { date == tomorrow || $0.minutesOfDay >= minute - 60 }
                .sorted { ($0.minutesOfDay, $0.occurrenceKey) < ($1.minutesOfDay, $1.occurrenceKey) }
            if let slot = open.first(where: { [.breakfast, .lunch, .dinner].contains($0.meal) }) ?? open.first { return slot }
        }
        return nil
    }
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

    func includes(_ card: DiscoverCard) -> Bool {
        switch self {
        case .forYou: return true
        case .videos: return card.item.kind == .video
        case .recipes: return card.item.kind == .recipe || card.item.kind == .post
        case .restaurants: return card.item.kind == .restaurant
        case .slowCooker: return card.item.isSlowCooker
        case .fitsMyDay: if case .fits = card.fit { return true } else { return false }
        case .bloodWork: return card.bloodWork != nil
        }
    }
}

enum DiscoverRanker {
    /// What to show, best first. Hides what must never be shown, then orders
    /// and labels the rest. The same input always gives the same order.
    ///
    /// Checking every ingredient takes a moment on a long feed. It touches
    /// nothing shared, so it can run off the main thread.
    static func cards(from feed: DiscoverFeed, for context: DiscoverContext, filter: DiscoverFilter = .forYou,
                      search: String = "") -> [DiscoverCard] {
        let words = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let ranked = feed.items
            .filter { item in words.allSatisfy(item.mentions) && isAllowed(item, for: context) }
            .map { card($0, for: context) }
            .filter { filter.includes($0.card) }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                let x = a.card.item.publishedAt ?? .distantPast, y = b.card.item.publishedAt ?? .distantPast
                return x != y ? x > y : a.card.id < b.card.id
            }
        return varied(ranked.map(\.card))
    }

    // MARK: Never shown

    static func isAllowed(_ item: DiscoverItem, for context: DiscoverContext) -> Bool {
        if item.isExpired(at: context.now) || context.taste.rejects(item.title) { return false }
        let limits = context.restrictions
        if limits.conflict(in: [item.title] + (item.ingredients ?? [])) != nil { return false }
        if item.kind == .restaurant {
            // Chains don't publish ingredients with their news. These stay,
            // and say to check.
            return context.restaurants.contains { !$0.isMuted && $0.isSamePlace(as: item.chain) }
        }
        // With an allergy or a diet set, a dish whose ingredients aren't all
        // known can't be vouched for.
        return item.knowsIngredients || (limits.allergies.isEmpty && limits.diets.isEmpty)
    }

    // MARK: Order and reasons

    /// Points for one thing about a dish, and the words for it when it's worth
    /// saying. A view count is YouTube's own number: it's shown, and never
    /// counted here.
    private static func card(_ item: DiscoverItem, for context: DiscoverContext) -> (card: DiscoverCard, score: Double) {
        var score = 0.0
        var reasons: [(weight: Double, text: String)] = []
        func add(_ points: Double, _ text: String? = nil) {
            score += points
            if let text { reasons.append((points, text)) }
        }

        let (fit, points, short) = self.fit(item, for: context)
        add(points)
        if let short { score -= 8; reasons.append((3, "\(short) g short on protein")) }

        let n = item.nutrition
        switch context.slot?.role {
        case "pre-workout":
            if let carbs = n?.carbs, let fat = n?.fat {
                if carbs >= 30, fat <= 12, (n?.fiber ?? 0) <= 6 { add(12, "Light before training") }
                else if fat > 20 || (n?.fiber ?? 0) > 10 { add(-12) }
            }
        case "recovery":
            if let carbs = n?.carbs, let protein = n?.protein, carbs >= 40, protein >= 20 { add(12, "Carbs and protein after training") }
        default: break
        }

        let keys = item.groceryKeys
        if let loved = context.taste.loved.last(where: { isLike(item, keys: keys, $0) }) { add(15, "Like \(loved.recipeName), which you loved") }

        let have = keys.intersection(context.pantry).count
        if have >= 3, have * 3 >= keys.count, item.knowsIngredients {
            add(20 * Double(have) / Double(keys.count), "You have \(have) of \(keys.count) ingredients")
        }

        if let minutes = item.minutes, minutes <= 30, !item.isSlowCooker { add(5, "Ready in \(minutes) min") }

        if item.kind == .restaurant, let chain = item.chain { add(12, "New at \(chain)") }
        if let published = item.publishedAt {
            let days = max(0, context.now.timeIntervalSince(published) / 86_400)
            add(15 * max(0, 1 - days / 14), days < 7 && item.kind != .restaurant ? "New this week" : nil)
        }

        let bloodWork = context.bloodWork?.match(item)
        if bloodWork != nil { score += 20 }

        if let seen = context.seen[item.id] {
            score -= 50 * max(0, 1 - max(0, context.now.timeIntervalSince(seen)) / (30 * 86_400))
        }

        if item.kind == .restaurant, !(context.restrictions.allergies.isEmpty && context.restrictions.diets.isEmpty) {
            reasons.append((100, "Check ingredients"))
        }
        let words = reasons.enumerated().sorted { ($1.element.weight, $0.offset) < ($0.element.weight, $1.offset) }.map(\.element.text)
        return (DiscoverCard(item: item, fit: fit, reasons: words, bloodWork: bloodWork), score)
    }

    /// One portion against the meal, in calories. Over costs more than under,
    /// since a side or a second helping fixes under. The last value is the
    /// protein still missing when the calories fit.
    private static func fit(_ item: DiscoverItem, for context: DiscoverContext) -> (DiscoverCard.Fit, Double, short: Int?) {
        guard let calories = item.nutrition?.calories.map({ Int($0.rounded()) }), calories > 0 else { return (.unknown, 0, nil) }
        let aim = context.slot.map { $0.remainingCalories > 0 ? $0.remainingCalories : $0.calories } ?? 0
        // With no meal to aim at, a portion is held against an ordinary one.
        let target = aim > 0 ? aim : 600
        let name = aim > 0 ? context.mealName : "a typical meal"
        // Protein that isn't given isn't known to be short.
        let protein = item.nutrition?.protein.map { Int($0.rounded()) }
        func round10(_ n: Int) -> Int { Int((Double(n) / 10).rounded()) * 10 }
        switch PortionFit.fit(calories: calories, protein: protein ?? 0, targetCalories: target,
                              targetProtein: aim > 0 && protein != nil ? context.slot?.proteinGrams ?? 0 : 0) {
        case .good: return (.fits(name), 30, nil)
        case .lowProtein(let grams): return (.fits(name), 30, grams)
        case .over(let n): return (.over(round10(n), name), -min(40, Double(n) / 12), nil)
        case .under(let n): return (.under(round10(n), name), -min(20, Double(n) / 25), nil)
        }
    }

    private static func isLike(_ item: DiscoverItem, keys: Set<String>, _ loved: RecipeRating) -> Bool {
        TasteProfile.same(loved.recipeName, item.title)
            || keys.intersection(loved.ingredients.map(GroceryPlanner.normalize).filter { !DiscoverItem.everyday.contains($0) }).count >= 3
    }

    // MARK: Variety

    /// Keeps the order, except that the same protein, source or site doesn't
    /// come up three times running while there's anything else to show.
    static func varied(_ cards: [DiscoverCard]) -> [DiscoverCard] {
        struct Entry { let card: DiscoverCard; let traits: [String?] }
        var left = cards.map { card -> Entry in
            let kind = ProteinKind.of(title: card.item.title, ingredients: card.item.ingredients ?? [])
            return Entry(card: card, traits: [kind == .other ? nil : kind.rawValue, card.item.source.lowercased(), card.item.platform])
        }
        var out: [Entry] = []
        out.reserveCapacity(left.count)
        func repeats(_ entry: Entry) -> Int {
            guard out.count >= 2 else { return 0 }
            let a = out[out.count - 1].traits, b = out[out.count - 2].traits
            return entry.traits.indices.count { entry.traits[$0] != nil && entry.traits[$0] == a[$0] && entry.traits[$0] == b[$0] }
        }
        while !left.isEmpty {
            var best = 0, fewest = Int.max
            for (i, entry) in left.enumerated() {
                let n = repeats(entry)
                if n < fewest { best = i; fewest = n }
                if n == 0 { break }
            }
            out.append(left.remove(at: best))
        }
        return out.map(\.card)
    }
}

// MARK: - Small readings of an item

extension DiscoverContext {
    /// "dinner", "tomorrow's breakfast", "Monday's lunch".
    var mealName: String {
        guard let slot else { return "a typical meal" }
        let name = slot.label.lowercased(), cal = Calendar.current
        if cal.isDate(slot.date, inSameDayAs: now) { return name }
        if let next = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(slot.date, inSameDayAs: next) { return "tomorrow's \(name)" }
        return "\(slot.date.formatted(.dateTime.weekday(.wide)))'s \(name)"
    }
}

extension DiscoverItem {
    /// In nearly everything, so sharing them says nothing about taste.
    static let everyday: Set<String> = ["salt", "pepper", "black pepper", "water", "olive oil", "garlic", "garlic clove", "onion", "kosher salt"]

    var isSlowCooker: Bool {
        crockPot == true || title.range(of: #"\b(slow[- ]cooker|crock[- ]?pot)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func isExpired(at now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

    /// What it takes, as groceries: "1 lb ground turkey" → "ground turkey".
    /// Seasonings and water are left out, so "6 of 9" counts real things.
    var groceryKeys: Set<String> {
        Set((ingredients ?? []).compactMap(RecipeAmount.ingredient).filter { $0.category != .spices }
            .map { GroceryPlanner.normalize($0.name) }.filter { !$0.isEmpty && $0 != "water" })
    }

    func mentions(_ word: String) -> Bool {
        ([title, source, chain ?? ""] + (ingredients ?? []) + (tags ?? [])).contains { $0.localizedStandardContains(word) }
    }

    /// "1.2M views", as the platform counts them.
    var viewsText: String? {
        views.map { "\($0.formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US")))) view\($0 == 1 ? "" : "s")" }
    }
}

extension Restaurant {
    private static func words(_ name: String) -> [String] {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "['’`.]", with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// "Chipotle" and "Chipotle Mexican Grill" are one place, and so are
    /// "Wendy's" and "Wendys".
    func isSamePlace(as other: String?) -> Bool {
        let a = Self.words(name), b = Self.words(other ?? "")
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || (min(a.joined().count, b.joined().count) >= 4 && zip(a, b).allSatisfy(==))
    }
}
