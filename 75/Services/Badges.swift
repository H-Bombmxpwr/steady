import SwiftData
import SwiftUI

/// A badge you can earn, and how close you are to it.
struct Milestone: Identifiable, Equatable {
    enum Group: String, CaseIterable, Identifiable {
        case showingUp, training, goals, food, friends, weight
        var id: String { rawValue }
        var label: String {
            switch self {
            case .showingUp: "Showing up"
            case .training: "Training"
            case .goals: "Daily goals"
            case .food: "Food and cooking"
            case .friends: "Friends"
            case .weight: "Weight"
            }
        }
    }

    /// The family's name and the number: "workouts50". This is what friends
    /// are sent, so a family's name never changes.
    let id: String
    let icon: String
    let label: String
    let tint: Color
    let group: Group
    var earned: Bool
    /// How far along, 0 to 1.
    var progress: Double = 0
    /// "34 of 50".
    var soFar = ""

    /// Weight stays private: those badges can't be shared.
    var canShare: Bool { group != .weight }
    var family: String { Self.split(id).family }

    static func == (a: Milestone, b: Milestone) -> Bool { a.id == b.id && a.earned == b.earned && a.progress == b.progress }

    // MARK: Families

    private struct Family {
        let name: String
        let group: Group
        let icon: String
        let tint: Color
        let steps: [Int]
        let label: (Int) -> String
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

    /// Every family there is, both units of the ones that have two: a friend
    /// may use the other.
    private static let families: [Family] = {
        let flame = Color(hex: 0xF97316)
        return [
            Family(name: "streak", group: .showingUp, icon: "flame.fill", tint: flame, steps: [3, 7, 14, 30, 50, 75, 100, 200, 365]) { "\($0)-day streak" },
            Family(name: "tracked", group: .showingUp, icon: "checkmark.seal.fill", tint: Theme.supplementTint, steps: [7, 30, 75, 100, 200, 365]) { "\($0) days tracked" },

            Family(name: "workouts", group: .training, icon: "figure.run", tint: Theme.workoutTint, steps: [1, 10, 25, 50, 100, 250, 500]) { $0 == 1 ? "First workout" : "\($0) workouts" },
            Family(name: "miles", group: .training, icon: "figure.outdoor.cycle", tint: Theme.waterTint, steps: [26, 100, 250, 500, 1000, 2500]) { "\($0.formatted()) miles" },
            Family(name: "km", group: .training, icon: "figure.outdoor.cycle", tint: Theme.waterTint, steps: [42, 100, 250, 500, 1000, 2500, 5000]) { "\($0.formatted()) km" },
            Family(name: "lifted", group: .training, icon: "dumbbell.fill", tint: Theme.weightTint, steps: [10_000, 50_000, 100_000, 250_000, 500_000, 1_000_000]) { "\($0.formatted()) lb lifted" },
            Family(name: "liftedkg", group: .training, icon: "dumbbell.fill", tint: Theme.weightTint, steps: [5_000, 25_000, 50_000, 100_000, 250_000, 500_000]) { "\($0.formatted()) kg lifted" },
            Family(name: "records", group: .training, icon: "trophy.fill", tint: Theme.warn, steps: [1, 5, 10, 25, 50, 100]) { $0 == 1 ? "First lifting record" : "\($0) lifting records" },

            Family(name: "perfect", group: .goals, icon: "target", tint: Theme.accent, steps: [1, 7, 30, 75, 100, 200]) { $0 == 1 ? "First perfect day" : "\($0) perfect days" },
            Family(name: "protein", group: .goals, icon: "bolt.fill", tint: Theme.workoutTint, steps: [7, 30, 100, 200]) { "Protein goal, \($0) days" },
            Family(name: "water", group: .goals, icon: "drop.fill", tint: Theme.waterTint, steps: [7, 30, 100, 200]) { "Water goal, \($0) days" },
            Family(name: "photos", group: .goals, icon: "camera.fill", tint: Theme.photoTint, steps: [1, 10, 30, 75]) { $0 == 1 ? "First progress photo" : "Photos on \($0) days" },

            Family(name: "foods", group: .food, icon: "fork.knife", tint: Theme.foodTint, steps: [25, 100, 500, 1000, 2500]) { "\($0.formatted()) foods logged" },
            Family(name: "recipes", group: .food, icon: "book.closed.fill", tint: Theme.foodTint, steps: [1, 5, 25, 50]) { $0 == 1 ? "First recipe saved" : "\($0) recipes saved" },
            Family(name: "cooked", group: .food, icon: "frying.pan.fill", tint: Theme.warn, steps: [1, 5, 10, 25, 50]) { $0 == 1 ? "First batch cooked" : "\($0) batches cooked" },
            Family(name: "planned", group: .food, icon: "cart.fill", tint: Theme.accent, steps: [1, 4, 12, 26]) { $0 == 1 ? "First meal plan" : "\($0) meal plans" },

            Family(name: "friends", group: .friends, icon: "person.2.fill", tint: Theme.waterTint, steps: [1, 3, 5, 10]) { $0 == 1 ? "First friend" : "\($0) friends" },
            Family(name: "messages", group: .friends, icon: "party.popper.fill", tint: Theme.photoTint, steps: [1, 10, 50, 100]) { $0 == 1 ? "First message sent" : "\($0) messages sent" },
            Family(name: "together", group: .friends, icon: "heart.fill", tint: Theme.accent, steps: [2, 7, 14, 30]) { "\($0) perfect days together" },
            Family(name: "wins", group: .friends, icon: "trophy.fill", tint: Theme.warn, steps: [1, 3, 10, 25]) { $0 == 1 ? "First challenge won" : "\($0) challenges won" },

            Family(name: "lost", group: .weight, icon: "arrow.down.circle.fill", tint: Theme.weightTint, steps: [5, 10, 15, 20, 25]) { "\($0) lb down" },
            Family(name: "lostkg", group: .weight, icon: "arrow.down.circle.fill", tint: Theme.weightTint, steps: [2, 4, 6, 8, 10, 12]) { "\($0) kg down" },
        ]
    }()

