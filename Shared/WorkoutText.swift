import Foundation

/// What a workout's own words say about how long it is.
enum WorkoutText {
    struct RunWalk: Equatable {
        /// Minutes of each in one round.
        var run: Double
        var walk: Double
        /// All the rounds together, when the text says.
        var total: Double?
        var runShare: Double { run / (run + walk) }
    }

    /// The length in minutes, from its steps or a stated total. Nil when the
    /// words don't settle it: half a set of steps is no answer.
    static func minutes(in text: String) -> Int? {
        let found = steps(in: text) ?? runWalk(in: text)?.total ?? statedTotal(in: text)
        return found.map { Int($0.rounded()) }.flatMap { (5...24 * 60).contains($0) ? $0 : nil }
    }

    // A number with a unit: "3 min", "90s", "1m30", "1:30", "2h". Not
    // "400mtr" or "5 miles".
    private static let time = #"(?:\d{1,2}:\d{2}|\d+[mh]\d{1,2}(?:s|m)?(?![\da-z])|\d+(?:\.\d+)?\s*(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|['’"”])(?![a-z])(?:\s*\d{1,2}\s*(?:minutes?|mins?|m|seconds?|secs?|s|["”])(?![a-z]))?)"#

    /// Minutes in one such token.
    static func duration(_ token: String) -> Double? {
        let t = token.lowercased()
        if let m = t.wholeMatch(of: /\s*(\d{1,2}):(\d{2})\s*/) { return (Double(m.1) ?? 0) + (Double(m.2) ?? 0) / 60 }
        var total = 0.0, last = ""
        for m in t.matches(of: /(\d+(?:\.\d+)?)\s*([a-z'’"”]*)/) {
            guard let value = Double(m.1) else { return nil }
            let unit = String(m.2)
            switch unit.first {
            case "h": total += value * 60
            case "m", "'", "’": total += value
            case "s", "\"", "”": total += value / 60
            // "1m30": the next unit down.
            case nil where last == "h": total += value
            case nil where last == "m": total += value / 60
            default: return nil
            }
            last = String(unit.prefix(1))
        }
        return total > 0 ? total : nil
    }

    private static func first(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    // MARK: Steps

    /// Steps written the way Intervals.icu and most coaches write them: a
    /// line each, starting with a dash, under "6x" when they repeat. Nil when
    /// one of them has no time on it.
    private static func steps(in text: String) -> Double? {
        var total = 0.0, repeats = 1.0, counted = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard let dash = line.first, "-•*–".contains(dash) else {
                // A heading, or a gap, ends the set before it.
                repeats = first(#"(?:^|\s)(\d{1,2})\s*x\s*:?\s*$"#, in: line).flatMap { Double($0[1]) }
                    ?? first(#"^(\d{1,2})\s*x(?![a-z\d])"#, in: line).flatMap { Double($0[1]) } ?? 1
                continue
            }
            let step = line.dropFirst().trimmingCharacters(in: .whitespaces)
            // "3x10 squats" isn't a time, and "100m" is a distance.
            guard first(#"\d\s*x\s*\d"#, in: step) == nil, let found = first(time, in: step), let minutes = duration(found[0]),
                  !(minutes >= 100 && first(#"^\d{3,}m$"#, in: found[0].trimmingCharacters(in: .whitespaces)) != nil) else { return nil }
            total += minutes * repeats
            counted += 1
        }
        return counted > 0 ? total : nil
    }

    private static func statedTotal(in text: String) -> Double? {
        (first(#"\b(?:for|total(?:\s+of|\s+time)?\s*:?)\s+("# + time + ")", in: text)
            ?? first("(" + time + #")\s+(?:in\s+)?total\b"#, in: text)).flatMap { duration($0[1]) }
    }

    // MARK: Run and walk

    /// "3 min run / 1.5 min walk for 30 min", "Run 3:00, walk 1:30 x 7".
    static func runWalk(in text: String) -> RunWalk? {
        // Asked for every session on screen, and almost none of them are.
        guard text.localizedCaseInsensitiveContains("walk"), let word = first(#"\b(?:run|jog|walk)"#, in: text) else { return nil }
        func timed(_ names: String, numberFirst: Bool) -> Double? {
            let filler = #"\s*(?:of\s+|x\s+)?(?:easy\s+|brisk\s+|slow\s+|fast\s+)?"#
            return (numberFirst ? first("(" + time + ")" + filler + "(?:" + names + ")", in: text)
                                : first("(?:" + names + #")\w*\s*(?:for\s+)?:?\s*("# + time + ")", in: text)).flatMap { duration($0[1]) }
        }
        let firstNumber = text.firstIndex(where: \.isNumber) ?? text.endIndex
        let numberFirst = text.range(of: word[0], options: .caseInsensitive).map { firstNumber < $0.lowerBound } ?? true
        for way in [numberFirst, !numberFirst] {
            guard let run = timed("run|jog", numberFirst: way), let walk = timed("walk", numberFirst: way), run > 0, walk > 0,
                  run <= 60, walk <= 60 else { continue }
            let rounds = (first(#"(?:x|×)\s*(\d{1,2})\b(?!\s*(?:min|m\b|:))"#, in: text) ?? first(#"\b(\d{1,2})\s*(?:x|×|times|rounds|sets)(?![a-z])"#, in: text))
                .flatMap { Double($0[1]) }
            // "Walk for 90 s" is a step. A total holds at least a round.
            let stated = statedTotal(in: text).flatMap { $0 > run + walk ? $0 : nil }
            return RunWalk(run: run, walk: walk, total: stated ?? rounds.map { $0 * (run + walk) })
        }
        return nil
    }
}
