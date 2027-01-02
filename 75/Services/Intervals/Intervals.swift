import CoreLocation
import Foundation
import Observation
import SwiftData

/// The Intervals.icu connection: planned sessions, finished activities,
/// fitness and recovery in; the Day Plan, and the day's food if you want, out.
///
/// It feeds the same places everything else does. A planned session is an
/// imported `PlannedWorkout`, a finished one goes through `Plan.record`, so
/// one that Apple Health has as well still counts once.
@MainActor @Observable
final class Intervals {
    static let shared = Intervals()
    nonisolated static let name = "Intervals.icu"
    nonisolated static let source = "intervals"

    nonisolated static let connectedKey = "intervals.connected"
    nonisolated static let sendPlanKey = "intervals.sendPlan"
    nonisolated static let sendImportedKey = "intervals.sendImported"
    nonisolated static let sendDayKey = "intervals.sendDay"
    private static let sentKey = "intervals.sent"
    private static let lastSyncKey = "intervals.lastSync"
    private static let daySentKey = "intervals.daySent"
    private static let weightsKey = "intervals.weights"

    nonisolated static var isConnected: Bool {
        #if DEBUG
        if isDemo { return true }
        #endif
        return UserDefaults.standard.bool(forKey: connectedKey)
    }

    /// Whether there's a way in at all, in this build.
    nonisolated static var canConnect: Bool {
        #if DEBUG
        true
        #else
        IntervalsSignIn.clientID.isEmpty == false
        #endif
    }

    /// For tests to answer in place of the server.
    @ObservationIgnored var session: URLSession = .shared
    @ObservationIgnored var testCredential: IntervalsAPI.Credential?
    @ObservationIgnored private var line: Task<Void, Never>?
    @ObservationIgnored private var soon: Task<Void, Never>?
    @ObservationIgnored private var activitiesByDay: [String: [IntervalsAPI.Activity]] = [:]
    /// Kept while the app is open, the ones with no map too: a list of
    /// workouts asks every time it appears.
    @ObservationIgnored private var recordings: [String: WorkoutRecording] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard

    private(set) var days: [String: IntervalsAPI.Wellness] = [:]
    /// Why the last sync didn't work, if it didn't.
    private(set) var problem: String?

    private init() {
        #if DEBUG
        if Self.isDemo { days = Self.sampleDays(); return }
        #endif
        if let data = try? Data(contentsOf: Self.file), let kept = try? JSONDecoder().decode([String: IntervalsAPI.Wellness].self, from: data) {
            days = kept
        }
    }

    var lastSync: Date? { defaults.object(forKey: Self.lastSyncKey) as? Date }

    private var api: IntervalsAPI? {
        guard let credential = testCredential ?? (Self.isConnected ? IntervalsVault.load() : nil) else { return nil }
        return IntervalsAPI(credential: credential, session: session)
    }

    /// One at a time: two syncs at once could each create the same event.
    private func inLine<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = line
        let task = Task { await before?.value; return try await work() }
        line = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: - Connecting

    func connect(_ credential: IntervalsAPI.Credential) async throws {
        // Asked for something small first, so a wrong key fails here.
        let api = IntervalsAPI(credential: credential, session: session)
        let today = DayKey.string(Date())
        try await api.send("GET", "athlete/0/wellness", query: ["oldest": today, "newest": today])
        IntervalsVault.save(credential)
        defaults.set(true, forKey: Self.connectedKey)
        problem = nil
    }

    /// Sessions already done stay as history; upcoming ones go, because
    /// nothing would update them again. What Steady put there is taken back.
    func disconnect(plan: Plan) async {
        await leave()
        let start = Calendar.current.startOfDay(for: Date())
        let doomed = plan.plannedWorkouts.filter { $0.source == Self.source && $0.date >= start && $0.completedAt == nil }
        plan.plannedWorkouts.removeAll { p in doomed.contains { $0 === p } }
        doomed.forEach { $0.modelContext?.delete($0) }
    }

    /// Take back what was sent and forget the account.
    func leave() async {
        try? await inLine { [self] in
            if let api {
                let today = DayKey.string(Date())
                for (_, event) in sent where !event.gone && event.day >= today { _ = try? await api.send("DELETE", "athlete/0/events/\(event.id)") }
                if case .token = api.credential { _ = try? await api.send("DELETE", "disconnect-app") }
            }
            forget()
        }
    }