    private static func split(_ id: String) -> (family: String, number: Int?) {
        let name = id.prefix { !$0.isNumber }
        return (String(name), Int(id.dropFirst(name.count)))
    }

    /// A friend's badge, from the ID they shared. One this version doesn't
    /// know is left out.
    static func badge(_ id: String) -> Milestone? {
        let (name, number) = split(id)
        guard let number, number > 0, let f = families.first(where: { $0.name == name }), f.group != .weight else { return nil }
        return Milestone(id: id, icon: f.icon, label: f.label(number), tint: f.tint, group: f.group, earned: true, progress: 1)
    }

    /// Every badge on offer, given how far along each family is. One in
    /// `kept` stays earned: a streak ends, but it happened.
    static func all(_ counts: [String: Double], kept: Set<String> = []) -> [Milestone] {
        families.flatMap { f -> [Milestone] in
            guard let have = counts[f.name] else { return [] }
            return f.steps.map { step in
                let id = "\(f.name)\(step)"
                let earned = have >= Double(step) || (f.group != .weight && kept.contains(id))
                return Milestone(id: id, icon: f.icon, label: f.label(step), tint: f.tint, group: f.group, earned: earned,
                                 progress: earned ? 1 : max(0, min(1, have / Double(step))),
                                 soFar: "\(Int(have).formatted()) of \(step.formatted())")
            }
        }
    }

    @MainActor static func all(plan: Plan, targets: TargetBook) -> [Milestone] {
        all(counts(plan: plan, targets: targets), kept: BadgeBook.earned)
    }

    /// For a short row: the best badge of each family, then the closest ones
    /// still to earn.
    static func highlights(_ all: [Milestone]) -> [Milestone] {
        var best: [String: Milestone] = [:], order: [String] = []
        for m in all where m.earned {
            if best[m.family] == nil { order.append(m.family) }
            best[m.family] = m
        }
        var next: [Milestone] = [], seen = Set<String>()
        for m in all where !m.earned && seen.insert(m.family).inserted { next.append(m) }
        return order.compactMap { best[$0] } + next.sorted { $0.progress > $1.progress }.prefix(3)
    }

    // MARK: Counting

