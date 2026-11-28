import Foundation

/// The plain facts the prep calculations need about one planned meal.
struct PlannedPortion: Hashable {
    let assignmentID: String
    let date: Date
    let meal: Meal
    let recipeUID: String
    let production: Double
}

/// The plain facts about a recipe the calculations need.
struct RecipeFacts: Hashable {
    let uid: String
    let title: String
    let freezes: Bool
    let makeFresh: Bool
    let activeMinutes: Int
    let elapsedMinutes: Int
    let crockPot: Bool
}

/// A cooking session the planner proposes from planned meals.
struct SessionProposal: Hashable {
    let date: Date
    let recipeUID: String
    let title: String
    let portions: Double
    let assignmentIDs: [String]
    /// Portions that will be eaten beyond the fridge window.
    let freezerPortions: Double
    /// Eaten too late for the fridge, and the recipe doesn't freeze.
    let keepingConflicts: [String]
}

enum PrepPlanner {
    /// Cooked leftovers: USDA guidance is 3–4 days in the fridge. Planning to
    /// the cautious end keeps a late-running week inside it. A conservative
    /// planning heuristic — not a guarantee about any particular food.
    static let maxFridgeDays = 3

    /// Groups planned cook meals into sessions.
    ///
    /// A recipe gets one session that feeds as many of its meals as the
    /// fridge (or, if it freezes, the freezer) can carry. A meal that's too
    /// late for the fridge and the recipe doesn't freeze starts a fresh
    /// session the evening before, rather than pretending it will keep.
    static func proposals(portions: [PlannedPortion], recipes: [String: RecipeFacts],
                          firstCookDate: Date?, today: Date,
                          calendar: Calendar = .current) -> [SessionProposal] {
        let today = calendar.startOfDay(for: today)
        var result: [SessionProposal] = []
        let byRecipe = Dictionary(grouping: portions) { $0.recipeUID }
        for (uid, group) in byRecipe {
            guard let recipe = recipes[uid], !recipe.makeFresh else { continue }
            let sorted = group.sorted { $0.date < $1.date }
            var current: [PlannedPortion] = []
            var cookDate: Date?

            func close() {
                guard let date = cookDate, !current.isEmpty else { return }
                let late = current.filter { days(from: date, to: $0.date, calendar) > maxFridgeDays }
                let freezer = recipe.freezes ? late.map(\.production).reduce(0, +) : 0
                result.append(SessionProposal(date: date, recipeUID: uid, title: recipe.title,
                                              portions: current.map(\.production).reduce(0, +),
                                              assignmentIDs: current.map(\.assignmentID),
                                              freezerPortions: freezer,
                                              keepingConflicts: recipe.freezes ? [] : late.map(\.assignmentID)))
                current = []
                cookDate = nil
            }

            for portion in sorted {
                let day = calendar.startOfDay(for: portion.date)
                if let date = cookDate {
                    let gap = days(from: date, to: day, calendar)
                    // Freezing recipes stretch a whole plan; others restart
                    // once the fridge window runs out.
                    if !recipe.freezes && gap > maxFridgeDays { close() }
                }
                if cookDate == nil {
                    let evening = portion.meal == .dinner || portion.meal == .dessert || portion.meal == .afternoonSnack
                    let natural = evening ? day : (calendar.date(byAdding: .day, value: -1, to: day) ?? day)
                    var date = natural
                    if result.filter({ $0.recipeUID == uid }).isEmpty, let first = firstCookDate {
                        date = min(calendar.startOfDay(for: first), day)
                    }
                    cookDate = min(max(date, today), day)
                }
                current.append(portion)
            }
            close()
        }
        return result.sorted { ($0.date, $0.title) < ($1.date, $1.title) }
    }

    /// Where a just-cooked portion goes: the freezer once it would be eaten
    /// beyond the fridge window, if the recipe freezes.
    static func storage(eatOn date: Date, cookedAt: Date, freezes: Bool,
                        calendar: Calendar = .current) -> PortionStorage {
        guard freezes else { return .fridge }
        return days(from: cookedAt, to: date, calendar) > maxFridgeDays ? .freezer : .fridge
    }

    static func days(from a: Date, to b: Date, _ calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
    }
}

// MARK: - Readiness

/// What a planned meal needs next, said in words (and an icon) rather than
/// carried as one mutable boolean. Derived every time from the facts:
/// selection, purchases, sessions, batches, storage, and logging.
struct Readiness: Hashable {
    enum State: String, Hashable {
        case choose, needIngredients, readyToCook, prepScheduled, prepared, frozen,
             thawPlanned, thawing, packed, logged, needsAttention, eatingOut, open, released
    }
    let state: State
    let line: String

