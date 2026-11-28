import Foundation

/// The daily goals a day is scored against. Each one can be switched off
/// (Settings → Daily Goals) — not everyone wants to count water, and someone
/// who only cares about protein and a progress photo shouldn't have a streak
/// held hostage by the other three.
enum DailyGoal: String, CaseIterable, Identifiable, Codable {
    case calories, protein, water, photo, workout, supplements

    var id: String { rawValue }

    var label: String {
        switch self {
        case .calories: "Calories"
        case .protein: "Protein"
        case .water: "Water"
        case .photo: "Progress photo"
        case .workout: "Workout"
        case .supplements: "Supplements"
        }
    }

    var icon: String {
        switch self {
        case .calories: "flame.fill"
        case .protein: "fork.knife"
        case .water: "drop.fill"
        case .photo: "camera.fill"
        case .workout: "figure.run"
        case .supplements: "pills.fill"
        }
    }

    var detail: String {
        switch self {
        case .calories: "Log food and stay within your budget"
        case .protein: "Hit your protein target"
        case .water: "Hit your water goal"
        case .photo: "Take a progress photo"
        case .workout: "Work out on days you've scheduled one"
        case .supplements: "Take every supplement that's due that day"
        }
    }
}

/// How one goal is going on one day: `progress` is 0…1 toward it (a
/// calorie ring keeps filling past 1 when over, which is why it's separate
/// from `met`).
struct GoalProgress: Equatable, Codable {
    let goal: DailyGoal
    let progress: Double
    let met: Bool
}

extension Plan {
    /// Goals this person has chosen to track. All of them unless switched off.
    var enabledGoals: [DailyGoal] {
        let off = Set(disabledGoalsRaw)
        return DailyGoal.allCases.filter { !off.contains($0.rawValue) }
    }

    /// Names of the supplements due on a date (daily ones, plus weekly ones
    /// on their day).
    func supplementsDue(on date: Date) -> [String] {
        supplements.filter { $0.isDue(on: date) }.map(\.name)
    }

    func tracks(_ goal: DailyGoal) -> Bool {
        !disabledGoalsRaw.contains(goal.rawValue)
    }

    /// Turn a goal on or off. The last enabled goal can't be switched off —
    /// a day with nothing to score has no way to be met.
    func setTracking(_ goal: DailyGoal, _ on: Bool) {
        if on {
            disabledGoalsRaw.removeAll { $0 == goal.rawValue }
        } else if tracks(goal), enabledGoals.count > 1 {
            disabledGoalsRaw.append(goal.rawValue)
        }
    }
}

/// What keeps the streak alive for a day.
enum StreakMode: String, CaseIterable, Identifiable {
    /// Log anything at all.
    case anything
    /// Meet at least one of your goals. The default.
    case oneGoal
    /// Meet every goal you track.
    case allGoals

    var id: String { rawValue }

    var label: String {
        switch self {
        case .anything: "I log anything"
        case .oneGoal: "I meet at least one goal"
        case .allGoals: "I meet all my goals"
        }
    }

    var shortLabel: String {
        switch self {
        case .anything: "Log anything"
        case .oneGoal: "At least one"
        case .allGoals: "All goals"
        }
    }

    var detail: String {
        switch self {
        case .anything: "Any day you log something — food, water, weight, a workout, a photo — keeps the flame going."
        case .oneGoal: "A day counts once you've met at least one of your goals."
        case .allGoals: "A day counts only when every goal you track is met."
        }
    }
}

extension Plan {
    /// Stored as `streakModeRaw`; plans from before it existed map their old
    /// strict switch to "all goals" and everyone else to the default.
    var streakMode: StreakMode {
        get { streakModeRaw.flatMap(StreakMode.init(rawValue:)) ?? (strictStreak ? .allGoals : .oneGoal) }
        set {
            streakModeRaw = newValue.rawValue
            strictStreak = newValue != .anything
        }
    }
}