    /// One walk of the log for all of it.
    @MainActor static func counts(plan: Plan, targets: TargetBook) -> [String: Double] {
        var out: [String: Double] = ["workouts": 0, "perfect": 0, "protein": 0, "water": 0, "photos": 0, "foods": 0, "tracked": 0]
        var miles = 0.0, pounds = 0.0
        for day in plan.days where day.hasActivity {
            out["tracked", default: 0] += 1
            out["workouts", default: 0] += Double(day.workouts.count)
            out["foods", default: 0] += Double(day.foods.count)
            if !day.photos.isEmpty { out["photos", default: 0] += 1 }
            for log in day.workouts {
                miles += log.recordedMiles ?? 0
                for set in log.sets where SetType(stored: set.setType) != .warmup { pounds += (set.weightLbs ?? 0) * Double(set.reps) }
            }
            let goals = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets.targets(on: day.date))
            if !goals.isEmpty, goals.allSatisfy(\.met) { out["perfect", default: 0] += 1 }
            for g in goals where g.met {
                if g.goal == .protein { out["protein", default: 0] += 1 }
                if g.goal == .water { out["water", default: 0] += 1 }
            }
        }
        // Goals nobody tracks aren't badges anyone can earn.
        for (goal, name) in [(DailyGoal.protein, "protein"), (.water, "water"), (.photo, "photos")] where !plan.enabledGoals.contains(goal) && out[name] == 0 {
            out[name] = nil
        }
        out["streak"] = Double(CalorieEngine.streakStats(plan: plan, targets: targets).current)
        out[UnitSettings.shared.distance == .km ? "km" : "miles"] = Units.shownDistance(miles)
        out[UnitSettings.shared.weight == .kg ? "liftedkg" : "lifted"] = Units.shownWeight(pounds)
        out["records"] = Double(LiftHistory.all(in: plan).reduce(0) { $0 + $1.records })
        out[UnitSettings.shared.weight == .kg ? "lostkg" : "lost"] = Units.shownWeight(max(0, plan.startHistory.mostLost ?? 0, plan.startingWeight - CalorieEngine.progressWeight(plan: plan)))

        if let context = plan.modelContext {
            let meals = (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
            out["recipes"] = Double(meals.filter { $0.inLibrary && $0.isRecipe && !$0.isReference }.count)
            out["cooked"] = Double((try? context.fetchCount(FetchDescriptor<PrepSession>(predicate: #Predicate { $0.completedAt != nil }))) ?? 0)
            out["planned"] = Double((try? context.fetchCount(FetchDescriptor<MealPlanWindow>())) ?? 0)
        }
        let social = SocialService.shared
        if social.enabled {
            out["friends"] = Double(social.friends.count)
            out["messages"] = Double(social.sentCount)
            out["together"] = Double(social.pairStreaks.values.map(\.days).max() ?? 0)
            out["wins"] = Double(social.results.filter { r in social.myID.map(r.winnerIDs.contains) ?? false }.count)
        }
        return out
    }
}

extension LiftHistory {
    /// Times the heaviest set beat every session before it. The first time
    /// doing an exercise isn't a record.
    var records: Int {
        var best: Double?, count = 0
        for top in sessions.compactMap(\.topWeight) {
            if let b = best, top > b { count += 1 }
            best = max(best ?? 0, top)
        }
        return count
    }
}

/// Badges earned so far, and when. Kept apart from the counts, which can go
/// back down.
enum BadgeBook {
    private static let earnedKey = "milestones.celebrated", datesKey = "milestones.dates", versionKey = "milestones.version"
    private static let version = 2
    private static var defaults: UserDefaults { .standard }

    static var earned: Set<String> { Set((defaults.string(forKey: earnedKey) ?? "").split(separator: ",").map(String.init)) }
    /// The day each was earned. Ones from before this was kept aren't here.
    static var dates: [String: Date] {
        (defaults.dictionary(forKey: datesKey) as? [String: String] ?? [:]).compactMapValues { DayKey.date($0) }
    }

    /// Note down what's earned, and hand back what's new. The first time, and
    /// after an update that adds badges, everything already earned goes in
    /// quietly: no confetti for months-old wins.
    static func note(_ badges: [Milestone], now: Date = Date()) -> [Milestone] {
        let known = earned
        let fresh = badges.filter { $0.earned && !known.contains($0.id) }
        let quiet = defaults.integer(forKey: versionKey) < version
        if quiet { defaults.set(version, forKey: versionKey) }
        guard !fresh.isEmpty else { return [] }
        defaults.set(known.union(fresh.map(\.id)).sorted().joined(separator: ","), forKey: earnedKey)
        guard !quiet else { return [] }
        var days = defaults.dictionary(forKey: datesKey) as? [String: String] ?? [:]
        for m in fresh { days[m.id] = DayKey.string(now) }
        defaults.set(days, forKey: datesKey)
        return fresh
    }
}
