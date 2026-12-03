import XCTest
import SwiftData
@testable import _5

/// Moving and copying logged food between meals and days: ordering,
/// re-timing, copies leaving the original alone, and cross-day moves.
@MainActor
final class FoodTransferTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var plan: Plan!
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private var tomorrow: Date { cal.date(byAdding: .day, value: 1, to: today)! }

    override func setUp() async throws {
        let schema = Schema([
            UserProfile.self, Plan.self, DayLog.self, WorkoutLog.self, FoodLog.self, PhotoEntry.self,
            WorkoutPreset.self, PresetExercise.self, SetLog.self, WorkoutScheduleEntry.self, Supplement.self,
            MeasurementLog.self, LabResult.self, SavedMeal.self, SavedMealItem.self, PlannedWorkout.self,
            SweatTest.self, CycleEntry.self, MealSlot.self, CustomExercise.self,
            MealAssignment.self, PrepSession.self, PreparedBatch.self, GroceryPurchase.self,
            GroceryExtra.self, MealPlanWindow.self
        ])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        context = ModelContext(container)
        plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        context.insert(plan)
        try context.save()
    }

    // MARK: Helpers

    private func at(_ hour: Int, _ minute: Int = 0, on day: Date? = nil) -> Date {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: day ?? today)!
    }

    @discardableResult
    private func log(_ name: String, _ meal: Meal, _ hour: Int, _ minute: Int = 0,
                     on day: DayLog) -> FoodLog {
        let f = FoodLog(name: name, calories: 100, proteinGrams: 10, grams: 50, source: "custom")
        day.addFood(f, meal: meal, at: at(hour, minute, on: day.date))
        return f
    }

    private func clock(_ f: FoodLog) -> (Int, Int) {
        let c = cal.dateComponents([.hour, .minute], from: f.occurredAt)
        return (c.hour!, c.minute!)
    }

    // MARK: mealMinutes

    func testMealMinutesUsesTheSchedule() {
        plan.mealSlots = [MealSlot(meal: .breakfast, hour: 6, minute: 30)]
        XCTAssertEqual(plan.mealMinutes(.breakfast), 6 * 60 + 30)
    }

    func testMealMinutesFallsBackToTypical() {
        plan.mealSlots = [MealSlot(meal: .breakfast, hour: 6, minute: 30)]
        XCTAssertEqual(plan.mealMinutes(.dinner), Meal.dinner.typicalMinutesOfDay)
    }

    // MARK: DayLog.moveFoods

    func testMoveRetimesAfterTheTargetMealsItems() {
        let day = ensureDay(plan: plan, date: today)
        log("Eggs", .breakfast, 7, on: day)
        let toast = log("Toast", .breakfast, 7, 5, on: day)
        log("Salad", .lunch, 12, 30, on: day)

        day.moveFoods([toast], to: .lunch, emptyMealMinutes: 0)

        XCTAssertEqual(toast.meal, .lunch)
        XCTAssertEqual(clock(toast).0, 12)
        XCTAssertEqual(clock(toast).1, 31)
        XCTAssertEqual(day.foods(for: .lunch).map(\.name), ["Salad", "Toast"])
        XCTAssertEqual(day.foods(for: .breakfast).map(\.name), ["Eggs"])
    }

    func testMoveKeepsOrderAMinuteApart() {
        let day = ensureDay(plan: plan, date: today)
        let a = log("A", .breakfast, 7, on: day)
        let b = log("B", .breakfast, 7, 20, on: day)
        log("Soup", .dinner, 18, on: day)

        day.moveFoods([b, a], to: .dinner, emptyMealMinutes: 0)

        XCTAssertEqual(day.foods(for: .dinner).map(\.name), ["Soup", "A", "B"])
        XCTAssertEqual(clock(a).1, 1)
        XCTAssertEqual(clock(b).1, 2)
    }

    func testMoveIntoEmptyMealUsesTheGivenTime() {
        let day = ensureDay(plan: plan, date: today)
        let f = log("Bar", .breakfast, 7, on: day)

        day.moveFoods([f], to: .afternoonSnack, emptyMealMinutes: 15 * 60 + 45)

        XCTAssertEqual(f.meal, .afternoonSnack)
        XCTAssertEqual(clock(f).0, 15)
        XCTAssertEqual(clock(f).1, 45)
    }

    // MARK: Plan.transferFoods

    func testCopyKeepsTheOriginal() throws {
        plan.mealSlots = [MealSlot(meal: .dinner, hour: 19)]
        let day = ensureDay(plan: plan, date: today)
        let original = log("Rice", .lunch, 12, on: day)
        original.favorite = true

        let copies = plan.transferFoods([original], from: day, to: .dinner, on: today, copy: true)

        XCTAssertEqual(day.foods.count, 2)
        XCTAssertEqual(original.meal, .lunch)
        XCTAssertEqual(clock(original).0, 12)
        let copy = try XCTUnwrap(copies.first)
        XCTAssertNotEqual(copy.persistentModelID, original.persistentModelID)
        XCTAssertEqual(copy.meal, .dinner)
        XCTAssertEqual(copy.name, "Rice")
        XCTAssertEqual(copy.calories, original.calories)
        XCTAssertFalse(copy.favorite)
        XCTAssertNil(copy.planningOpID)
        XCTAssertEqual(clock(copy).0, 19)
    }

    func testMoveToAnotherDay() throws {
        plan.mealSlots = [MealSlot(meal: .lunch, hour: 11, minute: 45)]
        let source = ensureDay(plan: plan, date: today)
        let keep = log("Apple", .breakfast, 7, on: source)
        let go = log("Wrap", .lunch, 12, on: source)
        go.favorite = true
        go.planningOpID = "op-1"
        let loggedAt = go.createdAt

        let moved = try XCTUnwrap(plan.transferFoods([go], from: source, to: .lunch,
                                                     on: tomorrow, copy: false).first)

        let target = ensureDay(plan: plan, date: tomorrow)
        XCTAssertEqual(source.foods.map(\.name), ["Apple"])
        XCTAssertEqual(target.foods.map(\.name), ["Wrap"])
        XCTAssertTrue(cal.isDate(moved.occurredAt, inSameDayAs: tomorrow))
        XCTAssertEqual(clock(moved).0, 11)
        XCTAssertEqual(clock(moved).1, 45)
        // A move keeps the food's identity, unlike a copy.
        XCTAssertTrue(moved.favorite)
        XCTAssertEqual(moved.planningOpID, "op-1")
        XCTAssertEqual(moved.createdAt, loggedAt)
        XCTAssertEqual(keep.meal, .breakfast)

        // And it sticks once saved: a fresh context sees it on the new day only.
        let fresh = ModelContext(container)
        let days = try fresh.fetch(FetchDescriptor<DayLog>())
        let reTarget = try XCTUnwrap(days.first { cal.isDate($0.date, inSameDayAs: tomorrow) })
        let reSource = try XCTUnwrap(days.first { cal.isDate($0.date, inSameDayAs: today) })
        XCTAssertEqual(reTarget.foods.map(\.name), ["Wrap"])
        XCTAssertEqual(reSource.foods.map(\.name), ["Apple"])
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<FoodLog>()), 2)
    }

    func testCopyToAnotherDayLandsAfterThatDaysItems() {
        let source = ensureDay(plan: plan, date: today)
        let target = ensureDay(plan: plan, date: tomorrow)
        let a = log("Oats", .breakfast, 7, on: source)
        let b = log("Berries", .breakfast, 7, 2, on: source)
        log("Coffee", .breakfast, 8, on: target)

        plan.transferFoods([a, b], from: source, to: .breakfast, on: tomorrow, copy: true)

        XCTAssertEqual(source.foods.count, 2)
        XCTAssertEqual(target.foods(for: .breakfast).map(\.name), ["Coffee", "Oats", "Berries"])
        XCTAssertEqual(target.foods(for: .breakfast).map { clock($0).1 }, [0, 1, 2])
    }
}
