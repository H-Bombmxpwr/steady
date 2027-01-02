import Foundation

/// What someone's blood results mean for choosing food, by fixed rules, on the
/// phone. No AI sees them, and they don't leave it.
///
/// The results that count are the ones Steady already acts on: `NutrientGoals`
/// for cholesterol and blood sugar, `IronCoach` for iron. A normal result sets
/// no goal, and HDL never does.
struct BloodWorkGoals: Equatable {
    enum Goal: String, CaseIterable {
        case cholesterol, bloodSugar, iron

        /// "would favor …"
        var favors: [String] {
            switch self {
            case .cholesterol: ["less saturated fat", "more fiber"]
            case .bloodSugar: ["less sugar", "more fiber"]
            case .iron: ["iron-rich food with vitamin C"]
            }
        }
    }

    /// One result that set a goal: "LDL 142".
    struct Reading: Equatable {
        let goal: Goal
        /// Says so itself when the panel is over a year old.
        let text: String
        let date: Date
    }

    let readings: [Reading]
    var goals: Set<Goal> { Set(readings.map(\.goal)) }

    /// What one portion has to be. Product choices, not prescriptions: about a
    /// third of the day's limit for the two that are limits, and what food
    /// labels count as a high-fiber food or an iron-rich one.
    enum PerPortion {
        /// A third of the 13 g a day `NutrientGoals` allows with these results.
        static let saturatedFat = 4.0
        /// And no more than this share of its calories, so a small snack that's
        /// mostly butter doesn't pass.
        static let saturatedFatShare = 0.10
        /// About 20% of the daily value, the line for "high in fiber".
        static let fiber = 5.0
        /// A third of the 25 g a day allowed with these results. Sites give
        /// total sugar, which counts fruit and milk, so this is the strict way
        /// to read it.
        static let sugar = 8.0
        /// 20% of the daily value, for the few sources that state iron.
        static let iron = 3.6
    }

    private static let old: TimeInterval = 365 * 86_400

    /// Nil when no result calls for anything, so nothing is asked or changed.
    init?(lipids: LabResult?, iron: LabResult?, sex: BiologicalSex, now: Date = Date()) {
        self.init(cholesterol: lipids, bloodSugar: lipids, iron: iron, sex: sex, now: now)
    }

    /// The newest panel that measured each thing, so a glucose test last week
    /// doesn't hide the cholesterol from March.
    init?(plan: Plan, sex: BiologicalSex, now: Date = Date()) {
        let panels = plan.labs.filter { !$0.isEmpty }.sorted { $0.date < $1.date }
        self.init(cholesterol: panels.last { $0.ldl != nil || $0.triglycerides != nil },
                  bloodSugar: panels.last { $0.fastingGlucose != nil || $0.a1c != nil },
                  iron: plan.latestIronLabs, sex: sex, now: now)
    }

    private init?(cholesterol: LabResult?, bloodSugar: LabResult?, iron: LabResult?, sex: BiologicalSex, now: Date) {
        var found: [Reading] = []
        func add(_ goal: Goal, _ text: String, _ panel: LabResult) {
            let stale = now.timeIntervalSince(panel.date) > Self.old ? " (over a year old)" : ""
            found.append(Reading(goal: goal, text: text + stale, date: panel.date))
        }
        if let panel = cholesterol {
            if let v = panel.ldl, v >= NutrientGoals.highLDL { add(.cholesterol, "LDL \(Int(v))", panel) }
            if let v = panel.triglycerides, v >= NutrientGoals.highTriglycerides { add(.cholesterol, "Triglycerides \(Int(v))", panel) }
        }
        if let panel = bloodSugar {
            if let v = panel.fastingGlucose, v >= NutrientGoals.highGlucose { add(.bloodSugar, "Fasting glucose \(Int(v))", panel) }
            if let v = panel.a1c, v >= NutrientGoals.highA1C { add(.bloodSugar, "A1C \(Self.short(v))%", panel) }
        }
        if let panel = iron, let finding = IronCoach.evaluate(labs: panel, sex: sex, now: now), finding.status.steersMeals {
            // The result behind it, which isn't always ferritin.
            if let v = panel.ferritin, v < IronCoach.ferritinLow { add(.iron, "Ferritin \(Int(v))", panel) }
            else if let v = panel.hemoglobin, v < IronCoach.hemoglobinFloor(for: sex) { add(.iron, "Hemoglobin \(Self.short(v))", panel) }
            else if let v = panel.transferrinSaturation { add(.iron, "Transferrin saturation \(Int(v))%", panel) }
        }
        guard !found.isEmpty else { return nil }
        readings = found
    }

