import Foundation

/// When to go to bed: tomorrow's start, less a night's sleep, and a little
/// earlier after a short week.
///
/// No Health here. The nights and wake times come in, so the reminder, the
/// sleep card and the Day Plan all work it out the same way.
struct Bedtime: Equatable {
    /// Minutes after midnight of the evening's date, so 22:30 is 1350 and
    /// half past midnight is 1470.
    var minutes: Int
    /// What it's for: "Easy Run at 7:00 AM".
    var reason: String
    /// How much earlier than usual, to make up for short nights.
    var earlier = 0
    /// The average night behind `earlier`, in hours.
    var average: Double?

    /// "8h of sleep before Easy Run at 7:00 AM."
    func line(goal: Double) -> String {
        var text = "\(SleepNote.text(goal)) of sleep before \(reason)"
        if earlier > 0, let average {
            text += ", and \(earlier) min to catch up: you've averaged \(SleepNote.text(average)) this week"
        }
        return text + "."
    }

    /// When this comes round on the evening of `date`.
    func moment(on date: Date) -> Date? {
        let cal = Calendar.current
        guard let day = cal.date(byAdding: .day, value: minutes / (24 * 60), to: cal.startOfDay(for: date)) else { return nil }
        let left = minutes % (24 * 60)
        return cal.date(bySettingHour: left / 60, minute: left % 60, second: 0, of: day)
    }

    static let mostEarlier = 45
    /// Fewer nights than this say nothing about a week.
    static let fewestNights = 3

    /// How much earlier to go after sleeping short: a minute for each minute
    /// of the average shortfall, in fives, up to 45. Under a quarter of an
    /// hour isn't short.
    static func catchUp(goal: Double, nights: [Double]) -> Int {
        guard nights.count >= fewestNights else { return 0 }
        let short = (goal - nights.reduce(0, +) / Double(nights.count)) * 60
        guard short >= 15 else { return 0 }
        return min(mostEarlier, Int((short / 5).rounded()) * 5)
    }

    /// The middle of their recent wake times, in minutes after midnight.
    static func usualWake(_ wakes: [Int]) -> Int? {
        guard wakes.count >= fewestNights else { return nil }
        return wakes.sorted()[wakes.count / 2]
    }

    /// `planned` is the bedtime tomorrow's first plan asks for, if it asks.
    static func tonight(planned: (minutes: Int, reason: String)?, goal: Double, nights: [Double], wakes: [Int]) -> Bedtime? {
        var bed: Bedtime
        if let planned {
            bed = Bedtime(minutes: planned.minutes, reason: planned.reason)
        } else if let wake = usualWake(wakes) {
            let minutes = 24 * 60 + wake - Int(goal * 60)
            // Someone who works nights sleeps by day; an evening reminder is no use to them.
            guard (19 * 60...26 * 60).contains(minutes) else { return nil }
            bed = Bedtime(minutes: minutes, reason: "you usually get up")
        } else {
            return nil
        }
        bed.earlier = catchUp(goal: goal, nights: nights)
        if bed.earlier > 0 { bed.average = nights.reduce(0, +) / Double(nights.count) }
        bed.minutes -= bed.earlier
        return bed
    }
}

/// The last fortnight of sleep, as far as bedtime cares. Kept, so tonight's
/// reminder can be set while Health is locked.
struct SleepWeek: Codable, Equatable {
    /// The last seven nights with a record, newest first.
    var nights: [Double] = []
    var wakes: [Int] = []

    private static let key = "sleep.week"
    static var saved: SleepWeek {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SleepWeek.self, from: $0) } ?? SleepWeek()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

extension Plan {
    /// Tonight's bedtime, or that of the evening of `date`.
    func bedtime(on date: Date, profile: UserProfile, sleep: SleepWeek = .saved) -> Bedtime? {
        Bedtime.tonight(planned: bedtime(after: date, profile: profile), goal: sleepGoalHours, nights: sleep.nights, wakes: sleep.wakes)
    }
}
