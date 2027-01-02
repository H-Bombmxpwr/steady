import Foundation
import OSLog

/// The one place a request to Gemini leaves the app.
///
/// The free tier's limits are counted per model, and a model that's over
/// capacity says nothing about its siblings. So "busy" is handled here rather
/// than shown to the person: a model that answers 429 or 503 rests, the next
/// free model is asked, and only when every one of them is out does an error
/// come back.
enum GeminiTransport {
    typealias Fetch = (URLRequest) async throws -> (Data, URLResponse)

    // MARK: Which models

    /// Fast models first: about a second, and the roomiest free limits. The
    /// `-latest` alias goes last so the app still works after every name
    /// listed here has been retired.
    static let fast = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite",
                       "gemini-3.6-flash", "gemini-flash-lite-latest"]
    /// "Higher accuracy": full Flash first, the fast ones if it's busy.
    static let accurate = ["gemini-3.8-flash", "gemini-3.6-flash",
                           "gemini-3.5-flash-lite", "gemini-flash-latest"]

    /// For a job on a clock. The full model gets one short try, then the fast
    /// ones. Measured on 28 December 2026: with the full models over capacity,
    /// a five-day plan waited 66 seconds for one of them, and Flash-Lite wrote
    /// a whole week in 10.
    static let timed = ["gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-3.1-flash-lite",
                        "gemini-3.6-flash", "gemini-flash-lite-latest"]
    static let timedAttempt: TimeInterval = 12
    /// Twice what Flash-Lite needs for a week of meals, and short enough that
    /// if one hangs there's still time for the next.
    static let timedFallback: TimeInterval = 24

    /// Which model, how long and what came back. Never the prompt, the reply
    /// or the key.
    private static let log = Logger(subsystem: "com.hunter.seventyfivehard", category: "ai-timing")

    /// With Google Search attached. 2.5 Flash-Lite is the only one whose free
    /// tier includes search (and only for projects that used it before, hence
    /// the second); newer models offer it to paid keys.
    static let search = ["gemini-2.5-flash-lite", "gemini-3.5-flash-lite"]

    // MARK: Resting models

    private static let lock = NSLock()
    /// "key|model" → when to ask it again. In memory only: a relaunch, or a
    /// different key, starts fresh.
    private static var resting: [String: Date] = [:]

    static func reset() { lock.withLock { resting = [:] } }

    private static func isResting(_ id: String, now: Date) -> Bool {
        lock.withLock { (resting[id] ?? .distantPast) > now }
    }

    private static func rest(_ id: String, until: Date) {
        lock.withLock { resting[id] = until }
    }

    // MARK: Reading a refusal

    /// How long a refusal is good for. Google says whether it was the
    /// per-minute or the per-day limit, and for the first, how long to wait.
    static func restPeriod(status: Int, data: Data, now: Date = Date()) -> TimeInterval {
        switch status {
        case 404: return 24 * 3600                  // retired model
        case 429:
            let text = String(decoding: data, as: UTF8.self)
            if text.contains("PerDay") { return max(60, nextReset(after: now).timeIntervalSince(now)) }
            return retryDelay(in: text) ?? 60
        default: return 15                          // over capacity: brief
        }
    }

    /// `"retryDelay": "31s"` in the error details.
    static func retryDelay(in text: String) -> TimeInterval? {
        guard let r = text.range(of: #""retryDelay"\s*:\s*"[0-9.]+s""#, options: .regularExpression) else { return nil }
        let digits = text[r].split(separator: ":").last?.filter { $0.isNumber || $0 == "." } ?? ""
        return Double(digits).map { min(max($0, 1), 3600) }
    }

    /// Daily limits reset at midnight Pacific.
    static func nextReset(after now: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return cal.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3600)
    }

    // MARK: Sending

    /// Posts `body` to the first model that will take it.
    ///
    /// - `attemptTimeout` bounds one model; `budget` bounds the whole thing,
    ///   so falling through several never adds up to an endless spinner.
    /// - `laterTimeout`, when given, is for every model after the first. A
    ///   long answer needs its time from whichever model finally takes it.
    /// - One slow extra lap, with jitter, for models that were merely over
    ///   capacity. A spent quota isn't retried; waiting a second won't help.
    static func send(body: Data, models: [String], key: String, grounded: Bool = false,
                     attemptTimeout: TimeInterval = 20, laterTimeout: TimeInterval? = nil, budget: TimeInterval = 45,
                     fetch: Fetch = { try await URLSession.shared.data(for: $0) }) async throws -> Data {
        // Every AI request in the app goes through here, so this is the switch.
        guard AIFoodEstimator.isOn else { throw AIFoodEstimator.EstimatorError.turnedOff }
        let deadline = Date().addingTimeInterval(budget)
        var last: AIFoodEstimator.EstimatorError?

        for lap in 0..<2 {
            var sawOverload = false
            for model in models {
                try Task.checkCancellation()
                let id = "\(key)|\(model)|\(grounded)"
                let now = Date()
                guard !isResting(id, now: now) || (lap == 1 && last?.isOverload == true) else { continue }
                let left = deadline.timeIntervalSince(now)
                guard left > 1 else { throw last ?? .timedOut }

                var request = URLRequest(url: URL(string:
                    "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
                request.httpMethod = "POST"
                request.timeoutInterval = min(model == models.first ? attemptTimeout : laterTimeout ?? attemptTimeout, left)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                request.httpBody = body

                let data: Data, response: URLResponse
                let started = Date()
                do {
                    (data, response) = try await fetch(request)
                } catch {
                    log.info("\(model, privacy: .public) no answer after \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public)s")
                    try Task.checkCancellation()
                    let failure = AIFoodEstimator.transportFailure(error)
                    // No connection is no connection, whichever model is asked.
                    guard case .timedOut = failure else { throw failure }
                    last = failure
                    continue
                }

                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                log.info("\(model, privacy: .public) \(status, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public)s")
                if status == 200 { return data }
                let failure = AIFoodEstimator.failure(status: status, data: data, grounded: grounded)
                switch status {
                case 404, 429, 500...599:
                    rest(id, until: Date().addingTimeInterval(restPeriod(status: status, data: data)))
                    if status >= 500 { sawOverload = true }
                    // "Try in a minute" beats "wait for tomorrow" as the thing to report.
                    if last?.isOverload != true { last = failure }
                default:
                    throw failure       // a bad key or a bad request fails everywhere
                }
            }
            guard lap == 0, sawOverload else { break }
            try await Task.sleep(for: .seconds(Double.random(in: 0.8...1.8)))
        }
        // Everything was already resting: nothing was sent at all.
        throw last ?? .quotaExhausted(grounded: grounded)
    }
}

extension AIFoodEstimator.EstimatorError {
    var isOverload: Bool { if case .overloaded = self { true } else { false } }

    /// Gemini can't answer right now but nothing's wrong with the question,
    /// so another route is worth taking.
    var isBusy: Bool {
        switch self {
        case .overloaded, .timedOut, .quotaExhausted, .noKey, .invalidKey, .turnedOff: true
        default: false
        }
    }

    var lacksKey: Bool { if case .noKey = self { true } else { false } }

    var isOffline: Bool { if case .offline = self { true } else { false } }
}

// MARK: - Estimate cache

/// Answers already paid for. The same words get the same numbers back
/// instantly, without spending a request.
enum EstimateCache {
    struct Entry: Codable {
        let json: String
        let grounded: Bool
        let saved: Date
    }

    static let limit = 300
    static let maxAge: TimeInterval = 60 * 24 * 3600

    private static let lock = NSLock()
    private static var loaded: [String: Entry]?
    static var fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("estimate-cache.json")

    /// "Two eggs,  toast!" and "two eggs, toast" are the same meal. Commas and
    /// decimals keep their meaning; case, spacing and closing punctuation don't.
    ///
    /// The number goes up when the prompts change what an answer would be, so
    /// answers to the old wording aren't handed out again.
    static func key(_ kind: String, _ text: String, accurate: Bool) -> String {
        let clean = text.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        return "2|\(kind)|\(accurate ? "a" : "f")|\(clean)"
    }

    static func get(_ key: String, now: Date = Date()) -> Entry? {
        lock.withLock {
            guard let e = all()[key], now.timeIntervalSince(e.saved) < maxAge else { return nil }
            return e
        }
    }

    static func put(_ key: String, _ entry: Entry) {
        lock.withLock {
            var map = all()
            map[key] = entry
            if map.count > limit {
                for old in map.sorted(by: { $0.value.saved < $1.value.saved }).prefix(map.count - limit) {
                    map[old.key] = nil
                }
            }
            loaded = map
            try? JSONEncoder().encode(map).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func clear() {
        lock.withLock { loaded = [:]; try? FileManager.default.removeItem(at: fileURL) }
    }

    private static func all() -> [String: Entry] {
        if let loaded { return loaded }
        let map = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        loaded = map
        return map
    }
}

// MARK: - When a web lookup is worth asking for

enum BrandHint {
    private static let chains: Set<String> = [
        "mcdonalds", "chipotle", "starbucks", "subway", "wendys", "popeyes", "dominos", "dunkin",
        "panera", "chick-fil-a", "chickfila", "chick fil a", "taco bell", "burger king", "kfc", "five guys",
        "shake shack", "in-n-out", "in n out", "panda express", "olive garden", "cava", "sweetgreen",
        "wingstop", "raising canes", "jimmy johns", "jersey mikes", "culvers", "whataburger", "sonic",
        "arbys", "papa johns", "pizza hut", "little caesars", "dairy queen", "ihop", "dennys",
        "waffle house", "cheesecake factory", "texas roadhouse", "applebees", "chilis", "outback",
        "qdoba", "zaxbys", "trader joes", "costco", "kirkland", "sams club", "members mark", "bjs", "sheetz", "wawa", "buc-ees", "7-eleven", "quest bar", "clif bar", "kind bar", "chobani", "fairlife"
    ]

    /// Published numbers exist only for named places and products. "Two eggs
    /// and toast" has none, and asking spends quota to find that out.
    static func namesBrand(_ text: String) -> Bool {
        let folded = text.replacingOccurrences(of: "\u{2019}", with: "'")
        let plain = " " + folded.lowercased().replacingOccurrences(of: "'", with: "")
            .map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ") + " "
        if chains.contains(where: { plain.contains(" \($0) ") }) { return true }
        // A capital in the middle of a sentence is a name: "a slider from Dave's".
        return folded.range(of: #"[a-z,]\s+(?!I\b)[A-Z][A-Za-z']+"#, options: .regularExpression) != nil
    }
}