    private static func short(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

    // MARK: Saying so

    /// The newest panel behind these goals, for knowing whether to ask again.
    var panelDate: Date { readings.map(\.date).max() ?? .distantPast }

    /// "less saturated fat and more fiber"
    var favors: String {
        Goal.allCases.filter(goals.contains).flatMap(\.favors).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    /// For the card that asks: "LDL 142, Oct 3: would favor less saturated fat
    /// and more fiber."
    var question: String {
        let days = Dictionary(grouping: readings, by: \.date).sorted { $0.key > $1.key }
        return days.map { date, found in "\(found.map(\.text).joined(separator: ", ")), \(Self.day(date))" }.joined(separator: "; ") + ": would favor \(favors)."
    }

    /// For the line at the top while it's on: "Using LDL 142 from Oct 3".
    var summary: String { "Using " + readings.map { "\($0.text) from \(Self.day($0.date))" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }

    private static func day(_ date: Date) -> String {
        let recent = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(recent ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    // MARK: Matching

    /// Whether a dish suits these goals. Nil when it doesn't, and when the
    /// numbers needed to say so aren't given.
    func match(_ item: DiscoverItem) -> BloodWorkMatch? {
        let n = item.nutrition
        return match(calories: n?.calories, saturatedFat: n?.saturatedFat, fiber: n?.fiber, sugar: n?.sugar, iron: n?.iron, ingredients: item.ingredients ?? [])
    }

    /// The same check for a Cook or Buy idea. `partial` nutrition only knows
    /// the macros, so its zeros mean "not given".
    func match(_ nutrition: ServingNutrition, ingredients: [String]) -> BloodWorkMatch? {
        let f = nutrition.partial ? nil : nutrition.facts
        return match(calories: nutrition.calories > 0 ? Double(nutrition.calories) : nil, saturatedFat: f?.saturatedFatGrams, fiber: f?.fiberGrams,
                     sugar: f.map { max($0.sugarGrams, $0.addedSugarGrams) }, iron: f.flatMap { $0.ironMg > 0 ? $0.ironMg : nil }, ingredients: ingredients)
    }

    private func match(calories: Double?, saturatedFat: Double?, fiber: Double?, sugar: Double?, iron: Double?, ingredients: [String]) -> BloodWorkMatch? {
        let low = PerPortion.self
        let isLean = saturatedFat.map { fat in fat <= low.saturatedFat && (calories.map { fat * 9 <= $0 * low.saturatedFatShare } ?? true) }
        let isLowSugar = sugar.map { $0 <= low.sugar }
        // Good for one goal and bad for another isn't a dish to move up.
        if goals.contains(.cholesterol), isLean == false { return nil }
        if goals.contains(.bloodSugar), isLowSugar == false { return nil }

        var met: [Goal] = [], facts: [String] = []
        func say(_ value: Double, _ unit: String) { let text = "\(Self.short(value)) \(unit)"; if !facts.contains(text) { facts.append(text) } }
        if goals.contains(.cholesterol), isLean == true, let saturatedFat, let fiber, fiber >= low.fiber {
            met.append(.cholesterol)
            say(saturatedFat, "g saturated fat"); say(fiber, "g fiber")
        }
        if goals.contains(.bloodSugar), isLowSugar == true, let sugar, let fiber, fiber >= low.fiber {
            met.append(.bloodSugar)
            say(sugar, "g sugar"); say(fiber, "g fiber")
        }
        if goals.contains(.iron), let (source, vitaminC) = ironPair(ingredients, iron: iron, isLean: isLean) {
            met.append(.iron)
            facts.append("iron from \(source), vitamin C from \(vitaminC)")
        }
        guard !met.isEmpty else { return nil }
        let label = facts.joined(separator: ", ")
        return BloodWorkMatch(label: label.prefix(1).uppercased() + label.dropFirst(), detail: detail(for: met))
    }

    private func detail(for met: [Goal]) -> String {
        let low = PerPortion.self
        let results = readings.filter { met.contains($0.goal) }.map { "\($0.text), \($0.date.formatted(.dateTime.month(.abbreviated).day().year()))" }
        let rules = met.map { goal in
            switch goal {
            case .cholesterol: "\(Self.short(low.saturatedFat)) g of saturated fat or less and \(Self.short(low.fiber)) g of fiber or more in a portion"
            case .bloodSugar: "\(Self.short(low.sugar)) g of sugar or less and \(Self.short(low.fiber)) g of fiber or more in a portion"
            case .iron: "an iron-rich ingredient with a source of vitamin C\(goals.contains(.cholesterol) ? ", lean ones only" : "")"
            }
        }
        return """
        You chose to use these results: \(results.joined(separator: "; ")).
        Dishes move up when they have \(rules.joined(separator: "; or ")).
        This is general guidance, not medical advice. The match is made on this phone, and your results aren't sent anywhere.
        """
    }

    // MARK: Iron, by ingredient

    // Recipe sites rarely state iron, so the ingredients say it. Lean ones are
    // kept apart for when cholesterol matters too.
    private static let leanIron = ["lentil", "chickpea", "garbanzo bean", "black bean", "kidney bean", "white bean", "cannellini bean", "pinto bean", "navy bean",
                                   "great northern bean", "soybean", "edamame", "tofu", "tempeh", "spinach", "swiss chard", "mussel", "clam", "oyster", "sardine",
                                   "venison", "bison", "sirloin", "flank steak", "eye of round", "top round", "extra lean ground beef", "extra-lean ground beef", "lean ground beef", "lean beef",
                                   "fortified cereal"]
    private static let richIron = ["beef", "steak", "lamb", "liver", "turkey thigh", "chicken thigh", "dark meat"]
    private static let vitaminC = ["bell pepper", "red pepper", "green pepper", "yellow pepper", "tomato", "broccoli", "broccolini", "cauliflower", "kale", "cabbage", "brussels sprout", "orange",
                                   "lemon", "lime", "grapefruit", "strawberry", "strawberries", "kiwi", "mango", "pineapple", "papaya", "cantaloupe"]
    /// Lines that hold one of those words and aren't that food.
    private static let notFood = #"\b(beef|lamb|chicken|turkey|clam|oyster) (broth|stock|bouillon|base|juice|sauce|gravy)|\boyster (mushroom|cracker)s?|\bbeefsteak tomato(es)?|\bsteak (seasoning|sauce|rub|spice)|\b(red|lemon) pepper( flakes?| seasoning)|\bcrushed red pepper|\bblack bean sauce|\b(lemon|lime|orange) (extract|soda)"#

    /// The first of `words` found, as the recipe writes it: "tomatoes".
    private static func first(_ words: [String], in lines: [String]) -> String? {
        for line in lines {
            for word in words {
                if let found = line.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))(s|es)?\\b", options: .regularExpression) { return String(line[found]) }
            }
        }
        return nil
    }

    private func ironPair(_ ingredients: [String], iron: Double?, isLean: Bool?) -> (String, String)? {
        let lines = ingredients.map { $0.lowercased().replacingOccurrences(of: Self.notFood, with: " ", options: .regularExpression) }
        guard let c = Self.first(Self.vitaminC, in: lines) else { return nil }
        if let iron, iron < PerPortion.iron { return nil }
        let source: String?
        if goals.contains(.cholesterol) {
            // Lean has to be known here, not assumed.
            guard isLean == true else { return nil }
            source = Self.first(Self.leanIron, in: lines)
        } else {
            source = Self.first(Self.leanIron + Self.richIron, in: lines)
        }
        return source.map { ($0, c) }
    }
}

/// Why a dish was moved up because of blood results.
struct BloodWorkMatch: Hashable {
    /// "2 g saturated fat, 9 g fiber". About the food, never the person.
    let label: String
    /// The whole reason: the result, its date and the rule.
    let detail: String
}

extension DiscoverContext {
    /// The goals Discover may use: only with Lab-aware coaching on, a yes in
    /// Discover, and a result that calls for something.
    static func bloodWork(plan: Plan, profile: UserProfile, labsEnabled: Bool, now: Date = Date()) -> BloodWorkGoals? {
        guard plan.foodPlanning.discover.usesBloodWork(labsEnabled: labsEnabled) else { return nil }
        return BloodWorkGoals(plan: plan, sex: profile.sex, now: now)
    }
}
