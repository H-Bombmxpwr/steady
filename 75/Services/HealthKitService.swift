import Foundation
import HealthKit
import UIKit

/// Two-way Apple Health sync — this is also the Garmin/Watch bridge, since
/// those devices write to Health and we read from it.
///
/// Writes (replacing this app's earlier samples for the day, so edits don't
/// double-count): weight, water, dietary energy, protein, workouts.
/// Reads: weight from other sources (scale/Garmin), daily steps, sleep.
///
/// Anything here that takes a plan, a day or a workout runs on the main actor:
/// they belong to the screen's context, and reading one from another thread
/// while the screen does crashes the app.
final class HealthKitService {
    static let shared = HealthKitService()
    let store = HKHealthStore()
    private var watching = false
    @MainActor private var askedThisLaunch = false

    static let enabledKey = "health.sync"
    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    private var weightType: HKQuantityType { HKQuantityType(.bodyMass) }
    private var waterType: HKQuantityType { HKQuantityType(.dietaryWater) }
    private var energyType: HKQuantityType { HKQuantityType(.dietaryEnergyConsumed) }
    private var proteinType: HKQuantityType { HKQuantityType(.dietaryProtein) }
    /// The rest of the nutrition panel. Added sugar and trans fat have no
    /// place in Health.
    private static let nutrients: [(type: HKQuantityType, unit: HKUnit, amount: (NutritionFacts) -> Double)] = [
        (HKQuantityType(.dietaryCarbohydrates), .gram(), \.carbsGrams),
        (HKQuantityType(.dietaryFatTotal), .gram(), \.fatGrams),
        (HKQuantityType(.dietaryFatSaturated), .gram(), \.saturatedFatGrams),
        (HKQuantityType(.dietaryFiber), .gram(), \.fiberGrams),
        (HKQuantityType(.dietarySugar), .gram(), \.sugarGrams),
        (HKQuantityType(.dietaryCholesterol), .gramUnit(with: .milli), \.cholesterolMg),
        (HKQuantityType(.dietarySodium), .gramUnit(with: .milli), \.sodiumMg),
        (HKQuantityType(.dietaryPotassium), .gramUnit(with: .milli), \.potassiumMg),
        (HKQuantityType(.dietaryCalcium), .gramUnit(with: .milli), \.calciumMg),
        (HKQuantityType(.dietaryIron), .gramUnit(with: .milli), \.ironMg)
    ]
    private var stepsType: HKQuantityType { HKQuantityType(.stepCount) }
    private var sleepType: HKCategoryType { HKCategoryType(.sleepAnalysis) }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Setup also asks for what it would otherwise have you type in. Nobody
    /// else is asked: the answers are only used there.
    func requestAuthorization(forSetup: Bool = false) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        var toWrite: Set<HKSampleType> = [weightType, waterType, energyType, proteinType,
                                          HKObjectType.workoutType()]
        toWrite.formUnion(Self.nutrients.map(\.type))
        var toRead: Set<HKObjectType> = [weightType, stepsType, sleepType,
                                         HKObjectType.workoutType(),
                                         HKSeriesType.workoutRoute(),
                                         // What a recorded workout measured.
                                         HKQuantityType(.activeEnergyBurned),
                                         HKQuantityType(.heartRate),
                                         HKQuantityType(.restingHeartRate),
                                         HKQuantityType(.heartRateVariabilitySDNN),
                                         HKQuantityType(.distanceWalkingRunning),
                                         HKQuantityType(.distanceCycling),
                                         HKQuantityType(.distanceSwimming)]
        if forSetup {
            toRead.formUnion([HKQuantityType(.height), HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)])
        }
        do {
            try await store.requestAuthorization(toShare: toWrite, read: toRead)
            return true
        } catch {
            return false
        }
    }

    struct AboutMe {
        var heightInches: Double?
        var weightLbs: Double?
        var birthDate: Date?
        var sex: BiologicalSex?
    }

    /// What Health knows about you, for filling in setup.
    func aboutMe() async -> AboutMe {
        var me = AboutMe()
        me.heightInches = await latest(HKQuantityType(.height), in: .inch())
        me.weightLbs = await latest(weightType, in: .pound())
        me.birthDate = (try? store.dateOfBirthComponents()).flatMap { Calendar.current.date(from: $0) }
        switch try? store.biologicalSex().biologicalSex {
        case .female: me.sex = .female
        case .male: me.sex = .male
        case .other: me.sex = .unspecified
        default: break
        }
        return me
    }

    private func latest(_ type: HKQuantityType, in unit: HKUnit) async -> Double? {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type)],
                                            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        return (try? await query.result(for: store))?.first?.quantity.doubleValue(for: unit)
    }

    // MARK: - Arrivals

    /// Bring in new workouts and weigh-ins the moment they reach Health, app
    /// open or not. Steady can't make Garmin or a watch send sooner, so being
    /// there when they do is as fresh as it gets.
    @MainActor
    func watchForArrivals(_ arrived: @escaping @MainActor () async -> Void) {
        guard isEnabled, !watching, HKHealthStore.isHealthDataAvailable() else { return }
        watching = true
        for type in [HKObjectType.workoutType(), weightType] as [HKSampleType] {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else { done(); return }
                Task { @MainActor in
                    await arrived()
                    // Health stops waking the app if it isn't told.
                    done()
                }
            })
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }

    /// When a Garmin device's data last showed up; nil if it never has.
    static let garminSeenKey = "health.garminSeen"
    static var usesGarmin: Bool { UserDefaults.standard.object(forKey: garminSeenKey) != nil }

    // MARK: - Write (day totals, replace-then-save)

    /// Push a day's logged totals to Health, replacing whatever this app
    /// wrote for that day earlier.
    @MainActor
    func syncDay(_ day: DayLog) async {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return }
        let dayStart = Calendar.current.startOfDay(for: day.date)
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)!
        // Samples land mid-day so they sort naturally among other sources.
        let sampleDate = min(Date(), Calendar.current.date(byAdding: .hour, value: 12, to: dayStart)!)

        // Only what's allowed: Health refuses the whole batch over one type it
        // hasn't been given, which would take calories and weight down too.
        let nutrients = Self.nutrients.filter { store.authorizationStatus(for: $0.type) == .sharingAuthorized }
        for type in [weightType, waterType, energyType, proteinType] + nutrients.map(\.type) {
            await deleteOwnSamples(of: type, from: dayStart, to: dayEnd)
        }

        var samples: [HKQuantitySample] = []
        if let w = day.weight {
            samples.append(HKQuantitySample(
                type: weightType,
                quantity: HKQuantity(unit: .pound(), doubleValue: w),
                start: sampleDate, end: sampleDate))
        }
        if day.water > 0 {
            samples.append(HKQuantitySample(
                type: waterType,
                quantity: HKQuantity(unit: .fluidOunceUS(), doubleValue: day.water),
                start: sampleDate, end: sampleDate))
        }
        if day.totalCalories > 0 {
            samples.append(HKQuantitySample(
                type: energyType,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: Double(day.totalCalories)),
                start: sampleDate, end: sampleDate))
        }
        if day.totalProtein > 0 {
            samples.append(HKQuantitySample(
                type: proteinType,
                quantity: HKQuantity(unit: .gram(), doubleValue: Double(day.totalProtein)),
                start: sampleDate, end: sampleDate))
        }
        samples += Self.samples(of: day.totalFacts, nutrients: nutrients, at: sampleDate)
        if !samples.isEmpty {
            try? await store.save(samples)
        }
    }

    /// One total per nutrient. Zero usually means the source didn't say, so
    /// it's left out rather than recorded as none.
    static func samples(of facts: NutritionFacts,
                        nutrients: [(type: HKQuantityType, unit: HKUnit, amount: (NutritionFacts) -> Double)] = nutrients,
                        at date: Date) -> [HKQuantitySample] {
        nutrients.compactMap { n in
            let amount = n.amount(facts)
            guard amount > 0 else { return nil }
            return HKQuantitySample(type: n.type, quantity: HKQuantity(unit: n.unit, doubleValue: amount), start: date, end: date)
        }
    }

    /// Log a workout to Health when it's recorded in the app: as the sport it
    /// was, at the time it happened. Skipped when a watch already put the same
    /// one there, which would count it twice in Health.
    @MainActor
    func saveWorkout(_ log: WorkoutLog, on date: Date) async {
        guard isEnabled, HKHealthStore.isHealthDataAvailable(), log.healthKitID == nil, log.minutes > 0 else { return }
        let activity = Self.activity(named: log.name, category: log.category)
        let length = TimeInterval(log.minutes * 60)
        let planned = Calendar.current.startOfDay(for: date).addingTimeInterval(TimeInterval(log.minutesOfDay * 60))
        // Logged as it finished: Health won't take a workout that ends later.
        let start = min(planned, Date().addingTimeInterval(-length))
        let end = start.addingTimeInterval(length)
        guard await workouts(overlapping: start, end, mine: false).isEmpty else { return }

        let config = HKWorkoutConfiguration()
        config.activityType = activity
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        do {
            try await builder.beginCollection(at: start)
            try await builder.endCollection(at: end)
            try await builder.finishWorkout()
        } catch { /* Health write is best-effort */ }
    }

    /// Take back Steady's own copy of a workout: it was deleted here, or the
    /// watch's recording of the same one has arrived.
    func removeOwnWorkouts(from start: Date, minutes: Int) async {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return }
        let mine = await workouts(overlapping: start, start.addingTimeInterval(TimeInterval(max(1, minutes) * 60)), mine: true)
        if !mine.isEmpty { try? await store.delete(mine) }
    }

    /// Workouts sharing more than half of the shorter one's time.
    func workouts(overlapping start: Date, _ end: Date, mine: Bool) async -> [HKWorkout] {
        let own = HKQuery.predicateForObjects(from: HKSource.default())
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end),
            mine ? own : NSCompoundPredicate(notPredicateWithSubpredicate: own)
        ])
        let found: [HKWorkout] = await withCheckedContinuation { cont in
            store.execute(HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                                        limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, _ in
                cont.resume(returning: (results as? [HKWorkout]) ?? [])
            })
        }
        return found.filter {
            let shared = min($0.endDate, end).timeIntervalSince(max($0.startDate, start))
            return shared * 2 > min($0.endDate.timeIntervalSince($0.startDate), end.timeIntervalSince(start))
        }
    }

    private static func activity(named name: String, category: WorkoutCategory) -> HKWorkoutActivityType {
        let sports = Sport.named(in: name)
        if sports.count == 1, let sport = sports.first {
            switch sport {
            case .bike: return .cycling
            case .run: return .running
            case .swim: return .swimming
            case .row: return .rowing
            case .walk: return name.lowercased().contains("hik") ? .hiking : .walking
            }
        }
        switch category {
        case .cardio: return .mixedCardio
        case .strength: return .traditionalStrengthTraining
        case .mobility: return .flexibility
        case .sports: return .crossTraining
        case .other: return .other
        }
    }

    private func deleteOwnSamples(of type: HKSampleType, from: Date, to: Date) async {
        let datePredicate = HKQuery.predicateForSamples(withStart: from, end: to)
        let sourcePredicate = HKQuery.predicateForObjects(from: HKSource.default())
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, sourcePredicate])
        let samples: [HKSample] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: predicate,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, _ in
                cont.resume(returning: results ?? [])
            }
            store.execute(q)
        }
        if !samples.isEmpty {
            try? await store.delete(samples)
        }
    }

    // MARK: - Read

    /// Daily step counts for the last `days` days, keyed by start-of-day.
    func dailySteps(days: Int) async -> [Date: Int] {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return [:] }
        let cal = Calendar.current
        let end = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end))!
        return await withCheckedContinuation { cont in
            let q = HKStatisticsCollectionQuery(
                quantityType: stepsType,
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end),
                options: .cumulativeSum,
                anchorDate: cal.startOfDay(for: end),
                intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, collection, _ in
                var out: [Date: Int] = [:]
                collection?.enumerateStatistics(from: start, to: end) { stat, _ in
                    if let sum = stat.sumQuantity() {
                        out[stat.startDate] = Int(sum.doubleValue(for: .count()))
                    }
                }
                cont.resume(returning: out)
            }
            store.execute(q)
        }
    }

    /// Hours asleep per night, keyed by the wake-up day. Nights Health missed
    /// come from Intervals.icu when it's connected.
    func nightlySleepHours(days: Int) async -> [Date: Double] {
        await nightlySleep(days: days).hours
    }

    /// The same, keeping what bedtime needs: the last week's nights and when
    /// they got up. Call it when the app opens, while Health can be read.
    /// Returns the recorded nights; `typed` fills the ones nothing recorded.
    @discardableResult
    func refreshSleepWeek(typed: [Date: Double] = [:]) async -> [Date: Double] {
        let (recorded, wakes) = await nightlySleep(days: 14)
        let hours = recorded.merging(typed) { r, _ in r }
        if let last = hours[Calendar.current.startOfDay(for: Date())] { SleepNote.save(last) }
        let recent = (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: Date())) }
        let week = SleepWeek(nights: recent.prefix(7).compactMap { hours[$0] }, wakes: recent.compactMap { wakes[$0] })
        // Nothing back usually means Health is locked or still syncing, and
        // last week's nights are better than none. Off means off.
        if !week.nights.isEmpty || !(isEnabled || Intervals.isConnected) { week.save() }
        return recorded
    }

    /// Read the last two weeks, and keep them where the daily score looks.
    @MainActor @discardableResult
    func bringInSleep(for plan: Plan) async -> [Date: Double] {
        let nights = await refreshSleepWeek(typed: plan.typedSleep)
        if plan.keepSleep(nights) { try? plan.modelContext?.save() }
        return nights
    }

    private func nightlySleep(days: Int) async -> (hours: [Date: Double], wakes: [Date: Int]) {
        let nights = await healthSleep(days: days)
        let out = await Intervals.shared.sleep(days: days).merging(nights.hours) { $1 }
        if let last = out[Calendar.current.startOfDay(for: Date())] { SleepNote.save(last) }
        return (out, nights.wakes)
    }

    /// Asleep stages only, and the minute of the day each night ended.
    private func healthSleep(days: Int) async -> (hours: [Date: Double], wakes: [Date: Int]) {
        #if DEBUG
        if Self.demo {
            let today = Calendar.current.startOfDay(for: Date())
            let hours = Dictionary(uniqueKeysWithValues: [7.2, 8.1, 6.4, 7.8, 8.3, 7.0, 7.6].enumerated().prefix(days + 1).map {
                (Calendar.current.date(byAdding: .day, value: -$0.offset, to: today)!, $0.element)
            })
            return (hours, hours.mapValues { _ in 6 * 60 + 30 })
        }
        #endif
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return ([:], [:]) }
        let cal = Calendar.current
        let end = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end))!
        let samples: [HKCategorySample] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: sleepType,
                                  predicate: HKQuery.predicateForSamples(withStart: start, end: end),
                                  limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, results, _ in
                cont.resume(returning: (results as? [HKCategorySample]) ?? [])
            }
            store.execute(q)
        }
        // A Watch and the iPhone (or a sleep app) often record the same night;
        // summing both would double it. Merge overlapping asleep intervals
        // per night, then total them.
        var intervals: [Date: [(Date, Date)]] = [:]
        for s in samples {
            guard HKCategoryValueSleepAnalysis.allAsleepValues
                .contains(HKCategoryValueSleepAnalysis(rawValue: s.value) ?? .inBed) else { continue }
            intervals[cal.startOfDay(for: s.endDate), default: []].append((s.startDate, s.endDate))
        }
        var out: [Date: Double] = [:]
        var wakes: [Date: Int] = [:]
        for (day, spans) in intervals {
            let merged = Self.joined(spans, gap: 0)
            out[day] = merged.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) } / 3600
            // The night is the long stretch; a nap later on isn't getting up.
            if let night = Self.joined(merged, gap: 90 * 60).max(by: { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }) {
                let c = cal.dateComponents([.hour, .minute], from: night.1)
                wakes[day] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        }
        return (out, wakes)
    }

    /// Spans that touch, or sit within `gap` seconds of each other, as one.
    private static func joined(_ spans: [(Date, Date)], gap: TimeInterval) -> [(Date, Date)] {
        var out: [(Date, Date)] = []
        for span in spans.sorted(by: { $0.0 < $1.0 }) {
            if let last = out.last, span.0.timeIntervalSince(last.1) <= gap {
                out[out.count - 1].1 = max(last.1, span.1)
            } else {
                out.append(span)
            }
        }
        return out
    }

    #if DEBUG
    /// `-seedSleep`: a simulator has no nights of its own.
    private static let demo = ProcessInfo.processInfo.arguments.contains("-seedSleep")
    #endif

    /// Resting heart rate and heart rate variability by day.
    func recovery(days: Int) async -> Recovery {
        var out = await healthRecovery(days: days)
        out.resting = await Intervals.shared.resting(days: days).merging(out.resting) { $1 }
        // Measured differently there, so it's one or the other.
        if out.hrv.isEmpty { out.hrv = await Intervals.shared.hrv(days: days) }
        return out
    }

    /// From whatever watch writes them to Health.
    private func healthRecovery(days: Int) async -> Recovery {
        #if DEBUG
        if Self.demo {
            let today = Calendar.current.startOfDay(for: Date())
            func days(_ last: Double, _ usual: Double) -> [Date: Double] {
                Dictionary(uniqueKeysWithValues: (0..<14).map { (Calendar.current.date(byAdding: .day, value: -$0, to: today)!, $0 == 0 ? last : usual) })
            }
            return Recovery(resting: days(55, 48), hrv: days(61, 72))
        }
        #endif
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return Recovery() }
        async let resting = dailyAverage(.restingHeartRate, unit: .count().unitDivided(by: .minute()), days: days)
        async let hrv = dailyAverage(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), days: days)
        return await Recovery(resting: resting, hrv: hrv)
    }

    private func dailyAverage(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> [Date: Double] {
        let cal = Calendar.current
        let end = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end))!
        return await withCheckedContinuation { cont in
            let q = HKStatisticsCollectionQuery(
                quantityType: HKQuantityType(id),
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end),
                options: .discreteAverage, anchorDate: cal.startOfDay(for: end),
                intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, collection, _ in
                var out: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: end) { stat, _ in
                    if let value = stat.averageQuantity()?.doubleValue(for: unit) { out[stat.startDate] = value }
                }
                cont.resume(returning: out)
            }
            store.execute(q)
        }
    }

    /// Weight samples written by other apps/devices (scale, Garmin, Watch),
    /// keyed by day — used to auto-fill days the user didn't weigh in-app.
    func externalWeights(days: Int) async -> [Date: Double] {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return [:] }
        let cal = Calendar.current
        let end = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end))!
        let datePredicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let notMine = NSCompoundPredicate(notPredicateWithSubpredicate:
            HKQuery.predicateForObjects(from: HKSource.default()))
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, notMine])
        let samples: [HKQuantitySample] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: weightType, predicate: predicate,
                                  limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, results, _ in
                cont.resume(returning: (results as? [HKQuantitySample]) ?? [])
            }
            store.execute(q)
        }
        var out: [Date: Double] = [:]
        for s in samples {
            out[cal.startOfDay(for: s.startDate)] = s.quantity.doubleValue(for: .pound())
        }
        return out
    }

    /// Pull external weights into the plan (fills days with no in-app weigh-in).
    @MainActor
    func importExternalWeights(into plan: Plan) async -> Int {
        let weights = await externalWeights(days: 90)
        var imported = 0
        for (date, lbs) in weights {
            guard date >= plan.importStart else { continue }
            let day = ensureDay(plan: plan, date: date)
            if day.weight == nil {
                day.weight = (lbs * 10).rounded() / 10
                imported += 1
            }
        }
        return imported
    }

    // MARK: - Workout import (Apple Watch / Garmin via Health)

    /// Workouts recorded by other apps and devices — Apple Watch, Garmin
    /// Connect, Strava all land in Health and flow in here.
    private func externalWorkouts(days: Int) async -> [HKWorkout] {
        guard isEnabled, HKHealthStore.isHealthDataAvailable() else { return [] }
        let cal = Calendar.current
        let end = Date()
        let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end))!
        let datePredicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let notMine = NSCompoundPredicate(notPredicateWithSubpredicate:
            HKQuery.predicateForObjects(from: HKSource.default()))
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, notMine])
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                                  limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, results, _ in
                cont.resume(returning: (results as? [HKWorkout]) ?? [])
            }
            store.execute(q)
        }
    }

    /// Import external workouts as WorkoutLogs so watch runs and Garmin
    /// rides count toward workout minutes and the streak without retyping.
    /// Each Health workout imports once (UUID remembered on the log).
    ///
    /// On the main actor because it edits the plan: the dashboard and a
    /// return to the foreground can both ask at once, and everything after
    /// the fetch has to run as one step or a workout could import twice.
    @MainActor
    func importExternalWorkouts(into plan: Plan) async -> Int {
        // Someone who connected before calories, distance, and heart rate
        // were read gets asked for those once; iOS ignores the repeat.
        if isEnabled, !askedThisLaunch, UIApplication.shared.applicationState == .active {
            askedThisLaunch = true
            _ = await requestAuthorization()
        }
        let workouts = await externalWorkouts(days: 90)
        guard !workouts.isEmpty else { return 0 }
        if let last = workouts.last(where: { $0.sourceRevision.source.bundleIdentifier.lowercased().hasPrefix("com.garmin") }) {
            UserDefaults.standard.set(last.endDate, forKey: Self.garminSeenKey)
        }
        let logs = plan.days.flatMap(\.workouts)
        var known = Set(logs.compactMap(\.healthKitID)).union(plan.ignoredHealthIDs)
        var arrived: [RecordedWorkout] = []
        var imported = 0
        var filledIn = false
        for w in workouts {
            let id = w.uuid.uuidString
            if let log = logs.first(where: { $0.healthKitID == id }) {
                // Measurements can reach Health after the workout does.
                if log.fill(from: Self.stats(w)) { filledIn = true }
                continue
            }
            guard !known.contains(id), w.startDate >= plan.importStart else { continue }
            let minutes = Int((w.duration / 60).rounded())
            guard minutes >= 1 else { continue }

            let recorded = RecordedWorkout(
                id: id, name: Self.workoutName(w), start: w.startDate, minutes: minutes,
                outdoor: (w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool) == false,
                category: Self.category(for: w.workoutActivityType),
                stats: Self.stats(w))
            if plan.record(recorded) { imported += 1; arrived.append(recorded) }
            known.insert(id)
        }
        if imported > 0 || filledIn { try? plan.modelContext?.save() }
        for w in arrived { await removeOwnWorkouts(from: w.start, minutes: w.minutes) }
        return imported
    }

    /// A workout another app put in Health, and what became of it here.
    struct Seen: Identifiable {
        enum State {
            case counted, duplicate, deleted
            var label: String {
                switch self {
                case .counted: "counted"
                case .duplicate: "same workout as another, counted once"
                case .deleted: "you deleted it here"
                }
            }
        }
        let id: String, name: String, source: String, start: Date, minutes: Int, state: State
    }

    @MainActor
    func recentWorkouts(days: Int, plan: Plan) async -> [Seen] {
        guard isEnabled else { return [] }
        let known = Set(plan.days.flatMap(\.workouts).compactMap(\.healthKitID))
        return await externalWorkouts(days: days).filter { $0.startDate >= plan.importStart && $0.duration >= 60 }
            .sorted { $0.startDate > $1.startDate }
            .map { w in
                let id = w.uuid.uuidString
                let recorded = RecordedWorkout(id: id, name: "", start: w.startDate, minutes: Int(w.duration / 60),
                                               category: Self.category(for: w.workoutActivityType))
                let twin = plan.dayLog(on: w.startDate)?.workouts.contains(where: recorded.overlaps) ?? false
                return Seen(id: id, name: Self.activityLabel(w.workoutActivityType), source: w.sourceRevision.source.name,
                            start: w.startDate, minutes: recorded.minutes,
                            state: known.contains(id) ? .counted : twin ? .duplicate : .deleted)
            }
    }

    private static func stats(_ w: HKWorkout) -> RecordedStats {
        func total(_ type: HKQuantityType, _ unit: HKUnit) -> Double? {
            w.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit)
        }
        let miles = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling),
                     HKQuantityType(.distanceSwimming)]
            .compactMap { total($0, .mile()) }
            .max()
        let bpm = w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?
            .doubleValue(for: .count().unitDivided(by: .minute()))
        return RecordedStats(
            calories: total(HKQuantityType(.activeEnergyBurned), .kilocalorie()).flatMap { $0 >= 1 ? Int($0.rounded()) : nil },
            miles: miles.flatMap { $0 > 0 ? $0 : nil },
            heartRate: bpm.map { Int($0.rounded()) })
    }

    /// "Running · Garmin Connect" — activity plus where it came from.
    private static func workoutName(_ w: HKWorkout) -> String {
        let source = w.sourceRevision.source.name
        let activity = activityLabel(w.workoutActivityType)
        return source.isEmpty ? activity : "\(activity) · \(source)"
    }

    private static func category(for type: HKWorkoutActivityType) -> WorkoutCategory {
        switch type {
        case .running, .walking, .cycling, .hiking, .swimming, .elliptical,
             .rowing, .stairClimbing, .stairs, .highIntensityIntervalTraining,
             .jumpRope, .crossCountrySkiing, .mixedCardio:
            return .cardio
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining:
            return .strength
        case .yoga, .flexibility, .pilates, .cooldown, .taiChi, .mindAndBody:
            return .mobility
        case .basketball, .soccer, .tennis, .golf, .baseball, .softball,
             .volleyball, .pickleball, .racquetball, .badminton, .hockey,
             .lacrosse, .rugby, .americanFootball, .tableTennis, .squash,
             .martialArts, .boxing, .kickboxing, .climbing, .surfingSports,
             .paddleSports, .snowboarding, .downhillSkiing, .skatingSports:
            return .sports
        default:
            return .other
        }
    }

    private static func activityLabel(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "Running"
        case .walking: return "Walking"
        case .cycling: return "Cycling"
        case .hiking: return "Hiking"
        case .swimming: return "Swimming"
        case .elliptical: return "Elliptical"
        case .rowing: return "Rowing"
        case .stairClimbing, .stairs: return "Stairs"
        case .highIntensityIntervalTraining: return "HIIT"
        case .jumpRope: return "Jump Rope"
        case .mixedCardio: return "Cardio"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength"
        case .coreTraining: return "Core"
        case .yoga: return "Yoga"
        case .flexibility, .cooldown: return "Stretching"
        case .pilates: return "Pilates"
        case .basketball: return "Basketball"
        case .soccer: return "Soccer"
        case .tennis: return "Tennis"
        case .golf: return "Golf"
        case .pickleball: return "Pickleball"
        case .martialArts: return "Martial Arts"
        case .boxing: return "Boxing"
        case .climbing: return "Climbing"
        case .snowboarding: return "Snowboarding"
        case .downhillSkiing: return "Skiing"
        default: return "Workout"
        }
    }
}

