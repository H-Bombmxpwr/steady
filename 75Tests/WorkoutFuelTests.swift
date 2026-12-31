import XCTest
import SwiftData
@testable import _5

/// Fuel belongs to a workout, never to a meal, and still counts in the day.
@MainActor
final class WorkoutFuelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var plan: Plan!
    private var day: DayLog!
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
        plan = Plan(startDate: Date(), startingWeight: 170, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 150)
        context.insert(plan)
        plan.ensureMealSchedule()
        day = ensureDay(plan: plan, date: today)
        try context.save()
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date { cal.date(bySettingHour: hour, minute: minute, second: 0, of: today)! }

    private func session(_ hour: Int, _ name: String = "Ride") -> TrainingSession {
        TrainingSession(id: "\(name)\(hour)", name: name, minutes: 120, hour: hour, minute: 0, category: .cardio, intensity: .moderate)
    }

    func testFuelCountsInTheDayButInNoMeal() {
        let ride = session(8)
        let gel = QuickFuel.gel.log(like: [])
        gel.meal = .lunch
        day.addFuel(gel, for: ride, now: at(8, 30))
        XCTAssertEqual(day.foodCalories, 100)
        XCTAssertEqual(day.totalFacts.carbsGrams, 25)
        XCTAssertEqual(day.totalFacts.sodiumMg, 60)
        XCTAssertTrue(Meal.allCases.allSatisfy { day.foods(for: $0).isEmpty })
        XCTAssertTrue(day.foods(for: nil).isEmpty, "it has its own group, not Other")
        XCTAssertEqual(FuelTaken(day.fuel(for: ride, among: [ride])).line(target: 90), "25 of 90 g carbs")

        gel.meal = .lunch
        XCTAssertTrue(day.workoutFuel.isEmpty, "moved to a meal, it stops being fuel")
        XCTAssertEqual(day.foods(for: .lunch).count, 1)
    }

    func testEachSessionKeepsItsOwnFuel() {
        let ride = session(8), run = session(17, "Run")
        day.addFuel(QuickFuel.gel.log(like: []), for: ride, now: at(8, 30))
        day.addFuel(QuickFuel.drink.log(like: []), for: run, now: at(17, 30))
        XCTAssertEqual(day.fuel(for: ride, among: [ride, run]).map(\.name), ["Gel"])
        XCTAssertEqual(day.fuel(for: run, among: [ride, run]).map(\.name), ["Drink mix"])
        // The ride was edited to 9:00, so its key changed.
        let moved = session(9)
        XCTAssertEqual(day.fuel(for: moved, among: [moved, run]).map(\.name), ["Gel"])
        XCTAssertEqual(day.fuel(for: run, among: [moved, run]).map(\.name), ["Drink mix"])
    }

    func testTimes() {
        let ride = session(8)
        XCTAssertEqual(day.fuelTime(for: ride, now: at(8, 40)), at(8, 40))
        XCTAssertEqual(day.fuelTime(for: ride, now: at(15)), at(9), "halfway through, once it's over")
        XCTAssertEqual(day.fuelTime(for: ride, now: at(15).addingTimeInterval(86_400 * 3)), at(9))
    }

    func testTheButtonRemembersTheLastNumbers() {
        let mine = QuickFuel.gel.log(like: [])
        mine.carbsGrams = 40
        mine.calories = 160
        mine.workoutKey = "old"
        let next = QuickFuel.gel.log(like: [mine])
        XCTAssertEqual(next.carbsGrams, 40)
        XCTAssertEqual(next.calories, 160)
        XCTAssertNil(next.workoutKey)
        XCTAssertFalse(next === mine)
    }

    /// The plan already takes the session's carbs out of the meals, so logging
    /// them can't take them out twice, or push the session later.
    func testFuelOffALabel() {
        let gel = FoodLog.fuel(name: " Big Gel ", carbs: 40, sodium: 230, calories: nil)
        XCTAssertEqual(gel.name, "Big Gel")
        XCTAssertEqual(gel.calories, 160)
        XCTAssertEqual(gel.carbsGrams, 40)
        XCTAssertEqual(gel.sodiumMg, 230)
        XCTAssertEqual(FoodLog.fuel(name: "x", carbs: 40, sodium: nil, calories: 170).calories, 170)
        // Salt tablets have no carbs, and typing mistakes don't crash.
        let salt = FoodLog.fuel(name: "", carbs: nil, sodium: 1e300, calories: -5)
        XCTAssertEqual(salt.name, "Workout fuel")
        XCTAssertEqual(salt.calories, 0)
        XCTAssertEqual(salt.sodiumMg, 20_000)
    }

    func testLoggingFuelDoesNotChangeTheMeals() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: cal.component(.weekday, from: today), name: "Ride", minutes: 120, hour: 8, minute: 0))
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -30, to: Date())!, heightInches: 70, sex: .male, activityLevel: .moderate, mode: .athlete)
        let targets = DailyTargets(calories: 2900, proteinGrams: 170, waterOunces: 96, carbGrams: 375, fatGrams: 80, trainingLoad: .moderate)
        func build() -> MealPlanEngine.DayPlan {
            MealPlanEngine.plan(for: today, day: day, plan: plan, profile: profile, targets: targets, now: at(8, 45))
        }
        let before = build()
        guard let ride = before.sessions.first?.session else { return XCTFail("no session") }
        day.addFuel(QuickFuel.gel.log(like: []), for: ride, now: at(8, 45))
        let after = build()
        XCTAssertEqual(after.meals.map(\.calories), before.meals.map(\.calories))
        XCTAssertEqual(after.sessions.first?.session.hour, 8)
    }
}
