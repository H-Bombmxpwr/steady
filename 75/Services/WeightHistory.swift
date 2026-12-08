import Foundation

/// Every weigh-in and progress-photo day as one timeline, for the Weight
/// History screen. Pure data, so the screen stays a view and this stays
/// testable.
struct WeightHistory {
    enum Range: String, CaseIterable, Identifiable {
        case month = "1M", quarter = "3M", half = "6M", year = "1Y", all = "All"
        var id: String { rawValue }

        /// The first day shown, or nil for everything.
        func start(from now: Date, calendar: Calendar = .current) -> Date? {
            let months: Int
            switch self {
            case .month: months = 1
            case .quarter: months = 3
            case .half: months = 6
            case .year: months = 12
            case .all: return nil
            }
            return calendar.date(byAdding: .month, value: -months, to: calendar.startOfDay(for: now))
        }
    }

    /// One day with a weigh-in, progress photos, or both.
    struct Entry: Identifiable, Equatable {
        let date: Date
        let weight: Double?
        let trend: Double?
        /// vs the previous weigh-in; nil on the first and on photo-only days.
        let change: Double?
        let photos: [String]
        var id: Date { date }
    }

    struct Summary: Equatable {
        let change: Double?
        let lowest: Entry?
        let highest: Entry?
    }

    /// All entries, oldest first.
    let entries: [Entry]

    init(weighIns: [(date: Date, weight: Double, trend: Double)],
         photos: [(date: Date, filenames: [String])],
         calendar: Calendar = .current) {
        var weights: [Date: (weight: Double, trend: Double)] = [:]
        for w in weighIns { weights[calendar.startOfDay(for: w.date)] = (w.weight, w.trend) }
        var pics: [Date: [String]] = [:]
        for p in photos where !p.filenames.isEmpty {
            pics[calendar.startOfDay(for: p.date), default: []] += p.filenames
        }
        var previous: Double?
        entries = Set(weights.keys).union(pics.keys).sorted().map { day in
            let w = weights[day]
            let change = w.flatMap { now in previous.map { now.weight - $0 } }
            if let w { previous = w.weight }
            return Entry(date: day, weight: w?.weight, trend: w?.trend, change: change, photos: pics[day] ?? [])
        }
    }

    static func from(plan: Plan) -> WeightHistory {
        WeightHistory(
            weighIns: CalorieEngine.weightTrend(plan: plan).compactMap { p in
                p.raw.map { (date: p.date, weight: $0, trend: p.trend) }
            },
            photos: plan.days.map { (date: $0.date, filenames: $0.photos.map(\.filename)) })
    }

    /// Entries within a range, oldest first.
    func entries(in range: Range, now: Date = Date(), calendar: Calendar = .current) -> [Entry] {
        guard let start = range.start(from: now, calendar: calendar) else { return entries }
        return entries.filter { $0.date >= start }
    }

    /// First-to-last change, lowest and highest weigh-in across some entries.
    static func summary(_ entries: [Entry]) -> Summary {
        let weighed = entries.filter { $0.weight != nil }
        let change: Double? = weighed.count >= 2 ? weighed.last!.weight! - weighed.first!.weight! : nil
        return Summary(change: change,
                       lowest: weighed.min { $0.weight! < $1.weight! },
                       highest: weighed.max { $0.weight! < $1.weight! })
    }

    /// The entry closest to a date (a chart tap lands between days).
    static func nearest(to date: Date, in entries: [Entry]) -> Entry? {
        entries.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// The closest photo day within `days` of a date, for a weigh-in with
    /// no photo of its own.
    func nearestPhoto(to date: Date, within days: Int = 7, calendar: Calendar = .current) -> Entry? {
        let day = calendar.startOfDay(for: date)
        return entries
            .filter { !$0.photos.isEmpty && $0.date != day }
            .filter { abs(calendar.dateComponents([.day], from: day, to: $0.date).day ?? .max) <= days }
            .min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) }
    }
}