    /// Everything this phone keeps about the account.
    func forget() {
        soon?.cancel()
        IntervalsVault.save(nil)
        for key in [Self.connectedKey, Self.sendPlanKey, Self.sendImportedKey, Self.sendDayKey, Self.sentKey, Self.lastSyncKey, Self.daySentKey, Self.weightsKey] {
            defaults.removeObject(forKey: key)
        }
        days = [:]
        activitiesByDay = [:]
        recordings = [:]
        problem = nil
        try? FileManager.default.removeItem(at: Self.file)
    }

    // MARK: - Syncing

    func sync(plan: Plan) async throws -> TrainingPeaksSync.Result {
        guard api != nil else { return .init(added: 0, updated: 0, removed: 0) }
        do {
            let result = try await inLine { [self] in try await syncNow(plan: plan) }
            problem = nil
            return result
        } catch {
            problem = error.localizedDescription
            throw error
        }
    }

    private func syncNow(plan: Plan) async throws -> TrainingPeaksSync.Result {
        guard let api else { return .init(added: 0, updated: 0, removed: 0) }
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        func key(_ offset: Int) -> String { DayKey.string(cal.date(byAdding: .day, value: offset, to: today) ?? today) }

        async let events = api.list(IntervalsAPI.Event.self, "athlete/0/events", ["oldest": key(-7), "newest": key(TrainingPeaksSync.futureDays)])
        async let activities = api.list(IntervalsAPI.Activity.self, "athlete/0/activities", ["oldest": key(-14), "newest": key(1)])
        async let wellness = api.list(IntervalsAPI.Wellness.self, "athlete/0/wellness",
                                      ["oldest": key(-120), "newest": key(0), "fields": IntervalsAPI.wellnessFields])
        let (planned, done, body) = try await (events, activities, wellness)

        adopt(planned, from: key(-7))
        let ours = Set(sent.values.map(\.id))
        let sessions = planned.filter { !ours.contains($0.id) && !($0.externalId ?? "").hasPrefix(IntervalsOutgoing.prefix) }.compactMap(Self.read)
        let result = TrainingPeaksSync.reconcile(sessions, covered: today, locked: false, to: plan, source: Self.source)

        activitiesByDay = Dictionary(grouping: done) { String(($0.startDateLocal ?? "").prefix(10)) }
        record(done, in: plan)
        days = Dictionary(body.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        keepDays()
        fillWeights(in: plan, health: await HealthKitService.shared.externalWeights(days: 120))

        try await pushNow(plan: plan)
        defaults.set(Date(), forKey: Self.lastSyncKey)
        return result
    }

    /// A planned session, or nil for notes, targets and days off.
    nonisolated static func read(_ event: IntervalsAPI.Event) -> (String, TrainingPeaksSync.ParsedWorkout)? {
        guard let category = event.category, category == "WORKOUT" || category.hasPrefix("RACE"),
              let start = IntervalsAPI.date(event.startDateLocal) else { return nil }
        let type = event.type ?? "", name = (event.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? label(type) : name
        if ["rest", "rest day", "day off", "off"].contains(title.lowercased()) { return nil }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: start)
        // Midnight is how a session with no set time arrives.
        let timed = (clock.hour ?? 0) * 60 + (clock.minute ?? 0) > 0
        let notes = event.description ?? ""
        let found = length(event, title: title, notes: notes)
        let minutes = found ?? 60
        guard (5...24 * 60).contains(minutes) else { return nil }
        let load = event.icuTrainingLoad.flatMap { $0 > 0 ? $0 : nil }
        let named = category.hasPrefix("RACE") && load == nil ? "race " : ""
        return ("icu-\(event.id)", .init(
            date: Calendar.current.startOfDay(for: start), name: title, minutes: minutes,
            hour: timed ? clock.hour ?? 7 : 7, minute: timed ? clock.minute ?? 0 : 0,
            category: kind(type) ?? TrainingPeaksSync.category(for: title.lowercased()),
            intensity: TrainingPeaksSync.intensity(text: named + (title + "\n" + (event.description ?? "")).lowercased(), tss: load, minutes: minutes),
            details: event.description.flatMap { $0.isEmpty ? nil : $0 }, tss: load,
            distanceMiles: event.distance.flatMap { $0 > 0 ? $0 / 1609.344 : nil }, lengthUnknown: found == nil))
    }

    /// The steps, and a run and walk written out in words, say more than a
    /// length typed in beside them.
    nonisolated private static func length(_ event: IntervalsAPI.Event, title: String, notes: String) -> Int? {
        func whole(_ minutes: Double) -> Int { Int(minutes.rounded()) }
        if let steps = event.workoutDoc?.minutes { return whole(steps) }
        if let total = WorkoutText.runWalk(in: title + "\n" + notes)?.total { return whole(total) }
        if let seconds = event.movingTime, seconds > 0 { return whole(seconds / 60) }
        return WorkoutText.minutes(in: title) ?? TrainingPeaksSync.titleDuration(title)
            ?? WorkoutText.minutes(in: notes) ?? TrainingPeaksSync.duration(in: notes)
    }

    nonisolated static func kind(_ type: String) -> WorkoutCategory? {
        switch type {
        case "WeightTraining", "Crossfit": .strength
        case "Yoga", "Pilates": .mobility
        case "Soccer", "Tennis", "Golf", "RockClimbing", "Pickleball", "Badminton", "Squash", "Surfing": .sports
        case "", "Workout", "Other": nil
        default: .cardio
        }
    }

    /// Named as Apple Health would name it, so the two match up.
    nonisolated static func label(_ type: String) -> String {
        switch type {
        case "Ride", "VirtualRide", "GravelRide", "MountainBikeRide", "EBikeRide", "TrackRide", "Cyclocross": "Cycling"
        case "Run", "VirtualRun", "TrailRun": "Running"
        case "Swim", "OpenWaterSwim": "Swimming"
        case "WeightTraining": "Strength"
        case "Rowing", "VirtualRow": "Rowing"
        case "Walk": "Walking"
        case "Hike": "Hiking"
        case "", "Workout", "Other": "Workout"
        // "AlpineSki" → "Alpine Ski"
        default: type.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }
        }
    }

