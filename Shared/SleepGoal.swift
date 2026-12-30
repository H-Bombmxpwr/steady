import Foundation

// Sleep as a daily goal. Off until it's turned on, scored from that day, and
// only on nights with a number, so an unworn watch costs nothing.

extension DayLog {
    /// Hours slept the night that ended on this day. A recorded night beats a
    /// typed one.
    var sleepHours: Double? { sleepRecorded ?? sleepTyped }
}

extension Plan {
    /// Watches are often this far off, so it still counts.
    static let sleepLeeway = 0.25

    static func sleepMet(_ hours: Double, goal: Double) -> Bool { hours >= goal - sleepLeeway - 0.001 }
    func sleepMet(_ hours: Double) -> Bool { Self.sleepMet(hours, goal: sleepGoalHours) }

    /// What a day's sleep is scored against. Nil when it isn't a goal, or
    /// wasn't yet. A finished day keeps the goal it had.
    func sleepGoal(for day: DayLog, now: Date = Date()) -> Double? {
        guard let since = sleepGoalSince, day.date >= since else { return nil }
        return Calendar.current.isDate(day.date, inSameDayAs: now) ? sleepGoalHours : day.sleepGoalThen ?? sleepGoalHours
    }

    /// Nights typed in, by the day they ended.
    var typedSleep: [Date: Double] {
        Dictionary(days.compactMap { day in day.sleepTyped.map { (day.date, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Recorded nights, with typed ones in the gaps.
    func withTypedSleep(_ recorded: [Date: Double]) -> [Date: Double] { recorded.merging(typedSleep) { r, _ in r } }

    /// Type a night in, or take it back with nil.
    func typeSleep(_ hours: Double?, on date: Date) {
        let day = ensureDay(plan: self, date: date)
        day.sleepTyped = hours.map { min(24, max(0, $0)) }
        if day.sleepHours != nil { day.sleepGoalThen = sleepGoalHours }
    }

    /// Keep recorded nights on their days, where the score can find them.
    /// Nothing is cleared: Health gives back nothing while it's locked.
    /// True when something changed.
    @discardableResult
    func keepSleep(_ recorded: [Date: Double], now: Date = Date()) -> Bool {
        guard let since = sleepGoalSince else { return false }
        let today = Calendar.current.startOfDay(for: now)
        var changed = false
        for (date, hours) in recorded where hours > 0 && date >= since && date <= today {
            guard let day = date == today ? ensureDay(plan: self, date: date) : dayLog(on: date),
                  abs((day.sleepRecorded ?? -1) - hours) > 0.001 else { continue }
            day.sleepRecorded = hours
            if day.sleepGoalThen == nil || date == today { day.sleepGoalThen = sleepGoalHours }
            changed = true
        }
        return changed
    }
}
