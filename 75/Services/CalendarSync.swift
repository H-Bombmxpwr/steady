import EventKit
import SwiftUI
import WidgetKit

/// Keeps the plan in the iPhone calendar, in a calendar of its own.
///
/// This used to copy only the weekly schedule, with permission to add events
/// but not to see them. That meant it could never find its own events again:
/// syncing twice made duplicates and "Remove" did nothing. Now everything goes
/// into one "Steady" calendar that is brought into line with the plan each
/// time, and removing it removes that calendar.
@MainActor
enum CalendarSync {
    static let enabledKey = "calendar.sync"
    static let mealsKey = "calendar.meals"
    private static let calendarKey = "calendar.identifier"
    static let days = 21

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    enum SyncError: LocalizedError {
        case accessDenied, noCalendar
        var errorDescription: String? {
            switch self {
            case .accessDenied: "Steady needs full calendar access to keep its events up to date. Allow it in iOS Settings → Privacy & Security → Calendars."
            case .noCalendar: "This iPhone has nowhere to keep a new calendar."
            }
        }
    }

    /// One thing on the plan, as the calendar shows it.
    struct Entry: Equatable {
        let title: String
        let notes: String
        let start: Date
        let minutes: Int
    }

    static func entries(plan: Plan, profile: UserProfile, meals: Bool, now: Date = Date()) -> [Entry] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return (0..<days).flatMap { offset -> [Entry] in
            guard let date = cal.date(byAdding: .day, value: offset, to: today) else { return [] }
            func at(_ minutes: Int) -> Date { cal.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: date) ?? date }
            var result = plan.sessions(on: date).map {
                Entry(title: $0.name, notes: $0.details ?? $0.subtitle, start: at($0.hour * 60 + $0.minute), minutes: $0.minutes)
            }
            if meals, offset < 7 {
                result += plan.stops(on: date, profile: profile, now: now).filter { !$0.isWorkout }
                    .map { Entry(title: $0.title, notes: $0.detail, start: at($0.minutes), minutes: 30) }
            }
            return result
        }
    }

    /// Turn it on: asks for access, makes the calendar, fills it.
    @discardableResult
    static func enable(plan: Plan, profile: UserProfile) async throws -> Int {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else { throw SyncError.accessDenied }
        // Weekly events the old version left behind, now that we can see them.
        for entry in plan.schedule {
            if let id = entry.calendarEventID, let event = store.event(withIdentifier: id) {
                try? store.remove(event, span: .futureEvents, commit: false)
            }
            entry.calendarEventID = nil
        }
        try? store.commit()
        let count = try write(plan: plan, profile: profile, store: store)
        UserDefaults.standard.set(true, forKey: enabledKey)
        return count
    }

    /// Bring the calendar in line after the plan changed. Never prompts.
    static func refresh(plan: Plan, profile: UserProfile) {
        guard isEnabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        _ = try? write(plan: plan, profile: profile, store: EKEventStore())
    }

    static func disable() {
        UserDefaults.standard.set(false, forKey: enabledKey)
        let store = EKEventStore()
        if let calendar = existing(in: store) { try? store.removeCalendar(calendar, commit: true) }
        UserDefaults.standard.removeObject(forKey: calendarKey)
    }

    private static func existing(in store: EKEventStore) -> EKCalendar? {
        UserDefaults.standard.string(forKey: calendarKey).flatMap(store.calendar(withIdentifier:))
    }

    private static func write(plan: Plan, profile: UserProfile, store: EKEventStore) throws -> Int {
        let calendar: EKCalendar
        if let found = existing(in: store) {
            calendar = found
        } else {
            calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = "Steady"
            calendar.cgColor = UIColor(Theme.accent).cgColor
            guard let source = store.defaultCalendarForNewEvents?.source
                    ?? store.sources.first(where: { $0.sourceType == .local }) else { throw SyncError.noCalendar }
            calendar.source = source
            try store.saveCalendar(calendar, commit: true)
            UserDefaults.standard.set(calendar.calendarIdentifier, forKey: calendarKey)
        }

        let wanted = entries(plan: plan, profile: profile, meals: UserDefaults.standard.bool(forKey: mealsKey))
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: days + 1, to: start) ?? start
        // Only this calendar is ever read or changed.
        let current = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: [calendar]))
        var missing = wanted
        for event in current {
            let same = missing.firstIndex {
                $0.title == event.title && $0.start == event.startDate && $0.notes == (event.notes ?? "")
                    && $0.start.addingTimeInterval(TimeInterval($0.minutes * 60)) == event.endDate
            }
            if let same { missing.remove(at: same) } else { try store.remove(event, span: .thisEvent, commit: false) }
        }
        for entry in missing {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = entry.title
            event.notes = entry.notes
            event.startDate = entry.start
            event.endDate = entry.start.addingTimeInterval(TimeInterval(entry.minutes * 60))
            try store.save(event, span: .thisEvent, commit: false)
        }
        try store.commit()
        return wanted.count
    }
}

/// Everything outside the app that repeats the plan. The plan is the one
/// source; this is how its copies are told it changed.
@MainActor
enum PlanCopies {
    private static var pending: Task<Void, Never>?

    /// Shortly after the last change, so a run of edits is one update.
    static func updateSoon(plan: Plan, profile: UserProfile) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { update(plan: plan, profile: profile) }
        }
    }

    static func update(plan: Plan, profile: UserProfile) {
        pending?.cancel()
        TargetHistory.update(plan: plan, profile: profile)
        NotificationManager.rescheduleAll(plan: plan)
        NotificationManager.updateStreakGuard(plan: plan)
        CalendarSync.refresh(plan: plan, profile: profile)
        Intervals.shared.pushSoon(plan: plan)
        WidgetSnapshot.build(plan: plan, profile: profile, today: plan.dayLog(on: Date())).save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