    nonisolated static func read(_ activity: IntervalsAPI.Activity) -> RecordedWorkout? {
        guard activity.source != "STRAVA", let start = IntervalsAPI.date(activity.startDateLocal), let type = activity.type,
              let seconds = activity.movingTime, seconds >= 60 else { return nil }
        return RecordedWorkout(id: "icu-\(activity.id)", name: label(type), start: start, minutes: Int((seconds / 60).rounded()),
                               outdoor: false, category: kind(type) ?? .other,
                               stats: RecordedStats(calories: activity.calories.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
                                                    miles: activity.distance.flatMap { $0 > 0 ? $0 / 1609.344 : nil },
                                                    heartRate: activity.averageHeartrate.flatMap { $0 > 0 ? Int($0.rounded()) : nil }))
    }

    private func record(_ activities: [IntervalsAPI.Activity], in plan: Plan) {
        let known = Set(plan.days.flatMap(\.workouts).compactMap(\.healthKitID)).union(plan.ignoredHealthIDs)
        for w in activities.compactMap(Self.read).sorted(by: { $0.start < $1.start })
        where !known.contains(w.id) && w.start >= plan.importStart && w.start <= Date() {
            _ = plan.record(w)
        }
    }

    /// A weigh-in for days that have none. Once per day: one you clear stays
    /// cleared.
    private func fillWeights(in plan: Plan, health: [Date: Double]) {
        var seen = defaults.dictionary(forKey: Self.weightsKey) as? [String: Double] ?? [:]
        for (key, day) in days {
            guard seen[key] == nil, let kg = day.weight, kg > 20, let date = DayKey.date(key), date >= plan.importStart, health[date] == nil else { continue }
            let lbs = (kg * 2.2046226 * 10).rounded() / 10
            if let log = plan.dayLog(on: date), log.weight != nil { continue }
            ensureDay(plan: plan, date: date).weight = lbs
            seen[key] = lbs
        }
        defaults.set(seen, forKey: Self.weightsKey)
    }

    // MARK: - Sending

