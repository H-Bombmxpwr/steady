import XCTest
import SwiftData
@testable import _5

/// Set types: labels, lining sets up with last time, and keeping warm-ups
/// and drop sets out of progression.
@MainActor
final class SetTypeTests: XCTestCase {
    private typealias S = Progression.LoggedSet

    // MARK: Storage

    func testNormalIsStoredAsNil() {
        XCTAssertNil(SetType.normal.stored)
        XCTAssertEqual(SetType.warmup.stored, "warmup")
        XCTAssertEqual(SetType(stored: nil), .normal)
        XCTAssertEqual(SetType(stored: "drop"), .drop)
        XCTAssertEqual(SetType(stored: "something-new"), .normal)
        XCTAssertNil(SetLog(exerciseName: "Bench").setType, "old and normal sets read the same")
    }

    // MARK: Labels

    func testWorkingSetsNumberedOthersLettered() {
        XCTAssertEqual(SetSlots.labels([.warmup, .warmup, .normal, .normal, .failure, .drop]),
                       ["W", "W", "1", "2", "F", "D"])
        XCTAssertEqual(SetSlots.labels([.normal, .failure, .normal]), ["1", "F", "3"],
                       "a to-failure set holds its place in the count")
    }

    // MARK: Previous

    func testPreviousMatchesTheSameSlot() {
        let last: [S] = [S(reps: 10, weight: 45, type: .warmup), S(reps: 8, weight: 95, type: .warmup),
                         S(reps: 8, weight: 135), S(reps: 8, weight: 135), S(reps: 6, weight: 135, type: .failure),
                         S(reps: 12, weight: 95, type: .drop)]
        let today: [SetType] = [.warmup, .warmup, .normal, .normal, .normal, .drop]
        XCTAssertEqual(SetSlots.previous(for: today, at: 1, in: last), last[1], "2nd warm-up ↔ 2nd warm-up")
        XCTAssertEqual(SetSlots.previous(for: today, at: 4, in: last), last[4], "3rd working ↔ 3rd working")
        XCTAssertEqual(SetSlots.previous(for: today, at: 5, in: last), last[5])
    }

    func testPreviousIsNilPastLastTime() {
        let last: [S] = [S(reps: 8, weight: 135)]
        XCTAssertNil(SetSlots.previous(for: [.warmup, .normal, .normal], at: 0, in: last))
        XCTAssertEqual(SetSlots.previous(for: [.warmup, .normal, .normal], at: 1, in: last), last[0])
        XCTAssertNil(SetSlots.previous(for: [.warmup, .normal, .normal], at: 2, in: last))
    }

    func testDescribeAndSummary() {
        XCTAssertEqual(SetSlots.describe(S(reps: 8, weight: 135)), "135 × 8")
        XCTAssertEqual(SetSlots.describe(S(reps: 12, weight: nil)), "BW × 12")
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3))!
        let session = Progression.Session(date: date, sets: [S(reps: 10, weight: 95, type: .warmup),
                                                             S(reps: 8, weight: 135),
                                                             S(reps: 7, weight: 135, type: .failure)])
        XCTAssertTrue(SetSlots.summary(session).hasSuffix(" · W 95×10, 135×8, F 135×7"))
    }

    // MARK: Progression and targets

    func testProgressionIgnoresWarmupsAndDrops() {
        let last = Progression.Session(date: Date(), sets: [
            S(reps: 10, weight: 45, type: .warmup), S(reps: 5, weight: 95, type: .warmup),
            S(reps: 8, weight: 135), S(reps: 8, weight: 135), S(reps: 8, weight: 135, type: .failure),
            S(reps: 6, weight: 95, type: .drop)])
        let s = Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5, last: last)
        XCTAssertEqual(s.verdict, .ready)
        XCTAssertEqual(s.weight, 140)
    }

    func testOnlyWarmupsLastTimeIsNoHistory() {
        let last = Progression.Session(date: Date(), sets: [S(reps: 10, weight: 45, type: .warmup)])
        XCTAssertEqual(Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5, last: last).verdict,
                       .noHistory)
    }

    func testSavedTargetsCountOnlyWorkingSets() {
        typealias E = WorkoutFormView.SetEntry
        let sets = [E(reps: 10, weight: 45, type: .warmup), E(reps: 5, weight: 225, type: .warmup),
                    E(reps: 8, weight: 135), E(reps: 8, weight: 135), E(reps: 6, weight: 135, type: .failure),
                    E(reps: 12, weight: 95, type: .drop)]
        XCTAssertEqual(WorkoutFormView.performedTarget(sets),
                       WorkoutFormView.PresetTarget(sets: 3, reps: 8, weight: 135))
    }

    // MARK: Carrying sets over

    func testWarmupsCarryOver() {
        let last = Progression.Session(date: Date(), sets: [
            S(reps: 10, weight: 45, type: .warmup), S(reps: 8, weight: 135), S(reps: 5, weight: 95, type: .warmup)])
        let carried = WorkoutFormView.carriedWarmups(from: last)
        XCTAssertEqual(carried.map(\.type), [.warmup, .warmup])
        XCTAssertEqual(carried.map(\.reps), [10, 5])
        XCTAssertEqual(carried.map(\.weight), [45, 95])
        XCTAssertTrue(WorkoutFormView.carriedWarmups(from: nil).isEmpty)
    }

    func testFreshSetsFollowLastSessionsShapeEmpty() {
        let last = Progression.Session(date: Date(), sets: [S(reps: 10, weight: 45, type: .warmup), S(reps: 8, weight: 135)])
        let fresh = WorkoutFormView.freshSets(after: last)
        XCTAssertEqual(fresh.map(\.type), [.warmup, .normal])
        XCTAssertEqual(fresh.map(\.reps), [0, 0], "empty so last time shows as a hint")
        XCTAssertEqual(WorkoutFormView.freshSets(after: nil).count, 3)
    }

    // MARK: lastSession(before:)

    func testLastSessionSkipsTheDayBeingEdited() throws {
        let schema = Schema([
            UserProfile.self, Plan.self, DayLog.self, WorkoutLog.self, FoodLog.self, PhotoEntry.self,
            WorkoutPreset.self, PresetExercise.self, SetLog.self, WorkoutScheduleEntry.self, Supplement.self,
            MeasurementLog.self, LabResult.self, SavedMeal.self, SavedMealItem.self, PlannedWorkout.self,
            SweatTest.self, CycleEntry.self, MealSlot.self, CustomExercise.self,
            MealAssignment.self, PrepSession.self, PreparedBatch.self, GroceryPurchase.self,
            GroceryExtra.self, MealPlanWindow.self
        ])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let context = ModelContext(container)
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        context.insert(plan)

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func log(_ offset: Int, _ reps: Int, _ type: SetType = .normal) {
            let day = ensureDay(plan: plan, date: cal.date(byAdding: .day, value: offset, to: today)!)
            let w = WorkoutLog(name: "Push", minutes: 45)
            w.sets.append(SetLog(exerciseName: "Bench Press", setIndex: 0, reps: reps, weightLbs: 135, type: type))
            day.workouts.append(w)
        }
        log(-3, 6)
        log(0, 9, .failure)
        try context.save()

        XCTAssertEqual(Progression.lastSession(of: "bench press", in: plan)?.sets.first?.reps, 9)
        let before = Progression.lastSession(of: "Bench Press", in: plan, before: Date())
        XCTAssertEqual(before?.sets.first?.reps, 6)
        XCTAssertEqual(Progression.lastSession(of: "Bench Press", in: plan)?.sets.first?.type, .failure,
                       "set types survive the round trip")
    }
}
