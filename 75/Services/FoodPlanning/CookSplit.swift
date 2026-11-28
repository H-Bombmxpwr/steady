import Foundation

/// Turns "cook lunches twice" into which dates each batch feeds and when it's
/// cooked. Decided here, not by the AI, so the setting is always what you get.
///
/// Adapted from EatRight's day-index version to real dates: a plan can start
/// today, cover three scattered work lunches, or run across a week boundary,
/// and the arithmetic is calendar days (never 24-hour seconds, which slip an
/// hour across daylight-saving changes).
enum CookSplit {
    static let maxTimes = CookSplitLimits.maxTimes

    /// The dates each batch feeds, in order. Shorter stretches come first,
    /// because the first batch is cooked earliest and has furthest to last.
    static func blocks(times: Int, dates: [Date]) -> [[Date]] {
        let dates = dates.sorted()
        guard !dates.isEmpty else { return [] }
        let count = max(1, min(times, maxTimes, dates.count))
        let base = dates.count / count, extra = dates.count % count
        var result: [[Date]] = []
        var start = 0
        for index in 0..<count {
            let size = index < count - extra ? base : base + 1
            result.append(Array(dates[start..<(start + size)]))
            start += size
        }
        return result
    }

    /// When a batch feeding `block` gets cooked. The first batch is cooked on
    /// the plan's cook day; later dinners that evening, later breakfasts and
    /// lunches the evening before they're needed. Never before `earliest`.
    static func cookDate(for block: [Date], isFirst: Bool, meal: Meal, firstCookDate: Date,
                         earliest: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: earliest)
        guard let first = block.first.map({ calendar.startOfDay(for: $0) }) else { return today }
        let candidate: Date
        if isFirst {
            candidate = calendar.startOfDay(for: firstCookDate)
        } else if meal == .dinner || meal == .dessert || meal == .afternoonSnack {
            candidate = first
        } else {
            candidate = calendar.date(byAdding: .day, value: -1, to: first) ?? first
        }
        // A batch can't be cooked after the first meal it feeds, nor in the past.
        return min(max(candidate, today), first)
    }

    static func label(_ times: Int) -> String {
        switch times {
        case 0: return "No cooking"
        case 1: return "Cook once"
        case 2: return "Cook twice"
        default: return "Cook \(times) times"
        }
    }
}