    private var sent: [String: IntervalsOutgoing.Sent] {
        get { defaults.data(forKey: Self.sentKey).flatMap { try? JSONDecoder().decode([String: IntervalsOutgoing.Sent].self, from: $0) } ?? [:] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.sentKey) }
    }

    /// Line up what was sent with what's there: found again after a
    /// reinstall, or deleted over there.
    private func adopt(_ events: [IntervalsAPI.Event], from oldest: String) {
        var known = sent
        let ids = Set(events.map(\.id)), last = DayKey.string(Calendar.current.date(byAdding: .day, value: TrainingPeaksSync.futureDays, to: Date()) ?? Date())
        for (key, item) in known where item.day >= oldest && item.day <= last && !ids.contains(item.id) { known[key]?.gone = true }
        let held = Set(known.values.map(\.id))
        for event in events where !held.contains(event.id) {
            guard let key = event.externalId, key.hasPrefix(IntervalsOutgoing.prefix), known[key] == nil else { continue }
            known[key] = .init(id: event.id, day: String((event.startDateLocal ?? "").prefix(10)), fingerprint: "", type: event.type)
        }
        sent = known.filter { $0.value.day >= oldest }
    }

    /// Shortly after the plan changes, so a run of edits is one update.
    func pushSoon(plan: Plan) {
        guard Self.isConnected, !Self.isDemo, defaults.bool(forKey: Self.sendPlanKey) || defaults.bool(forKey: Self.sendDayKey) || !sent.isEmpty else { return }
        soon?.cancel()
        soon = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            do { try await inLine { [self] in try await pushNow(plan: plan) } } catch { problem = error.localizedDescription }
        }
    }

    private func pushNow(plan: Plan) async throws {
        guard let api else { return }
        let today = DayKey.string(Date())
        // Switched off: an empty week, so what was sent is taken back.
        let on = defaults.bool(forKey: Self.sendPlanKey)
        if on || !sent.isEmpty {
            let week = on ? IntervalsOutgoing.week(of: plan, includingImported: defaults.bool(forKey: Self.sendImportedKey)) : .init()
            let changes = IntervalsOutgoing.changes(week, sent: sent, today: today)
            for item in changes.create {
                let data = try await api.send("POST", "athlete/0/events", query: ["upsertOnUid": "false"], body: item.body)
                guard let made = try? IntervalsAPI.decoder.decode(IntervalsAPI.Event.self, from: data) else { throw IntervalsAPI.Problem.unreadable }
                sent[item.key] = .init(id: made.id, day: item.day, fingerprint: item.fingerprint, type: item.type)
            }
            for (id, item, oldKey) in changes.update {
                do {
                    try await api.send("PUT", "athlete/0/events/\(id)", body: item.body)
                    sent[oldKey] = nil
                    sent[item.key] = .init(id: id, day: item.day, fingerprint: item.fingerprint, type: item.type)
                } catch IntervalsAPI.Problem.gone {
                    sent[oldKey] = nil
                    sent[item.key] = .init(id: id, day: item.day, fingerprint: item.fingerprint, type: item.type, gone: true)
                }
            }
            for (key, id) in changes.delete {
                do { try await api.send("DELETE", "athlete/0/events/\(id)") } catch IntervalsAPI.Problem.gone {}
                sent[key] = nil
            }
        }
        if defaults.bool(forKey: Self.sendDayKey) { try await pushDays(plan: plan, api: api) }
    }

    /// Today's and yesterday's food, water and weight.
    private func pushDays(plan: Plan, api: IntervalsAPI) async throws {
        var done = defaults.dictionary(forKey: Self.daySentKey) as? [String: String] ?? [:]
        let borrowed = defaults.dictionary(forKey: Self.weightsKey) as? [String: Double] ?? [:]
        for offset in [-1, 0] {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()), let day = plan.dayLog(on: date) else { continue }
            let key = DayKey.string(date), body = Self.body(of: day, borrowedWeight: borrowed[key])
            let print = body.keys.sorted().map { "\($0)=\(body[$0]!)" }.joined(separator: " ")
            guard !body.isEmpty, done[key] != print else { continue }
            try await api.send("PUT", "athlete/0/wellness/\(key)", body: body)
            done[key] = print
        }
        let oldest = DayKey.string(Calendar.current.date(byAdding: .day, value: -3, to: Date()) ?? Date())
        defaults.set(done.filter { $0.key >= oldest }, forKey: Self.daySentKey)
    }

    static func body(of day: DayLog, borrowedWeight: Double? = nil) -> [String: AnyHashable] {
        var out: [String: AnyHashable] = [:]
        if day.totalCalories > 0 {
            let facts = day.totalFacts
            out = ["kcalConsumed": day.totalCalories, "protein": day.totalProtein,
                   "carbohydrates": Int(facts.carbsGrams.rounded()), "fatTotal": Int(facts.fatGrams.rounded())]
        }
        // Litres.
        if day.water > 0 { out["hydrationVolume"] = (day.water * 0.0295735 * 100).rounded() / 100 }
        if let lbs = day.weight, lbs != borrowedWeight { out["weight"] = (lbs / 2.2046226 * 10).rounded() / 10 }
        return out
    }

    // MARK: - Filling gaps

    func sleep(days count: Int) -> [Date: Double] {
        recent(count) { $0.sleepSecs.flatMap { $0 > 0 ? $0 / 3600 : nil } }
    }

    func resting(days count: Int) -> [Date: Double] { recent(count) { $0.restingHR.flatMap { $0 > 0 ? $0 : nil } } }
    func hrv(days count: Int) -> [Date: Double] { recent(count) { $0.hrv.flatMap { $0 > 0 ? $0 : nil } } }

    private func recent(_ count: Int, _ value: (IntervalsAPI.Wellness) -> Double?) -> [Date: Double] {
        guard Self.isConnected else { return [:] }
        let start = Calendar.current.date(byAdding: .day, value: -count, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        var out: [Date: Double] = [:]
        for (key, day) in days {
            if let date = DayKey.date(key), date >= start, let v = value(day) { out[date] = v }
        }
        return out
    }

    /// Fitness and fatigue by day, oldest first.
    var load: [LoadDay] {
        guard Self.isConnected else { return [] }
        return days.values.compactMap { d in
            guard let date = DayKey.date(d.id), let fitness = d.ctl, let fatigue = d.atl else { return nil }
            return LoadDay(date: date, fitness: fitness, fatigue: fatigue, ramp: d.rampRate)
        }.sorted { $0.date < $1.date }
    }

    /// The route and heart rate of a workout Health has no map for.
    func recording(of log: WorkoutLog, on date: Date) async -> WorkoutRecording? {
        guard let api else { return nil }
        let day = DayKey.string(date)
        if activitiesByDay[day] == nil {
            guard let found = try? await api.list(IntervalsAPI.Activity.self, "athlete/0/activities", ["oldest": day, "newest": day]) else { return nil }
            activitiesByDay[day] = found
        }
        let match = (activitiesByDay[day] ?? []).first { a in
            if let id = log.healthKitID, id == "icu-\(a.id)" { return true }
            return Self.read(a)?.overlaps(log) ?? false
        }
        guard let match else { return nil }
        if let known = recordings[match.id] { return known }
        guard let start = IntervalsAPI.date(match.startDateLocal),
              let streams = try? await api.list(IntervalsAPI.Stream.self, "activity/\(match.id)/streams.json", ["types": "time,latlng,heartrate,altitude"])
        else { return nil }
        // Garmin's name stays on what a Garmin recorded.
        let via = [match.deviceName, Self.name].compactMap { $0 }.joined(separator: " via ")
        let found = Self.recording(streams, start: start, source: via)
        recordings[match.id] = found
        return found
    }

    nonisolated static func recording(_ streams: [IntervalsAPI.Stream], start: Date, source: String) -> WorkoutRecording {
        func stream(_ name: String) -> IntervalsAPI.Stream? { streams.first { $0.type == name } }
        let times = stream("time")?.values ?? [], heights = stream("altitude")?.values ?? []
        var out = WorkoutRecording(source: source)
        func time(_ i: Int) -> Double { i < times.count ? times[i] ?? Double(i) : Double(i) }
        if let spots = stream("latlng") {
            let points = zip(spots.values, spots.second).enumerated().compactMap { i, spot -> CLLocation? in
                guard let lat = spot.0, let lon = spot.1 else { return nil }
                let height = i < heights.count ? heights[i] : nil
                return CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: height ?? 0, horizontalAccuracy: 5,
                                  verticalAccuracy: height == nil ? -1 : 5, timestamp: start.addingTimeInterval(time(i)))
            }
            out.route = WorkoutRecording.clean(points)
        }
        if let heart = stream("heartrate")?.values, heart.count > 1 {
            let size = max(1, heart.count / 60)
            out.beats = stride(from: 0, to: heart.count, by: size).enumerated().compactMap { n, from in
                let slice = heart[from..<min(from + size, heart.count)].compactMap { $0 }.filter { $0 > 0 }
                guard !slice.isEmpty else { return nil }
                return .init(id: n, minute: time(from) / 60, bpm: slice.reduce(0, +) / Double(slice.count))
            }
        }
        return out
    }

    // MARK: - Kept on the phone

    private static let file = URL.applicationSupportDirectory.appendingPathComponent("intervals-days.json")

    private func keepDays() {
        guard testCredential == nil, let data = try? JSONEncoder().encode(days) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    nonisolated static let isDemo: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-seedFitness")
        #else
        false
        #endif
    }()

    #if DEBUG
    /// Ten weeks of a build with an easier week in it.
    private static func sampleDays() -> [String: IntervalsAPI.Wellness] {
        var fitness = 38.0, fatigue = 40.0, out: [String: IntervalsAPI.Wellness] = [:]
        let today = Calendar.current.startOfDay(for: Date())
        for back in (0..<70).reversed() {
            let week = (69 - back) / 7, load = (week == 5 ? 30.0 : 58 + Double(week) * 4) * ([0.3, 1.2, 0.8, 1.5, 0.4, 1.7, 1.6][back % 7])
            fitness += (load - fitness) / 42
            fatigue += (load - fatigue) / 7
            let key = DayKey.string(Calendar.current.date(byAdding: .day, value: -back, to: today)!)
            out[key] = .init(id: key, ctl: fitness, atl: fatigue, rampRate: 4.2)
        }
        return out
    }
    #endif
}
