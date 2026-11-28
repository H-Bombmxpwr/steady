import XCTest
@testable import _5

/// Goals can be switched off one at a time; scoring only counts the ones on.
final class DailyGoalTests: XCTestCase {
    private let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)

    /// Protein and water hit, nothing else.
    private func day() -> DayLog {
        let day = DayLog(date: Date())
        day.proteinGrams = 160
        day.waterOunces = 120
        return day
    }

    func testEveryGoalCountsByDefault() {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        XCTAssertEqual(plan.enabledGoals, DailyGoal.allCases)
        // Calories (none logged) and photo missed; no workout scheduled.
        XCTAssertEqual(CalorieEngine.completionFraction(day: day(), plan: plan, targets: targets), 0.5)
    }

    func testOnlyTrackedGoalsAreScored() {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        plan.setTracking(.calories, false)
        plan.setTracking(.photo, false)
        XCTAssertEqual(plan.enabledGoals, [.protein, .water, .workout])
        XCTAssertEqual(CalorieEngine.completionFraction(day: day(), plan: plan, targets: targets), 1)
        XCTAssertTrue(CalorieEngine.dayMet(day: day(), plan: plan, targets: targets))
    }

    func testTheLastGoalCannotBeSwitchedOff() {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        for goal in DailyGoal.allCases { plan.setTracking(goal, false) }
        XCTAssertEqual(plan.enabledGoals, [.workout])
        plan.setTracking(.water, true)
        XCTAssertEqual(plan.enabledGoals, [.water, .workout])
    }

    func testAWorkoutOnlyRestDayAsksNothing() {
        let progress = CalorieEngine.goalProgress(day: day(), targets: targets,
                                                  workoutScheduled: false, goals: [.workout])
        XCTAssertTrue(progress.isEmpty)
        XCTAssertEqual(CalorieEngine.completionFraction(day: day(), targets: targets,
                                                        workoutScheduled: false, goals: [.workout]), 1)
    }
}

final class PlaceholderWorkoutTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let suite = "test.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

    private func plan() -> Plan {
        Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
             paceLbsPerWeek: 1, proteinTargetGrams: 150)
    }

    func testSetupPlaceholdersAreRemovedOnce() {
        let plan = plan()
        let defaults = freshDefaults()
        for day in [1, 2, 4, 6] { plan.schedule.append(WorkoutScheduleEntry(weekday: day, name: "Workout")) }
        plan.schedule.append(WorkoutScheduleEntry(weekday: 3, name: "Chest Day", hour: 18))

        XCTAssertEqual(plan.removeSetupPlaceholderWorkouts(defaults: defaults), 4)
        XCTAssertEqual(plan.schedule.map(\.name), ["Chest Day"])
        XCTAssertFalse(plan.isWorkoutScheduled(on: nextDate(weekday: 1)))

        // Added later by hand: left alone.
        plan.schedule.append(WorkoutScheduleEntry(weekday: 1, name: "Workout"))
        XCTAssertEqual(plan.removeSetupPlaceholderWorkouts(defaults: defaults), 0)
        XCTAssertEqual(plan.schedule.count, 2)
    }

    func testABuiltWorkoutNamedWorkoutIsKept() {
        let plan = plan()
        plan.presets.append(WorkoutPreset(name: "Workout", defaultMinutes: 45))
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: "Workout"))
        XCTAssertEqual(plan.removeSetupPlaceholderWorkouts(defaults: freshDefaults()), 0)
    }

    private func nextDate(weekday: Int) -> Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(weekday: weekday),
                                  matchingPolicy: .nextTime)!
    }
}
