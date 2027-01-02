import CoreLocation
import HealthKit

/// Everything a device recorded during one workout, read from Health when it's
/// looked at and never stored: where it went, how high, how hard.
struct WorkoutRecording {
    struct Beat: Identifiable { let id: Int; let minute: Double, bpm: Double }
    struct Climb: Identifiable { let id: Int; let mile: Double, feet: Double }
    /// `length` is in whole splits: 1, or less for the last part of one.
    struct Split: Identifiable { let id: Int; let length: Double, seconds: Double; var isWhole = true; var pace: Double { seconds / length } }

    /// The app that recorded the route, or the workout if there isn't one.
    var source: String
    var route: [CLLocation] = []
    var beats: [Beat] = []

    private static let metersPerMile = 1609.344

    /// Points good enough to draw, thinned so a long ride stays smooth.
    static func clean(_ points: [CLLocation], limit: Int = 1500) -> [CLLocation] {
        let good = points.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy < 100 && CLLocationCoordinate2DIsValid($0.coordinate) }
            .sorted { $0.timestamp < $1.timestamp }
        guard good.count > limit else { return good }
        let step = Double(good.count - 1) / Double(limit - 1)
        return (0..<limit).map { good[Int((Double($0) * step).rounded())] }
    }

    /// Feet climbed. Small wobbles are GPS, not hills.
    var ascentFeet: Double? {
        let heights = route.filter { $0.verticalAccuracy > 0 }.map(\.altitude)
        guard var low = heights.first else { return nil }
        var total = 0.0
        for h in heights {
            if h > low + 3 { total += h - low; low = h } else if h < low { low = h }
        }
        return total * 3.28084
    }

    var climbs: [Climb] {
        var meters = 0.0, out: [Climb] = [], last: CLLocation?
        for (i, p) in route.enumerated() {
            if let last { meters += p.distance(from: last) }
            last = p
            if p.verticalAccuracy > 0, i.isMultiple(of: max(1, route.count / 160)) {
                out.append(Climb(id: i, mile: meters / Self.metersPerMile, feet: p.altitude * 3.28084))
            }
        }
        return out
    }

    /// Time for each mile (or kilometer), and the last part of one.
    func splits(every miles: Double = 1) -> [Split] {
        let whole = Self.metersPerMile * miles
        guard let first = route.first else { return [] }
        var out: [Split] = [], meters = 0.0, last = first, from = first.timestamp
        for p in route.dropFirst() {
            let leg = p.distance(from: last), time = p.timestamp.timeIntervalSince(last.timestamp)
            var used = 0.0
            while leg > 0, meters + leg - used >= whole {
                used += whole - meters
                let at = last.timestamp.addingTimeInterval(time * used / leg)
                out.append(Split(id: out.count + 1, length: 1, seconds: at.timeIntervalSince(from)))
                from = at
                meters = 0
            }
            meters += leg - used
            last = p
        }
        let rest = meters / whole
        if rest > 0.05 { out.append(Split(id: out.count + 1, length: rest, seconds: last.timestamp.timeIntervalSince(from), isWhole: false)) }
        return out
    }
}

extension HealthKitService {
    /// The recording behind a logged workout. Looked up by time rather than
    /// by the one copy that was counted: Garmin's may have the heart rate and
    /// another app's the map.
    @MainActor
    func recording(of log: WorkoutLog, on date: Date) async -> WorkoutRecording? {
        #if DEBUG
        if CommandLine.arguments.contains("-seedRoute") { return .sample(minutes: log.minutes) }
        #endif
        let found = await healthRecording(of: log, on: date)
        if let found, found.route.count > 1, !found.beats.isEmpty { return found }
        guard let more = await Intervals.shared.recording(of: log, on: date) else { return found }
        guard var mine = found else { return more }
        if mine.route.count < 2, more.route.count > 1 { mine.route = more.route; mine.source = more.source }
        if mine.beats.isEmpty { mine.beats = more.beats }
        return mine
    }

    @MainActor
    private func healthRecording(of log: WorkoutLog, on date: Date) async -> WorkoutRecording? {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return nil }
        let start = Calendar.current.startOfDay(for: date).addingTimeInterval(TimeInterval(log.minutesOfDay * 60))
        let copies = await workouts(overlapping: start, start.addingTimeInterval(TimeInterval(max(1, log.minutes) * 60)), mine: false)
        guard let main = copies.first(where: { $0.uuid.uuidString == log.healthKitID }) ?? copies.first else { return nil }

        var result = WorkoutRecording(source: main.sourceRevision.source.name)
        for copy in [main] + copies.filter({ $0.uuid != main.uuid }) {
            let points = WorkoutRecording.clean(await route(of: copy))
            if points.count > 1 {
                result.route = points
                result.source = copy.sourceRevision.source.name
                break
            }
        }
        result.beats = await heartRate(from: main.startDate, to: main.endDate)
        return result
    }

    private func route(of workout: HKWorkout) async -> [CLLocation] {
        let found = HKSampleQueryDescriptor(predicates: [.sample(type: HKSeriesType.workoutRoute(),
                                                                 predicate: HKQuery.predicateForObjects(from: workout))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let routes = ((try? await found.result(for: store)) ?? []).compactMap { $0 as? HKWorkoutRoute }
        var points: [CLLocation] = []
        for route in routes {
            do {
                for try await p in HKWorkoutRouteQueryDescriptor(route).results(for: store) { points.append(p) }
            } catch { continue }
        }
        return points
    }

    /// Averages over about sixty slices of the workout.
    private func heartRate(from start: Date, to end: Date) async -> [WorkoutRecording.Beat] {
        let slice = max(10, Int(end.timeIntervalSince(start) / 60))
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate),
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .discreteAverage, anchorDate: start, intervalComponents: DateComponents(second: slice))
        guard let stats = try? await query.result(for: store) else { return [] }
        let unit = HKUnit.count().unitDivided(by: .minute())
        return stats.statistics().compactMap { s in s.averageQuantity().map { (s.startDate, $0.doubleValue(for: unit)) } }
            .enumerated().map { WorkoutRecording.Beat(id: $0, minute: $1.0.timeIntervalSince(start) / 60, bpm: $1.1) }
    }
}

#if DEBUG
extension WorkoutRecording {
    /// A made-up lap of a park, for screenshots and tests.
    static func sample(minutes: Int) -> WorkoutRecording {
        let n = 400, start = Date().addingTimeInterval(-Double(minutes * 60))
        let route = (0...n).map { i -> CLLocation in
            let f = Double(i) / Double(n), a = f * 2 * .pi
            return CLLocation(coordinate: CLLocationCoordinate2D(latitude: 40.7812 + 0.0135 * sin(a) + 0.003 * sin(3 * a),
                                                                 longitude: -73.9665 + 0.0095 * cos(a) + 0.0025 * cos(2 * a)),
                              altitude: 30 + 14 * sin(a * 2), horizontalAccuracy: 5, verticalAccuracy: 5,
                              timestamp: start.addingTimeInterval(f * Double(minutes * 60)))
        }
        return WorkoutRecording(source: "Sample", route: route, beats: (0..<60).map {
            Beat(id: $0, minute: Double($0 * minutes) / 60, bpm: 128 + 22 * sin(Double($0) / 9) + Double($0) * 0.3)
        })
    }
}
#endif
