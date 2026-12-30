import Foundation
import SwiftData

/// Pulls planned workouts out of TrainingPeaks through the private iCalendar
/// feed every athlete account can publish (TrainingPeaks → Account Settings →
/// Calendar Sync). No OAuth, no partner approval, no credentials stored — just
/// a URL the athlete controls and can revoke.
///
/// What crosses the network: an HTTPS GET to trainingpeaks.com for the feed.
/// Nothing from this app is uploaded, and the parsed sessions land in the same
/// on-device store as everything else.
enum TrainingPeaksSync {

    /// How much of the calendar to keep. Far enough back to still see the week
    /// just gone, far enough forward to plan a training block.
    static let pastDays = 30
    static let futureDays = 120

    struct Result {
        let added: Int
        let updated: Int
        let removed: Int
        /// The feed held a "you need Premium" notice where the plan should be.
        var needsPremium = false

        static func + (a: Result, b: Result) -> Result {
            Result(added: a.added + b.added, updated: a.updated + b.updated, removed: a.removed + b.removed,
                   needsPremium: a.needsPremium || b.needsPremium)
        }

        var isEmpty: Bool { added == 0 && updated == 0 && removed == 0 }

        var summary: String {
            if needsPremium, added == 0, updated == 0 { return TrainingPeaksSync.premiumNote }
            if isEmpty { return "Already up to date." }
            var parts: [String] = []
            if added > 0 { parts.append("\(added) added") }
            if updated > 0 { parts.append("\(updated) updated") }
            if removed > 0 { parts.append("\(removed) removed") }
            return parts.joined(separator: " · ")
        }
    }

    static let premiumNote = "TrainingPeaks only sends planned workouts through this link for Premium accounts, so it sent a notice instead of your plan. Nothing here was changed. Intervals.icu is a free way to bring in a plan. If you have a link from a Premium account, replace this one with it."
    /// The last read of the TrainingPeaks link came back as that notice.
    static let lockedKey = "trainingpeaks.needsPremium"

    /// TrainingPeaks answers a Basic account's calendar link with an event
    /// whose title is an advert for Premium. It isn't a workout.
    static func isPremiumNotice(_ title: String) -> Bool {
        let t = title.lowercased()
        guard t.contains("premium") else { return false }
        return t.contains("trainingpeaks") || t.contains("training peaks") || t.contains("must") || t.contains("upgrade")
            || t.contains("subscri")
    }

    enum SyncError: LocalizedError {
        case badURL
        case network(String, String)
        case notCalendar

        var errorDescription: String? {
            switch self {
            case .badURL:
                return "That doesn't look like a calendar URL. Copy the whole link, from https:// or webcal:// to the end."
            case .network(let name, let detail):
                return "Couldn't reach \(name): \(detail)"
            case .notCalendar:
                return "That link didn't return a calendar. Make sure you copied the calendar (iCal) link, not the website's address."
            }
        }
    }

    /// TrainingPeaks hands out `webcal://` links, which URLSession won't load.
    /// Same server, different scheme.
    static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased().hasPrefix("webcal://") {
            text = "https://" + text.dropFirst("webcal://".count)
        } else if text.lowercased().hasPrefix("http://") {
            // iOS refuses plain http, and every calendar host serves both.
            text = "https://" + text.dropFirst("http://".count)
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// Every connected calendar. One being down doesn't stop the others.
    @MainActor @discardableResult
    static func sync(plan: Plan) async throws -> Result {
        var total = Result(added: 0, updated: 0, removed: 0)
        var problem: Error?
        if plan.trainingPeaksConnected {
            do {
                let result = apply(try await events(from: plan.trainingPeaksFeedURL ?? "", name: "TrainingPeaks"), to: plan)
                UserDefaults.standard.set(result.needsPremium, forKey: lockedKey)
                total = total + result
                plan.trainingPeaksLastSync = Date()
            } catch { problem = error }
        }
        for feed in plan.trainingFeeds {
            do {
                total = total + apply(try await events(from: feed.url, name: feed.name), to: plan, source: feed.source)
                plan.trainingFeeds = plan.trainingFeeds.map {
                    var f = $0
                    if f.id == feed.id { f.lastSync = Date() }
                    return f
                }
            } catch { problem = problem ?? error }
        }
        if Intervals.isConnected {
            do { total = total + (try await Intervals.shared.sync(plan: plan)) } catch { problem = problem ?? error }
        }
        if let problem { throw problem }
        return total
    }

    static func events(from link: String, name: String) async throws -> [ICSEvent] {
        guard let url = normalize(link) else { throw SyncError.badURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("text/calendar", forHTTPHeaderField: "Accept")

        let data: Data
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SyncError.network(name, "the server said \(http.statusCode).")
            }
            data = body
        } catch let error as SyncError {
            throw error
        } catch {
            throw SyncError.network(name, error.localizedDescription)
        }
        return try read(data)
    }

