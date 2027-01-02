import Foundation

// Switching modes, and keeping a finished day's targets from moving with them.

/// What a mode was set to when it was last in use, so going back to it is
/// going back.
struct ModeSettings: Codable, Equatable {
    var pace: Double
    var eatAtMaintenance: Bool
    /// A budget typed in by hand. It means something different in each mode:
    /// athlete's is the whole day, the others' has workouts added on top.
    var budget: Int?
}

/// The targets a day finished with. A later switch, or a new goal, is about
/// the days from then on.
struct SavedTargets: Codable, Equatable {
    var calories: Int
    var protein: Int
    var water: Int
    var carbs: Int?
    var fat: Int?
    var netCarbs = false
    var load: String?
    /// The training that was in `calories`, and the weight it was worked out
    /// at: a workout logged late still moves the day.
    var burn: Int
    var weight: Double
    var countsTraining: Bool

    init(_ t: DailyTargets, burn: Int, weight: Double, countsTraining: Bool) {
        calories = t.calories
        protein = t.proteinGrams
        water = t.waterOunces
        carbs = t.carbGrams
        fat = t.fatGrams
        netCarbs = t.netCarbs
        load = t.trainingLoad?.rawValue
        self.burn = burn
        self.weight = weight
        self.countsTraining = countsTraining
    }

    func targets(burnNow: Int) -> DailyTargets {
        DailyTargets(calories: calories + (countsTraining ? burnNow - burn : 0), proteinGrams: protein, waterOunces: water,
                     carbGrams: carbs, fatGrams: fat, trainingLoad: load.flatMap(TrainingLoad.init), netCarbs: netCarbs)
    }
}

extension DayLog {
    var savedTargets: SavedTargets? {
        get { targetsData.flatMap { try? JSONDecoder().decode(SavedTargets.self, from: $0) } }
        set { targetsData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }
}

extension Plan {
    var modeSettings: [String: ModeSettings] {
        get { modeSettingsData.flatMap { try? JSONDecoder().decode([String: ModeSettings].self, from: $0) } ?? [:] }
        set { modeSettingsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// Everything trained on a date, planned or not: an unplanned ride burns
    /// the same as a planned one.
    func trainedOn(_ date: Date) -> [TrainingSession] {
        sessions(on: date) + bonusWorkouts(on: date).filter { $0.minutes > 0 }.map(TrainingSession.init)
    }

    /// Change mode. What's set in one is there again on the way back, and
    /// the days already finished keep the targets they had.
    func switchMode(of profile: UserProfile, to new: AppMode, now: Date = Date()) {
        let old = profile.mode
        guard new != old else { return }
        keepPastTargets(profile: profile, now: now)
        var all = modeSettings
        all[old.rawValue] = ModeSettings(pace: paceLbsPerWeek, eatAtMaintenance: eatAtMaintenance, budget: calorieBudgetOverride)
        modeSettings = all
        profile.mode = new
        let back = all[new.rawValue] ?? {
            switch new {
            // A deficit is something an athlete chooses, never inherits.
            case .athlete, .generalHealth: ModeSettings(pace: 0, eatAtMaintenance: true)
            case .weightLoss: ModeSettings(pace: paceLbsPerWeek > 0 ? paceLbsPerWeek : 1, eatAtMaintenance: false)
            }
        }()
        paceLbsPerWeek = back.pace
        eatAtMaintenance = back.eatAtMaintenance
        calorieBudgetOverride = back.budget
    }

    /// Write down the targets of every finished day that has none yet.
    /// `oldBudget` is for days from before the base stopped counting exercise.
    @discardableResult
    func keepPastTargets(profile: UserProfile, oldBudget: Bool = false, now: Date = Date(), before end: Date? = nil) -> Int {
        let today = Calendar.current.startOfDay(for: now), end = min(today, end ?? today)
        let open = days.filter { $0.date < end && $0.targetsData == nil && $0.hasActivity }
        guard !open.isEmpty else { return 0 }
        let book = TargetBook(profile: profile, plan: self, oldBudget: oldBudget)
        for day in open { day.savedTargets = book.saved(for: day.date) }
        return open.count
    }
}

/// Days are written down as they finish: at launch, and whenever the app
/// brings its copies of the plan up to date.
enum TargetHistory {
    private static let methodKey = "targets.method"
    /// Set for someone whose budget came down when exercise stopped being
    /// counted twice, until they've read why.
    static let noteKey = "targets.newBudgetNote"

    static func update(plan: Plan, profile: UserProfile, defaults: UserDefaults = .standard) {
        plan.beginNextStart(profile: profile)
        guard defaults.integer(forKey: methodKey) < 2 else {
            plan.keepPastTargets(profile: profile)
            return
        }
        let kept = plan.keepPastTargets(profile: profile, oldBudget: true)
        defaults.set(2, forKey: methodKey)
        if kept > 0, profile.mode != .athlete, plan.fuelTrainingDays, plan.calorieBudgetOverride == nil {
            defaults.set(true, forKey: noteKey)
        }
    }
}
