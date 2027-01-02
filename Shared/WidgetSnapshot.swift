import Foundation
import WidgetKit

/// The precomputed numbers the widget needs but must not compute itself.
/// Widget extensions live under a ~30 MB memory cap; opening the SwiftData
/// stack (let alone walking `plan.days`, which faults every logged day plus
/// its foods/workouts/photos) can spike past that at render time and get the
/// process killed. So the APP writes this tiny snapshot — targets, streak,
/// AND today's live totals — whenever it runs, and the widget only reads it
/// back. The render path never touches the database.
/// One planned training session, just enough for a widget to name it.
struct WidgetSession: Codable, Equatable {
    var name: String
    /// `TrainingSession.skipKey`, matched against the day's skips.
    var key: String
}

struct WidgetSnapshot: Codable {
    var hasPlan = false
    var calorieBudget = 2000
    var proteinTarget = 120
    var waterGoal = 96
    var waterStep = 8
    var streak = 0
    var goalDate: Date?

    // Today's live totals + the day they belong to, so the widget can tell a
    // fresh snapshot from a stale one (app hasn't run since midnight) without
    // a fetch.
    var caloriesEaten = 0
    var protein = 0
    var waterOz = 0
    /// The same two with their fractions, for milliliters.
    var waterExact: Double? = nil
    var waterStepExact: Double? = nil
    var dayDate: Date?

    // Extra stats the large widget has room for.
    var currentWeight: Double = 0    // latest logged weight (lb)
    var startingWeight: Double = 0   // to show pounds lost
    var carbs = 0                    // today's carbs (g)
    var workoutMinutes = 0           // today's logged workout minutes
    /// The daily goals switched on (`DailyGoal` raw values), so widgets
    /// default to what this person actually tracks. Optional so snapshots
    /// cached before it existed still decode.
    var trackedGoals: [String]? = nil

    /// Workouts logged today (a checked-off session can have 0 minutes).
    var workoutCount = 0
    /// What's planned per day (`DayKey`), today through the next week, from
    /// `Plan.sessions` — the same source the app's Today card reads — so the
    /// widget names the right workout, including after midnight when the app
    /// hasn't run. Today's list is *unfiltered*; `skippedToday` says which
    /// are called off, so un-skipping can bring one back without a rebuild.
    /// Later days already have their skips applied. Nil in older caches.
    var sessionsByDay: [String: [WidgetSession]]? = nil
    var skippedToday: [String]? = nil
    /// What's still ahead on the day plan, per day, today and tomorrow.
    var stopsByDay: [String: [PlanStop]]? = nil
    /// The week's budgets: a training day's isn't a rest day's.
    var budgetByDay: [String: [Int]]? = nil   // calories, protein, water
    var sleepGoal: Double? = nil

    static let key = "widget.snapshot"

    static func load() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: appGroupID)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults(suiteName: appGroupID)?.set(data, forKey: Self.key)
        }
    }
}

extension WidgetSnapshot {
    /// A copy of this snapshot advanced to `date` with the day's progress
    /// cleared. The timeline uses it for a future-dated midnight entry so the
    /// widget rolls over on its own — targets and streak survive, today's
    /// totals reset — even when no reload lands before morning.
    func rolledOver(to date: Date) -> WidgetSnapshot {
        var s = self
        s.caloriesEaten = 0
        s.protein = 0
        s.waterOz = 0
        s.waterExact = 0
        s.carbs = 0
        s.workoutMinutes = 0
        s.workoutCount = 0
        s.skippedToday = []
        s.dayDate = Calendar.current.startOfDay(for: date)
        return s
    }

    /// Updates just today's live totals in the cached snapshot, then reloads
    /// timelines. Cheap by construction: it reads only the day row it is
    /// handed and never walks `plan.days`, so mutation points can call it on
    /// every edit. Targets, streak, and weight keep whatever the last full
    /// `build` wrote — those change rarely and are refreshed on launch and
    /// on background.
    static func refreshTotals(from day: DayLog) {
        guard var cached = load(), cached.hasPlan else { return }
        let today = Calendar.current.startOfDay(for: Date())
        // Editing a past day must not overwrite today's cached numbers.
        guard Calendar.current.isDate(day.date, inSameDayAs: today) else { return }
        cached.caloriesEaten = day.totalCalories
        cached.protein = day.totalProtein
        cached.waterOz = day.waterOunces
        cached.waterExact = day.water
        cached.carbs = Int(day.totalFacts.carbsGrams.rounded())
        cached.workoutMinutes = day.workouts.reduce(0) { $0 + $1.minutes }
        cached.workoutCount = day.workouts.count
        cached.skippedToday = day.skippedWorkoutsRaw
        // A weigh-in logged today is the newest weight there is, and the large
        // widget shows it — waiting for the next full build means the widget
        // disagrees with the app all morning.
        if let weight = day.weight, weight > 0 { cached.currentWeight = weight }
        cached.dayDate = today
        cached.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Build the full cache the widget reads — targets, streak, and today's
    /// live totals. This walks history for the streak, so it must run in the
    /// APP process only; the widget just calls `load()`.
    static func build(plan: Plan, profile: UserProfile, today: DayLog?) -> WidgetSnapshot {
        let book = TargetBook(profile: profile, plan: plan)
        let targets = book.targets(on: Calendar.current.startOfDay(for: Date()))
        var s = WidgetSnapshot()
        s.hasPlan = true
        s.calorieBudget = targets.calories
        s.proteinTarget = targets.proteinGrams
        s.waterGoal = targets.waterOunces
        s.waterStep = max(1, plan.waterStepOunces)
        s.waterStepExact = plan.waterStep
        s.streak = CalorieEngine.streakStats(plan: plan, targets: book).current
        s.goalDate = Outlook.goalDate(profile: profile, plan: plan)
        s.caloriesEaten = today?.totalCalories ?? 0
        s.protein = today?.totalProtein ?? 0
        s.waterOz = today?.waterOunces ?? 0
        s.waterExact = today?.water ?? 0
        s.dayDate = Calendar.current.startOfDay(for: Date())
        s.currentWeight = plan.currentWeight
        s.startingWeight = plan.startingWeight
        s.carbs = Int((today?.totalFacts.carbsGrams ?? 0).rounded())
        s.workoutMinutes = today?.workouts.reduce(0) { $0 + $1.minutes } ?? 0
        s.trackedGoals = plan.enabledGoals.map(\.rawValue)
        s.workoutCount = today?.workouts.count ?? 0
        s.skippedToday = today?.skippedWorkoutsRaw ?? []

        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        var byDay: [String: [WidgetSession]] = [:]
        for offset in 0...7 {
            guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            // Today unfiltered (skips travel separately, see `skippedToday`);
            // later days as they stand.
            let sessions = offset == 0 ? plan.allSessions(on: date) : plan.sessions(on: date)
            byDay[DayKey.string(date)] = sessions.map { WidgetSession(name: $0.name, key: $0.skipKey) }
            let t = book.targets(on: date)
            s.budgetByDay = (s.budgetByDay ?? [:]).merging([DayKey.string(date): [t.calories, t.proteinGrams, t.waterOunces]]) { $1 }
            if offset < 2 {
                s.stopsByDay = (s.stopsByDay ?? [:]).merging([DayKey.string(date): plan.stops(on: date, profile: profile)]) { $1 }
            }
        }
        s.sleepGoal = plan.sleepGoalHours
        s.sessionsByDay = byDay
        return s
    }
}