    private static func read(_ data: Data) throws -> [ICSEvent] {
        // A download cut short would look like the coach deleting half the plan.
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.contains("BEGIN:VCALENDAR"), text.contains("END:VCALENDAR") else { throw SyncError.notCalendar }
        return ICSParser.parse(text)
    }

    /// Import from a downloaded `.ics` file — the offline path, and the
    /// fallback when a feed URL isn't available.
    @discardableResult
    static func importFile(at url: URL, into plan: Plan) throws -> Result {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        // Kept apart from a live feed: under the same name, each would delete
        // the other's sessions as "no longer listed".
        return apply(try read(Data(contentsOf: url)), to: plan,
                     source: plan.trainingPeaksConnected ? "calendar:Imported file" : "trainingpeaks")
    }

    // MARK: - Applying a feed

    /// Reconcile the feed against what's stored: add new sessions, update
    /// moved or edited ones in place, and drop imported sessions the feed no
    /// longer lists — a coach deleting Thursday has to actually delete
    /// Thursday, or the budget keeps paying for a session that isn't happening.
    ///
    /// Only sessions this integration created are ever removed; anything
    /// entered by hand is left alone.
    static func apply(_ events: [ICSEvent], to plan: Plan, source: String = "trainingpeaks") -> Result {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let windowStart = cal.date(byAdding: .day, value: -pastDays, to: today),
              let windowEnd = cal.date(byAdding: .day, value: futureDays, to: today)
        else { return Result(added: 0, updated: 0, removed: 0) }

        let inWindow = events.filter { $0.start >= windowStart && $0.start <= windowEnd }
        // Only what's still a workout. A session the coach turned into a rest
        // day keeps its id, and used to stay on the plan because of it.
        let sessions = inWindow.compactMap { event in interpret(event).map { (event.uid, $0) } }
        let locked = events.contains { isPremiumNotice($0.summary) }
        // A feed only speaks for the days it covers. TrainingPeaks sends about
        // five days of history, so a session older than that has scrolled off,
        // not been cancelled, and stays as the record of what was planned.
        let covered = max(windowStart, min(today, inWindow.map { cal.startOfDay(for: $0.start) }.min() ?? today))
        return reconcile(sessions, covered: covered, locked: locked, to: plan, source: source)
    }

