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
}
