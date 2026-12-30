import XCTest
@testable import _5

/// One person, one day, three modes, and every way between them.
final class ModeSwitchTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

    private func setup(_ mode: AppMode = .weightLoss, pace: Double = 1.5) -> (Plan, UserProfile) {
        let plan = Plan(startDate: day(-20), startingWeight: 216, goalWeight: 190, paceLbsPerWeek: pace, proteinTargetGrams: 150)
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -28, to: Date())!, heightInches: 70, sex: .male,
                                  activityLevel: .moderate, mode: mode)
        return (plan, profile)
    }
    private func run(_ plan: Plan, on date: Date, minutes: Int = 60) {
        plan.plannedWorkouts.append(PlannedWorkout(date: date, name: "Run", minutes: minutes, category: .cardio, intensity: .hard))
    }
    private func calories(_ plan: Plan, _ profile: UserProfile, _ date: Date) -> Int {
        CalorieEngine.targets(profile: profile, plan: plan, on: date).calories
    }

    func testExerciseIsCountedOnce() {
        let (plan, profile) = setup(.generalHealth, pace: 0)
        let rest = calories(plan, profile, day(1))
        run(plan, on: day(1))
        let trained = calories(plan, profile, day(1))
        XCTAssertEqual(rest, 2543, accuracy: 25, "exercise isn't in the base")
        XCTAssertEqual(trained - rest, CalorieEngine.trainingBurn(plan: plan, on: day(1)))
        XCTAssertLessThan(trained, 3600, "it used to pass 4,000")
    }

    func testEveryModeAgreesOnMaintenance() {
        let (plan, profile) = setup(.generalHealth, pace: 0)
        run(plan, on: day(1))
        let health = calories(plan, profile, day(1))
        plan.switchMode(of: profile, to: .athlete)
        XCTAssertEqual(Double(calories(plan, profile, day(1))), Double(health), accuracy: Double(health) * 0.03)
        plan.switchMode(of: profile, to: .weightLoss)
        XCTAssertEqual(health - calories(plan, profile, day(1)), 500, accuracy: 1, "a pound a week, and nothing else")
    }

    /// With workouts not added, the usual amount has to be in the base.
    func testWithoutTrainingFuelTheBaseHasExerciseInIt() {
        let (plan, profile) = setup(.generalHealth, pace: 0)
        plan.fuelTrainingDays = false
        let rest = calories(plan, profile, day(1))
        XCTAssertEqual(rest, 3032, accuracy: 30)
        run(plan, on: day(1))
        XCTAssertEqual(calories(plan, profile, day(1)), rest)
    }

    func testAnUnplannedWorkoutCounts() {
        let (plan, profile) = setup()
        let before = calories(plan, profile, today)
        let log = DayLog(date: today)
        plan.days.append(log)
        log.workouts.append(WorkoutLog(name: "Ride", minutes: 45, category: .cardio))
        XCTAssertGreaterThan(calories(plan, profile, today), before + 250)
    }

    func testThereAndBackIsWhereYouStarted() {
        for start in AppMode.allCases {
            for via in AppMode.allCases where via != start {
                let (plan, profile) = setup(start)
                plan.eatAtMaintenance = false
                plan.calorieBudgetOverride = 2222
                let before = calories(plan, profile, day(2))
                plan.switchMode(of: profile, to: via)
                XCTAssertNil(plan.calorieBudgetOverride, "a budget typed for \(start) isn't one for \(via)")
                plan.paceLbsPerWeek = 0.5
                plan.switchMode(of: profile, to: start)
                XCTAssertEqual(plan.paceLbsPerWeek, 1.5, "\(start) via \(via)")
                XCTAssertEqual(plan.calorieBudgetOverride, 2222)
                XCTAssertFalse(plan.eatAtMaintenance)
                XCTAssertEqual(calories(plan, profile, day(2)), before)
            }
        }
    }

    func testAnAthleteNeverInheritsADeficit() {
        let (plan, profile) = setup()
        plan.switchMode(of: profile, to: .athlete)
        XCTAssertTrue(plan.eatAtMaintenance); XCTAssertEqual(plan.paceLbsPerWeek, 0)
        let (other, health) = setup(.generalHealth, pace: 0)
        other.switchMode(of: health, to: .weightLoss)
        XCTAssertEqual(other.paceLbsPerWeek, 1, "losing weight needs a pace")
    }

    // MARK: Finished days

    func testASwitchLeavesFinishedDaysAlone() {
        let (plan, profile) = setup()
        for n in -10...0 {
            let log = DayLog(date: day(n))
            log.foods.append(FoodLog(name: "Food", calories: 1700, proteinGrams: 150, source: "custom", meal: .lunch))
            log.waterOunces = 96
            plan.days.append(log)
        }
        let before = TargetBook(profile: profile, plan: plan).targets(on: day(-3))
        let streak = CalorieEngine.streakStats(plan: plan, targets: TargetBook(profile: profile, plan: plan))
        for mode in [AppMode.athlete, .generalHealth, .athlete] {
            plan.switchMode(of: profile, to: mode)
            plan.proteinTargetGrams = 300
            let after = TargetBook(profile: profile, plan: plan).targets(on: day(-3))
            XCTAssertEqual(after.calories, before.calories); XCTAssertEqual(after.proteinGrams, before.proteinGrams)
        }
        XCTAssertEqual(CalorieEngine.streakStats(plan: plan, targets: TargetBook(profile: profile, plan: plan)).current, streak.current)
        XCTAssertNil(plan.dayLog(on: today)?.targetsData, "today isn't finished")
    }

    func testAWorkoutLoggedLateStillMovesItsDay() {
        let (plan, profile) = setup()
        let log = DayLog(date: day(-1))
        log.waterOunces = 20
        plan.days.append(log)
        XCTAssertEqual(plan.keepPastTargets(profile: profile), 1)
        XCTAssertEqual(plan.keepPastTargets(profile: profile), 0, "once")
        let kept = calories(plan, profile, day(-1))
        log.workouts.append(WorkoutLog(name: "Run", minutes: 30, category: .cardio))
        XCTAssertGreaterThan(calories(plan, profile, day(-1)), kept + 150)
        // A lighter body later doesn't rewrite it.
        let now = calories(plan, profile, day(-1))
        let recent = DayLog(date: today)
        recent.weight = 180
        plan.days.append(recent)
        XCTAssertEqual(calories(plan, profile, day(-1)), now)
    }

    /// The days before this version were scored on the old budget.
    func testTheFirstLaunchKeepsTheOldBudgetForOldDays() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ModeSwitchTests"))
        defaults.removePersistentDomain(forName: "ModeSwitchTests")
        let (plan, profile) = setup(.generalHealth, pace: 0)
        let log = DayLog(date: day(-1))
        log.waterOunces = 20
        plan.days.append(log)
        run(plan, on: day(-1))
        TargetHistory.update(plan: plan, profile: profile, defaults: defaults)
        XCTAssertGreaterThan(calories(plan, profile, day(-1)), 3950)
        XCTAssertTrue(defaults.bool(forKey: TargetHistory.noteKey))
        let next = DayLog(date: day(-2))
        next.waterOunces = 20
        plan.days.append(next)
        TargetHistory.update(plan: plan, profile: profile, defaults: defaults)
        XCTAssertLessThan(calories(plan, profile, day(-2)), 2600)
    }
}
