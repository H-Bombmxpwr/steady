import Foundation
import SwiftData

/// One thing still to do on the day plan, small enough for a widget, a
/// calendar event, or a sentence from Siri.
struct PlanStop: Codable, Equatable, Hashable {
    var minutes: Int
    /// "Chicken rice bowl", or "Lunch" when nothing's been picked.
    var title: String
    /// "Lunch · about 610 cal" / "90 min · Hard".
    var detail: String
    var isWorkout: Bool

    var time: String {
        let date = Calendar.current.date(from: DateComponents(hour: minutes / 60 % 24, minute: minutes % 60)) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

extension Plan {
    /// What's left of a day, in order, straight from the day plan: nothing
    /// eaten, done, skipped or called off.
    func stops(on date: Date, profile: UserProfile, now: Date = Date()) -> [PlanStop] {
        let day = dayLog(on: date) ?? DayLog(date: date)
        let start = Calendar.current.startOfDay(for: date)
        let targets = CalorieEngine.targets(profile: profile, plan: self, on: date)
        let built = MealPlanEngine.plan(for: date, day: day, plan: self, profile: profile, targets: targets, now: now)
        let dishes = (try? modelContext?.fetch(FetchDescriptor<MealAssignment>(
            predicate: #Predicate { $0.date == start && $0.statusRaw == "planned" }))) ?? []
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let clock = Calendar.current.isDate(date, inSameDayAs: now) ? (c.hour ?? 0) * 60 + (c.minute ?? 0) : 0
        return built.items.compactMap { item in
            switch item {
            case .meal(let m):
                // Two hours past and not logged: at ten at night, lunch isn't
                // what's next.
                guard m.minutesOfDay + 120 > clock else { return nil }
                guard !m.skipped, !m.isLocked, m.eatenCalories == 0 else { return nil }
                let key = m.isSynthetic ? "\(m.role.rawValue)-\(m.meal.rawValue)" : "slot-\(m.meal.rawValue)"
                let dish = dishes.first { $0.occurrenceKey == key }
                return PlanStop(minutes: m.minutesOfDay, title: dish?.title ?? m.label,
                                detail: dish == nil ? "about \(m.calories) cal" : "\(m.label) · about \(m.calories) cal", isWorkout: false)
            case .session(let s):
                guard !s.isSkipped, !s.session.completed else { return nil }
                return PlanStop(minutes: s.minutesOfDay, title: s.session.name,
                                detail: "\(s.session.minutes) min · \(s.session.intensity.label)", isWorkout: true)
            }
        }
    }

    /// When the Day Plan has each meal on `day`: the usual times, after a late
    /// start, training, or a drag has moved them. Walks the whole day, so work
    /// it out once per screen.
    func plannedMealMinutes(on day: DayLog, profile: UserProfile, now: Date = Date()) -> [Meal: Int] {
        let targets = CalorieEngine.targets(profile: profile, plan: self, on: day.date)
        let built = MealPlanEngine.plan(for: day.date, day: day, plan: self, profile: profile, targets: targets, now: now)
        var minutes = Dictionary(built.meals.filter { !$0.isSynthetic }.map { ($0.meal, $0.minutesOfDay) }, uniquingKeysWith: { a, _ in a })
        // A late start drops the meals before it. Eaten anyway, they weren't
        // eaten asleep.
        if let wake = day.wakeMinutesOfDay {
            for meal in Meal.allCases where minutes[meal] == nil { minutes[meal] = max(wake, mealMinutes(meal)) }
        }
        return minutes
    }

    /// When to be in bed for a full night before the next day's first thing.
    /// Counted in minutes after midnight of `date`, so 22:30 is 1350.
    func bedtime(after date: Date, profile: UserProfile) -> (minutes: Int, reason: String)? {
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: date),
              let first = stops(on: next, profile: profile, now: next).first else { return nil }
        // Time to get up and out for a session, less for breakfast.
        let wake = first.minutes - (first.isWorkout ? 60 : 30)
        let bed = 24 * 60 + wake - Int(sleepGoalHours * 60)
        // A plan that starts at noon says nothing about when to sleep.
        guard (19 * 60...26 * 60).contains(bed) else { return nil }
        return (bed, "\(first.title) at \(first.time)")
    }
}

/// Last night's sleep, kept where widgets can read it. Health is only asked
/// while the app is open.
struct SleepNote: Codable {
    var day: String
    var hours: Double

    static func save(_ hours: Double, on date: Date = Date()) {
        let note = SleepNote(day: DayKey.string(date), hours: hours)
        UserDefaults(suiteName: appGroupID)?.set(try? JSONEncoder().encode(note), forKey: "sleep.last")
    }

    static func clear() { UserDefaults(suiteName: appGroupID)?.removeObject(forKey: "sleep.last") }

    static func hours(on date: Date = Date()) -> Double? {
        guard let data = UserDefaults(suiteName: appGroupID)?.data(forKey: "sleep.last"),
              let note = try? JSONDecoder().decode(SleepNote.self, from: data), note.day == DayKey.string(date) else { return nil }
        return note.hours
    }

    /// 7.5 → "7h 30m", 8 → "8h".
    static func text(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