/// How the body is coping, read against its own normal.
struct Recovery {
    var resting: [Date: Double] = [:]
    var hrv: [Date: Double] = [:]

    var isEmpty: Bool { resting.isEmpty && hrv.isEmpty }

    /// The latest reading in the last two days, and the average of the month
    /// before it. No baseline until there's a week to compare with.
    static func latest(_ days: [Date: Double], today: Date = Calendar.current.startOfDay(for: Date())) -> (now: Double, usual: Double?)? {
        let sorted = days.sorted { $0.key < $1.key }
        guard let last = sorted.last, last.key.days(to: today) <= 1 else { return nil }
        let before = sorted.dropLast().map(\.value)
        return (last.value, before.count >= 7 ? before.reduce(0, +) / Double(before.count) : nil)
    }

    /// Only said when a number is clearly off its own baseline. One reading is
    /// a hint, not a verdict, so nothing in the plan changes because of it.
    var note: String? {
        let rhr = Self.latest(resting), v = Self.latest(hrv)
        let high = rhr.flatMap { r in r.usual.map { r.now >= $0 + 5 } } ?? false
        let low = v.flatMap { r in r.usual.map { r.now <= $0 * 0.8 } } ?? false
        switch (high, low) {
        case (true, true): return "Resting heart rate is up and variability is down against your usual. A good day to keep it easy."
        case (true, false): return "Resting heart rate is higher than your usual. Poor sleep, heat, or a hard block can all do that."
        case (false, true): return "Variability is lower than your usual. See how you feel before going hard."
        case (false, false): return nil
        }
    }
}
