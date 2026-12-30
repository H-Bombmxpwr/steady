import Foundation
import SwiftData

extension DayLog {
    /// Nothing at all recorded: no food, water, weight, workouts, photos,
    /// supplements, drinks, notes, quick-adds, or changes to the day's shape.
    /// `ensureDay` makes these just by looking at a date, and they're
    /// recreated the same way whenever they're needed.
    var isBlank: Bool {
        !hasActivity && !hasDayShapeChanges && proteinGrams == 0 && caloriesEaten == 0
            && wakeMinute == nil && sleepRecorded == nil
    }
}

extension Plan {
    static let blankDayCleanupKey = "days.blankCleanup.v1"

    /// One-time cleanup after the 1.3 day pager, which built every page of
    /// its ±10-year range up front and so created a blank DayLog for each of
    /// ~7,300 dates. Removes blank days only — anything with data stays —
    /// and leaves yesterday, today and tomorrow alone, since those are the
    /// days a screen may be holding right now.
    @discardableResult
    func removeBlankDays(now: Date = Date(), defaults: UserDefaults = .standard) -> Int {
        guard !defaults.bool(forKey: Self.blankDayCleanupKey) else { return 0 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let keep = (-1...1).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        let doomed = days.filter { day in
            day.isBlank && !keep.contains { cal.isDate($0, inSameDayAs: day.date) }
        }
        if !doomed.isEmpty {
            let ids = Set(doomed.map(\.persistentModelID))
            days.removeAll { ids.contains($0.persistentModelID) }
            doomed.forEach { $0.modelContext?.delete($0) }
            do {
                try modelContext?.save()
            } catch {
                // Try again next launch rather than mark it done.
                return 0
            }
        }
        defaults.set(true, forKey: Self.blankDayCleanupKey)
        return doomed.count
    }
}