    /// Match sessions by id against what's stored from the same source.
    /// `covered` is the first day the source speaks for.
    static func reconcile(_ sessions: [(String, ParsedWorkout)], covered: Date, locked: Bool, to plan: Plan, source: String) -> Result {
        let feedIDs = Set(sessions.map(\.0))
        let windowEnd = Calendar.current.date(byAdding: .day, value: futureDays, to: Calendar.current.startOfDay(for: Date())) ?? Date()

        var existing: [String: PlannedWorkout] = [:]
        for workout in plan.plannedWorkouts where workout.source == source {
            if let id = workout.externalID { existing[id] = workout }
        }

        var added = 0
        var updated = 0

        for (uid, parsed) in sessions {
            if let match = existing[uid] {
                let changed = match.date != parsed.date
                    || match.name != parsed.name
                    || match.minutes != parsed.minutes
                    || match.categoryRaw != parsed.category.rawValue
                    || match.intensityRaw != parsed.intensity.rawValue
                    || match.hour != parsed.hour
                    || match.minute != parsed.minute
                    || match.details != parsed.details
                    || match.tss != parsed.tss
                    || match.distanceMiles != parsed.distanceMiles
                    || match.lengthUnknown != parsed.lengthUnknown
                if changed {
                    // A different session now, so it earns its own workout.
                    if match.name != parsed.name { match.workoutBuilt = false }
                    match.date = parsed.date
                    match.name = parsed.name
                    match.minutes = parsed.minutes
                    match.hour = parsed.hour
                    match.minute = parsed.minute
                    match.category = parsed.category
                    match.intensity = parsed.intensity
                    match.details = parsed.details
                    match.tss = parsed.tss
                    match.distanceMiles = parsed.distanceMiles
                    match.lengthUnknown = parsed.lengthUnknown
                    updated += 1
                }
            } else {
                let new = PlannedWorkout(date: parsed.date,
                                   name: parsed.name,
                                   minutes: parsed.minutes,
                                   hour: parsed.hour,
                                   minute: parsed.minute,
                                   category: parsed.category,
                                   intensity: parsed.intensity,
                                   details: parsed.details,
                                   source: source,
                                   externalID: uid,
                                   tss: parsed.tss,
                                   distanceMiles: parsed.distanceMiles)
                new.lengthUnknown = parsed.lengthUnknown
                plan.plannedWorkouts.append(new)
                added += 1
            }
        }

        // Anything imported, inside the days covered, and no longer in the
        // feed. When the feed is locked it says nothing about the plan, so
        // only a notice imported by an earlier version goes.
        let stale = plan.plannedWorkouts.filter {
            $0.source == source
                && (isPremiumNotice($0.name)
                    || (!locked && $0.completedAt == nil && $0.date >= covered && $0.date <= windowEnd
                        && !feedIDs.contains($0.externalID ?? "")))
        }
        let staleIDs = Set(stale.map(\.persistentModelID))
        if !staleIDs.isEmpty {
            plan.plannedWorkouts.removeAll { staleIDs.contains($0.persistentModelID) }
            stale.forEach { $0.modelContext?.delete($0) }
        }

        plan.buildImportedWorkouts()

        return Result(added: added, updated: updated, removed: stale.count, needsPremium: locked && sessions.isEmpty)
    }

    // MARK: - Interpreting one event

    struct ParsedWorkout {
        let date: Date
        let name: String
        let minutes: Int
        let hour: Int
        let minute: Int
        let category: WorkoutCategory
        let intensity: WorkoutIntensity
        let details: String?
        let tss: Double?
        let distanceMiles: Double?
        /// Nothing said how long, so `minutes` is a guess.
        var lengthUnknown = false
    }

    /// Turn a calendar event into a session. Rest days and non-workout events
    /// return nil so they don't clutter the plan or add phantom calories.
    static func interpret(_ event: ICSEvent) -> ParsedWorkout? {
        let text = ([event.summary, event.description ?? ""]).joined(separator: "\n")
        let lower = text.lowercased()

        // TrainingPeaks publishes notes, metrics, and day-off markers into the
        // same calendar as the sessions.
        // Judged by the title: "tomorrow is a rest day" in the notes of a long
        // run used to drop the run.
        let title = cleanName(event.summary).lowercased()
        if isPremiumNotice(title) { return nil }
        if title.contains("rest day") || title.hasPrefix("day off") || title == "rest" || title == "off" { return nil }

        // A stated duration, then what the steps add up to, then the
        // calendar's own start and end (often just an hour's slot), and only
        // then a time mentioned somewhere in the notes.
        let found = labelledDuration(in: text) ?? WorkoutText.minutes(in: event.summary) ?? titleDuration(event.summary)
            ?? WorkoutText.minutes(in: event.description ?? "") ?? event.minutes ?? duration(in: text)
        let minutes = found ?? 60
        guard (5...24 * 60).contains(minutes) else { return nil }

        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: event.start)

        let tssValue = number(in: text, labels: ["planned tss", "tss"])
        let distance = miles(in: text)

