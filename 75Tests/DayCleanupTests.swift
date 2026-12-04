import XCTest
import SwiftData
@testable import _5

/// The one-time cleanup of blank days left behind by the first day pager:
/// blank days go, anything with data stays, and the days a screen might be
/// holding are never touched.
@MainActor
final class DayCleanupTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var plan: Plan!
    private var defaults: UserDefaults!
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
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        context = ModelContext(container)
        plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        context.insert(plan)
        try context.save()
        defaults = UserDefaults(suiteName: "DayCleanupTests")!
        defaults.removePersistentDomain(forName: "DayCleanupTests")
    }

    private func day(_ offset: Int) -> DayLog {
        ensureDay(plan: plan, date: cal.date(byAdding: .day, value: offset, to: today)!)
    }

    func testRemovesOnlyBlankDays() {
        for offset in [-400, -30, -5, 5, 30, 3000] { _ = day(offset) }
        day(-10).waterOunces = 16
        day(-11).addFood(FoodLog(name: "Eggs", calories: 140, proteinGrams: 12), meal: .breakfast)
        day(-12).weight = 181
        day(-13).skippedMealsRaw = [Meal.lunch.rawValue]
        day(20).notes = "Race day"

        let removed = plan.removeBlankDays(defaults: defaults)

        XCTAssertEqual(removed, 6)
        let left = Set(plan.days.map { cal.dateComponents([.day], from: today, to: $0.date).day! })
        XCTAssertEqual(left, [-10, -11, -12, -13, 20])
    }

    func testKeepsYesterdayTodayAndTomorrow() {
        _ = day(-1); _ = day(0); _ = day(1); _ = day(2)

        plan.removeBlankDays(defaults: defaults)

        let left = Set(plan.days.map { cal.dateComponents([.day], from: today, to: $0.date).day! })
        XCTAssertEqual(left, [-1, 0, 1])
    }

    func testRunsOnce() {
        _ = day(-50)
        XCTAssertEqual(plan.removeBlankDays(defaults: defaults), 1)
        _ = day(-60)
        XCTAssertEqual(plan.removeBlankDays(defaults: defaults), 0)
        XCTAssertEqual(plan.days.count, 1)
    }
}
