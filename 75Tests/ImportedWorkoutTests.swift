import XCTest
import SwiftData
@testable import _5

/// Imported sessions becoming workouts, and recorded workouts checking
/// planned sessions off.
@MainActor
final class ImportedWorkoutTests: XCTestCase {
    private var container: ModelContainer!
    private var plan: Plan!
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }

    override func setUp() async throws {
        let schema = Schema([
            UserProfile.self, Plan.self, DayLog.self, WorkoutLog.self, FoodLog.self, PhotoEntry.self,
            WorkoutPreset.self, PresetExercise.self, SetLog.self, WorkoutScheduleEntry.self, Supplement.self,
            MeasurementLog.self, LabResult.self, SavedMeal.self, SavedMealItem.self, PlannedWorkout.self,
            SweatTest.self, CycleEntry.self, MealSlot.self, CustomExercise.self,
            MealAssignment.self, PrepSession.self, PreparedBatch.self, GroceryPurchase.self,
            GroceryExtra.self, MealPlanWindow.self
        ])
        container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        plan = Plan(startDate: today, startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        container.mainContext.insert(plan)
    }

    @discardableResult
    private func add(_ name: String, day: Int = 0, minutes: Int = 60, category: WorkoutCategory = .cardio,
                     intensity: WorkoutIntensity = .hard, details: String? = nil) -> PlannedWorkout {
        let p = PlannedWorkout(date: cal.date(byAdding: .day, value: day, to: today)!, name: name,
                               minutes: minutes, category: category, intensity: intensity, details: details,
                               source: "trainingpeaks", externalID: UUID().uuidString)
        plan.plannedWorkouts.append(p)
        return p
    }

    private func recorded(_ name: String, hour: Int = 7, minutes: Int = 60,
                          category: WorkoutCategory = .cardio) -> RecordedWorkout {
        RecordedWorkout(id: UUID().uuidString, name: name,
                        start: cal.date(bySettingHour: hour, minute: 0, second: 0, of: today)!,
                        minutes: minutes, category: category)
    }

    // MARK: Building workouts

    func testSyncingBuildsAWorkout() {
        let start = cal.date(byAdding: .day, value: 2, to: today)!
        let stamp = start.formatted(.iso8601.year().month().day().dateSeparator(.omitted))
        let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:a\nDTSTART;VALUE=DATE:\(stamp)\nSUMMARY:Bike - Tempo\nDESCRIPTION:Duration: 1:30\nEND:VEVENT\nEND:VCALENDAR"
        _ = TrainingPeaksSync.apply(ICSParser.parse(ics), to: plan)
        let preset = plan.preset(named: "Bike - Tempo")
        XCTAssertEqual(preset?.defaultMinutes, 90)
        XCTAssertEqual(preset?.category, .cardio)
        XCTAssertEqual(preset?.notes, "Duration: 1:30")

        _ = TrainingPeaksSync.apply(ICSParser.parse(ics.replacingOccurrences(of: "1:30", with: "2:00")), to: plan)
        XCTAssertEqual(plan.presets.count, 1, "re-syncing doesn't stack copies")
        XCTAssertEqual(plan.preset(named: "Bike - Tempo")?.defaultMinutes, 120, "coach edits carry over")

        _ = TrainingPeaksSync.apply([], to: plan)
        XCTAssertTrue(plan.presets.isEmpty, "a cancelled session takes its workout with it")
    }

    func testSameNameSharesOneAndTheNextOneWins() {
        add("Easy Run", day: 5, minutes: 80)
        add("Easy Run", day: 1, minutes: 40)
        plan.buildImportedWorkouts()
        XCTAssertEqual(plan.presets.map(\.defaultMinutes), [40])
    }

    func testEditedAndOwnWorkoutsAreLeftAlone() {
        let own = WorkoutPreset(name: "Easy Run", defaultMinutes: 33)
        plan.presets.append(own)
        let p = add("Easy Run")
        let q = add("Tempo Run")
        plan.buildImportedWorkouts()
        XCTAssertEqual(own.defaultMinutes, 33)
        plan.preset(named: "Tempo Run")!.defaultMinutes = 45
        q.minutes = 70
        plan.buildImportedWorkouts()
        XCTAssertEqual(plan.preset(named: "Tempo Run")?.defaultMinutes, 45)
        plan.plannedWorkouts.removeAll { $0 === p || $0 === q }
        plan.buildImportedWorkouts()
        XCTAssertEqual(plan.presets.count, 2)
    }

    func testADeletedWorkoutStaysDeletedUntilOpened() {
        let p = add("Swim")
        plan.buildImportedWorkouts()
        plan.presets.removeAll()
        plan.buildImportedWorkouts()
        XCTAssertTrue(plan.presets.isEmpty)
        XCTAssertNotNil(plan.presetToOpen(for: TrainingSession(p)))
        XCTAssertEqual(plan.presets.count, 1)
    }

    func testReadsExercisesFromStrengthNotes() {
        let notes = """
        Warm up 10 min easy
        1. Barbell Squat 3x8 @ 185 lb
        A2) Romanian Deadlift: 3 x 10 @ 60kg
        - 3 sets of 12 Walking Lunges
        Plank 3x30 sec
        Pull ups 4x8-10
        Bike 2x20min
        """
        let found = CoachNotes.exercises(in: notes)
        XCTAssertEqual(found.map(\.name), ["Barbell Squat", "Romanian Deadlift", "Walking Lunges", "Pull ups"])
        XCTAssertEqual(found.map(\.sets), [3, 3, 3, 4])
        XCTAssertEqual(found.map(\.reps), [8, 10, 12, 8])
        XCTAssertEqual(found.map(\.weightLbs), [185, 132, nil, nil])
    }

    // MARK: Recorded workouts

    func testARecordedRideChecksOffThePlannedOne() {
        add("Bike - Threshold", minutes: 90)
        XCTAssertTrue(plan.record(recorded("Cycling · Garmin Connect", hour: 17, minutes: 85)))
        let s = plan.allSessions(on: today)[0]
        XCTAssertTrue(s.completed)
        XCTAssertEqual(s.hour, 17)
        XCTAssertEqual(s.intensity, .hard, "Health doesn't know the effort; the plan does")
    }

    func testARecordedRideReplacesThePlannedNumbers() {
        let p = add("Bike - Threshold", minutes: 90)
        p.tss = 90
        let estimated = CalorieEngine.trainingBurn(plan: plan, on: today)
        var w = recorded("Cycling · Garmin Connect", hour: 17, minutes: 80)
        w.stats = RecordedStats(calories: 712, miles: 24.3, heartRate: 151)
        _ = plan.record(w)
        XCTAssertNotEqual(estimated, 712)
        XCTAssertEqual(CalorieEngine.trainingBurn(plan: plan, on: today), 712)
        let s = plan.allSessions(on: today)[0]
        XCTAssertEqual(s.name, "Bike - Threshold")
        XCTAssertEqual(s.minutes, 80)
        XCTAssertEqual(s.tss, 80, "planned score, for the time actually ridden")
        XCTAssertEqual(s.recorded?.distanceAndHeartRate, "24.3 mi · 151 bpm avg")
        XCTAssertEqual(plan.dayLog(on: today)?.workouts.map(\.name), ["Bike - Threshold"])
    }

    func testMeasurementsThatArriveLateFillInWithoutOverwriting() {
        var w = recorded("Running · Strava")
        w.stats.miles = 6
        _ = plan.record(w)
        var twin = recorded("Running · Garmin Connect")
        twin.stats = RecordedStats(calories: 500, miles: 9, heartRate: 150)
        XCTAssertFalse(plan.record(twin))
        let log = plan.dayLog(on: today)!.workouts[0]
        XCTAssertEqual(log.recorded, RecordedStats(calories: 500, miles: 6, heartRate: 150))
        XCTAssertFalse(log.fill(from: twin.stats), "nothing new the second time")
    }

    func testARunGoesToTheNearestOfTwoPlanned() {
        add("Easy Run", minutes: 30, intensity: .easy)
        let pm = add("Track Run", minutes: 40)
        pm.hour = 18
        _ = plan.record(recorded("Running · Garmin Connect", hour: 17, minutes: 45))
        let sessions = plan.allSessions(on: today)
        XCTAssertEqual(sessions.filter(\.completed).map(\.name), ["Track Run"])
    }

    func testTheWrongSportOrAShortOneDoesNot() {
        add("Long Run w/ strides", minutes: 90)
        _ = plan.record(recorded("Walking · Runkeeper", hour: 6, minutes: 60))
        _ = plan.record(recorded("Cycling · Strava", hour: 9, minutes: 90))
        _ = plan.record(recorded("Running · Strava", hour: 12, minutes: 15))
        XCTAssertFalse(plan.allSessions(on: today)[0].completed)
        _ = plan.record(recorded("Running · Strava", hour: 15, minutes: 88))
        XCTAssertTrue(plan.allSessions(on: today)[0].completed)
    }

    func testGarminAndStravaSendingTheSameRideCountsOnce() {
        XCTAssertTrue(plan.record(recorded("Cycling · Garmin Connect")))
        XCTAssertFalse(plan.record(recorded("Cycling · Strava", minutes: 58)))
        XCTAssertTrue(plan.record(recorded("Cycling · Strava", hour: 18)), "a second ride is a second ride")
        XCTAssertEqual(plan.dayLog(on: today)?.workouts.count, 2)
    }

    func testCheckedOffThenRecordedCountsOnce() {
        add("Bike - Threshold", minutes: 90)
        let day = ensureDay(plan: plan, date: today)
        day.setCheckedOff(plan.sessions(on: today)[0], true)
        _ = plan.record(recorded("Cycling · Garmin Connect", hour: 17, minutes: 95))
        XCTAssertEqual(day.workouts.count, 1)
        XCTAssertEqual(day.workoutMinutes, 95)
        XCTAssertTrue(plan.allSessions(on: today)[0].completed)
        XCTAssertTrue(plan.bonusWorkouts(on: today).isEmpty)
    }

    // MARK: Copies already stored

    private func stored(_ name: String, at minutes: Int, _ length: Int, _ category: WorkoutCategory = .cardio, id: String? = UUID().uuidString) -> WorkoutLog {
        let log = WorkoutLog(name: name, minutes: length, category: category)
        log.healthKitID = id
        log.createdAt = today.addingTimeInterval(TimeInterval(minutes * 60))
        if id == nil { log.startHour = minutes / 60; log.startMinute = minutes % 60 }
        ensureDay(plan: plan, date: today).workouts.append(log)
        return log
    }

    /// What builds before December 10 left behind.
    func testStoredCopiesOfOneWorkoutBecomeOne() {
        let day = ensureDay(plan: plan, date: today)
        let ids = (0..<12).map { "ride-\($0)" }
        for (i, id) in ids.enumerated() { _ = stored("Cycling · App \(i)", at: 420 + i % 3, 60 - i % 4, id: id) }
        let lifted = stored("Workout · Strava", at: 1080, 50, .other)
        lifted.recordedHeartRate = 121
        let mine = stored("Push Day", at: 1082, 48, .strength, id: nil)
        mine.sets = [SetLog(exerciseName: "Bench Press", setIndex: 0, reps: 5, weightLbs: 185)]
        _ = stored("Walking · Garmin Connect", at: 720, 25)
        XCTAssertGreaterThan(day.workoutMinutes, 800)

        XCTAssertEqual(plan.mergeDuplicateWorkouts(), 12)
        XCTAssertEqual(day.workouts.map(\.minutes).sorted(), [25, 50, 60])
        let push = day.workouts.first { $0.minutes == 50 }!
        XCTAssertEqual([push.name, push.category.rawValue], ["Push Day", "strength"])
        XCTAssertEqual(push.sets.map(\.exerciseName), ["Bench Press"], "the sets came along")
        XCTAssertEqual(push.recordedHeartRate, 121)

        XCTAssertEqual(plan.mergeDuplicateWorkouts(), 0)
        let known = Set(day.workouts.compactMap(\.healthKitID)).union(plan.ignoredHealthIDs)
        XCTAssertTrue(known.isSuperset(of: ids), "the next sync doesn't bring them back")
    }

    func testSeparateWorkoutsStaySeparate() {
        _ = stored("Running · Garmin Connect", at: 420, 40)
        _ = stored("Running · Garmin Connect", at: 1020, 40)
        _ = stored("Strength · Garmin Connect", at: 465, 45, .strength)
        _ = stored("Easy Run", at: 420, 40, id: nil)
        let twice = ["A", "B"].map { stored($0, at: 1200, 30, .strength, id: nil) }
        XCTAssertEqual(plan.mergeDuplicateWorkouts(), 1, "only the run logged by hand and by the watch")
        XCTAssertEqual(plan.dayLog(on: today)?.workouts.count, 5)
        XCTAssertTrue(twice.allSatisfy { $0.modelContext != nil }, "two logged by hand are the person's call")
    }

    func testAnotherAppsCardioIsntCountedOnTopOfTheWatch() throws {
        _ = stored("Running · Garmin Connect", at: 420, 40)
        var file = OtherAppImport(sources: [.hevy])
        file.workouts = [.init(start: today.addingTimeInterval(421 * 60), name: "Morning Run", minutes: 39),
                         .init(start: today, name: "Running (jogging)", minutes: 41, hasTime: false),
                         .init(start: today.addingTimeInterval(900 * 60), name: "Evening Run", minutes: 30)]
        let receipt = try file.apply(to: plan, context: container.mainContext, unit: .lb)
        XCTAssertEqual([receipt.workouts, receipt.alreadyThere], [1, 2])
        XCTAssertEqual(plan.dayLog(on: today)?.workoutMinutes, 70)
    }
}