        return ParsedWorkout(
            date: cal.startOfDay(for: event.start),
            name: cleanName(event.summary),
            minutes: minutes,
            // All-day entries have no meaningful time; 7 am is a better
            // default than midnight for a reminder and a fueling window.
            hour: event.isAllDay ? 7 : (comps.hour ?? 7),
            minute: event.isAllDay ? 0 : (comps.minute ?? 0),
            category: sportCategory(title: title, notes: lower),
            intensity: intensity(text: lower, tss: tssValue, minutes: minutes),
            details: event.description,
            tss: tssValue,
            distanceMiles: distance,
            lengthUnknown: found == nil)
    }

    /// A time in the title is the length, unless it's one part of a round.
    static func titleDuration(_ title: String) -> Int? {
        WorkoutText.runWalk(in: title) == nil ? duration(in: title) : nil
    }

    /// Strip the noise TrainingPeaks prefixes onto event titles so the card
    /// shows the workout's name, not its metadata.
    static func cleanName(_ summary: String) -> String {
        var name = summary
        for prefix in ["Planned:", "Workout:", "TP:"] {
            if name.lowercased().hasPrefix(prefix.lowercased()) {
                name = String(name.dropFirst(prefix.count))
            }
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Workout" : name
    }

    private static func labelledDuration(in text: String) -> Int? {
        // "Duration: 1:30" / "Planned Duration: 01:30:00"
        guard let match = text.firstMatch(
            of: /(?i)(?:planned\s+)?(?:duration|time)\s*[:\-]?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?(?!\s*[ap]\.?m)/) else { return nil }
        let total = (Int(match.1) ?? 0) * 60 + (Int(match.2) ?? 0)
        return total >= 5 ? total : nil
    }

    /// Find a planned duration. Handles "Duration: 1:30", "1h 45m", "90 min".
    ///
    /// The units have to be whole words after a whole number: "6 hill repeats"
    /// isn't six hours, and "hold 145 HR" isn't forty-five.
    static func duration(in text: String) -> Int? {
        if let labelled = labelledDuration(in: text) { return labelled }
        // "1h 30m" / "1 hr 30 min" / "1h30" / "1.5 hours"
        if let match = text.firstMatch(of: /(?i)(?:^|[^\d.:])(\d{1,2})(\.\d+)?\s*(?:hours?|hrs?|h)(?![a-z])\s*(?:(\d{1,2})(?!\d)\s*(?:minutes?|mins?|m)?(?![a-z]))?/) {
            let hours = Double("\(match.1)\(match.2 ?? "")") ?? 0
            let total = Int((hours * 60).rounded()) + (match.3.flatMap { Int($0) } ?? 0)
            if (5...12 * 60).contains(total) { return total }
        }
        // "90 min"
        if let match = text.firstMatch(of: /(?i)(?:^|[^\d.:])(\d{2,3})\s*(?:minutes?|mins?)\b/) {
            return Int(match.1)
        }
        return nil
    }

    /// A labelled distance in miles, whatever unit the coach writes in.
    static func miles(in text: String) -> Double? {
        guard let match = text.firstMatch(
            of: /(?i)distance\s*[:\-]?\s*(\d+(?:[.,]\d+)?)\s*(km|kilomet|mi\b|miles?|m\b|met|yd|yard)?/),
              let value = Double(match.1.replacingOccurrences(of: ",", with: ".")) else { return nil }
        switch match.2?.lowercased() {
        case "km", "kilomet": return value * 0.621371
        case "m", "met": return value / 1609.34
        case "yd", "yard": return value / 1760
        default: return value
        }
    }

    /// Pull a labelled number ("TSS: 85", "Distance: 20.5 mi") out of the text.
    static func number(in text: String, labels: [String]) -> Double? {
        for label in labels {
            let pattern = try? Regex("(?i)\(NSRegularExpression.escapedPattern(for: label))\\s*[:\\-]?\\s*([0-9]+(?:\\.[0-9]+)?)")
            if let pattern, let match = text.firstMatch(of: pattern),
               let range = match.output[1].range,
               let value = Double(text[range]) {
                return value
            }
        }
        return nil
    }

    /// The title says what the session is; the notes only get a say when it
    /// doesn't. "Keep your core tight" doesn't make a ride a gym session.
    private static func sportCategory(title: String, notes: String) -> WorkoutCategory {
        let named = category(for: title)
        return named == .other ? category(for: notes) : named
    }

    /// Map the sport in the title onto the app's coarse workout categories —
    /// which is all the fueling engine needs, since it cares about glycogen
    /// demand rather than the specific sport. Matched on the start of each
    /// word, so "tomorrow" isn't a row and "skills" isn't a ski.
    static func category(for lower: String) -> WorkoutCategory {
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func has(_ stems: [String]) -> Bool { words.contains { w in stems.contains { w.hasPrefix($0) } } }

        // A recovery ride is still a ride.
        if !Sport.named(in: lower).isEmpty || has(["brick", "triathlon", "duathlon", "elliptical", "cardio", "trainer", "skiing", "xc"])
            || words.contains("ski") {
            return .cardio
        }
        if has(["yoga", "stretch", "mobility", "foam", "pilates", "rehab", "physio"]) { return .mobility }
        if has(["strength", "gym", "weight", "lift", "squat", "deadlift", "bench", "core", "resistance", "crossfit"]) { return .strength }
        if has(["soccer", "football", "basketball", "tennis", "hockey", "climb", "surf", "golf", "match", "game", "practice"]) { return .sports }
        return .other
    }

    /// How hard the session is meant to be.
    ///
    /// TSS is the honest signal when the plan published one: 100 TSS is an
    /// hour at threshold by definition, so TSS per hour recovers roughly the
    /// intensity factor. Failing that, coaches name their sessions in a
    /// remarkably consistent vocabulary.
    static func intensity(text lower: String, tss: Double?, minutes: Int) -> WorkoutIntensity {
        if let tss, tss > 0, minutes > 0 {
            let perHour = tss / (Double(minutes) / 60.0)
            switch perHour {
            case ..<55:  return .easy
            case ..<80:  return .moderate
            default:     return .hard
            }
        }

        // Not "interval": run and walk intervals are the gentlest thing a
        // coach sets, and Intervals.icu puts its own name in the notes.
        let hard = ["vo2", "threshold", "race", "max", "anaerobic",
                    "sprint", "hard", "hiit", "test", "ftp", "tt ", "time trial",
                    "hill repeat", "sweet spot"]
        let easy = ["recovery", "easy", "z1", "z2", "zone 1", "zone 2", "shakeout",
                    "spin", "active recovery", "openers", "aerobic base"]

        if hard.contains(where: lower.contains) { return .hard }
        if easy.contains(where: lower.contains) { return .easy }
        return .moderate
    }
}