    var icon: String {
        switch state {
        case .choose: return "questionmark.circle"
        case .needIngredients: return "cart"
        case .readyToCook: return "frying.pan"
        case .prepScheduled: return "calendar"
        case .prepared: return "refrigerator.fill"
        case .frozen: return "snowflake"
        case .thawPlanned: return "moon.stars"
        case .thawing: return "drop.fill"
        case .packed: return "bag.fill"
        case .logged: return "checkmark.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        case .eatingOut: return "fork.knife"
        case .open: return "circle.dashed"
        case .released: return "arrow.uturn.backward.circle"
        }
    }

    var isWarning: Bool { state == .needsAttention || state == .thawPlanned }
}

enum ReadinessExplainer {
    struct Facts {
        var status: AssignmentStatus
        var source: MealSourceKind
        var date: Date
        var restaurant: String?
        var storage: PortionStorage?
        var batchAgeDays: Int?
        var batchFreezes: Bool
        var session: (date: Date, done: Bool)?
        var ingredientsCovered: Bool
        var makeFresh: Bool
        var activeMinutes: Int?
        var logRemoved: Bool
    }

    static func explain(_ f: Facts, today: Date, calendar: Calendar = .current) -> Readiness {
        let today = calendar.startOfDay(for: today)
        let daysAway = PrepPlanner.days(from: today, to: f.date, calendar)
        switch f.status {
        case .logged:
            return Readiness(state: .logged, line: f.logRemoved ? "Logged — the log entry was since removed" : "Logged")
        case .ateElse:
            return Readiness(state: .released, line: "Ate something else")
        case .skipped:
            return Readiness(state: .released, line: "Skipped")
        case .planned:
            break
        }
        switch f.source {
        case .eatOut:
            return Readiness(state: .eatingOut, line: f.restaurant.map { "Eating out · \($0)" } ?? "Eating out")
        case .open:
            return Readiness(state: .open, line: "Left open")
        case .saved:
            return Readiness(state: .prepared, line: "Ready to log")
        case .buy:
            return f.ingredientsCovered
                ? Readiness(state: .prepared, line: "Bought — ready to eat")
                : Readiness(state: .needIngredients, line: "On your grocery list")
        case .ready, .cook:
            break
        }
        if let storage = f.storage {
            if storage == .fridge, let age = f.batchAgeDays, age > PrepPlanner.maxFridgeDays + 1 {
                return Readiness(state: .needsAttention,
                                 line: "Cooked \(age) days ago — check it before eating")
            }
            switch storage {
            case .freezer:
                if daysAway <= 1 {
                    return Readiness(state: .thawPlanned, line: daysAway <= 0
                                     ? "Still frozen — thaw before eating"
                                     : "Frozen · move to the fridge tonight")
                }
                return Readiness(state: .frozen, line: "Frozen")
            case .thawing:
                return Readiness(state: .thawing, line: "Thawing in the fridge")
            case .packed:
                return Readiness(state: .packed, line: "Packed")
            case .fridge:
                return Readiness(state: .prepared, line: "Ready in the fridge")
            }
        }
        if f.makeFresh {
            let minutes = f.activeMinutes.map { " · about \($0) min" } ?? ""
            return f.ingredientsCovered
                ? Readiness(state: .readyToCook, line: "Make it fresh\(minutes)")
                : Readiness(state: .needIngredients, line: "Need ingredients · make it fresh")
        }
        if let session = f.session, !session.done {
            let sessionDay = PrepPlanner.days(from: today, to: session.date, calendar)
            if sessionDay < 0 {
                return Readiness(state: .needsAttention, line: "Prep was planned \(dayWord(sessionDay)) — not cooked yet")
            }
            if !f.ingredientsCovered {
                return Readiness(state: .needIngredients, line: "Need ingredients · cook \(dayWord(sessionDay))")
            }
            return sessionDay == 0
                ? Readiness(state: .readyToCook, line: "Ready to cook today")
                : Readiness(state: .prepScheduled, line: "Prep \(dayWord(sessionDay))")
        }
        return Readiness(state: .choose, line: "Not cooked yet")
    }

    static func dayWord(_ offset: Int) -> String {
        switch offset {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case ..<0: return "\(-offset) days ago"
        default:
            let date = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) ?? Date()
            return date.formatted(.dateTime.weekday(.wide))
        }
    }
}

// MARK: - Agenda

/// One next thing to do. Nothing here scolds: a missed prep day just stays on
/// the list while cooking it is still useful, and none of it touches a
/// streak, a ring, or a goal.
struct PrepAgendaItem: Identifiable, Hashable {
    enum Kind: String, Hashable { case shop, cook, thaw, pack, attention }
    let id: String
    let kind: Kind
    let title: String
    let detail: String
    /// Session, assignment or batch this acts on.
    let targetID: String?

    var icon: String {
        switch kind {
        case .shop: return "cart.fill"
        case .cook: return "frying.pan.fill"
        case .thaw: return "snowflake"
        case .pack: return "bag.fill"
        case .attention: return "exclamationmark.triangle.fill"
        }
    }
}