/// A training calendar other than TrainingPeaks: any app that publishes one.
struct TrainingFeed: Codable, Identifiable, Equatable {
    var id: String { name }
    var name: String
    var url: String
    var lastSync: Date?

    var source: String { "calendar:\(name)" }
    var isIntervals: Bool { Self.isIntervals(url) }
    static func isIntervals(_ link: String) -> Bool {
        guard let host = TrainingPeaksSync.normalize(link)?.host()?.lowercased() else { return false }
        return host == "intervals.icu" || host.hasSuffix(".intervals.icu")
    }
}

extension Plan {
    var trainingFeeds: [TrainingFeed] {
        get { extraFeedsData.flatMap { try? JSONDecoder().decode([TrainingFeed].self, from: $0) } ?? [] }
        set { extraFeedsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// Past sessions stay as history. Upcoming ones go with the link: nothing
    /// would ever update them again.
    func disconnectCalendar(source: String) {
        if source == "trainingpeaks" {
            trainingPeaksFeedURL = nil
            trainingPeaksLastSync = nil
        } else {
            trainingFeeds.removeAll { $0.source == source }
        }
        let today = Calendar.current.startOfDay(for: Date())
        let doomed = plannedWorkouts.filter { $0.source == source && $0.date >= today && $0.completedAt == nil }
        plannedWorkouts.removeAll { p in doomed.contains { $0 === p } }
        doomed.forEach { $0.modelContext?.delete($0) }
    }

    /// Whether fueling (carbs an hour, sodium, before and after) belongs on
    /// screen: athletes always, anyone else once a training plan is linked.
    func showsFueling(_ profile: UserProfile) -> Bool { profile.mode == .athlete || hasTrainingFeed }

    var hasTrainingFeed: Bool { trainingPeaksConnected || !trainingFeeds.isEmpty || Intervals.isConnected }

    /// The stalest connected calendar's last sync; nil when one never has.
    var oldestFeedSync: Date? {
        let dates = (trainingPeaksConnected ? [trainingPeaksLastSync] : []) + trainingFeeds.map(\.lastSync)
            + (Intervals.isConnected ? [UserDefaults.standard.object(forKey: "intervals.lastSync") as? Date] : [])
        return dates.contains(nil) ? nil : dates.compactMap { $0 }.min()
    }
}
