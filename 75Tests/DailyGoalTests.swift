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

final class BackfillTests: XCTestCase {
    func testBackfilledDaysBeforeTheStartCountTowardTheStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let plan = Plan(startDate: today, startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)
        XCTAssertEqual(plan.historyStart, today)

        // Installed today, then went back and logged the three days before.
        for offset in 0...3 {
            let day = DayLog(date: cal.date(byAdding: .day, value: -offset, to: today)!)
            day.waterOunces = 32
            plan.days.append(day)
        }
        XCTAssertEqual(plan.historyStart, cal.date(byAdding: .day, value: -3, to: today))
        XCTAssertEqual(CalorieEngine.streakStats(plan: plan, targets: targets).current, 4)
    }
}

final class CheckOffTests: XCTestCase {
    func testCheckingOffAScheduledWorkoutMeetsTheGoalAndUnchecks() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let plan = Plan(startDate: today, startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        plan.schedule.append(WorkoutScheduleEntry(weekday: cal.component(.weekday, from: today),
                                                  name: "Leg Day", minutes: 50, hour: 18))
        let day = DayLog(date: today)
        plan.days.append(day)
        let session = plan.sessions(on: today)[0]

        XCTAssertFalse(day.isCheckedOff(session))
        day.setCheckedOff(session, true)
        XCTAssertTrue(day.isCheckedOff(session))
        XCTAssertEqual(day.workouts.first?.name, "Leg Day")
        XCTAssertEqual(day.workoutMinutes, 50)
        XCTAssertTrue(plan.sessions(on: today)[0].completed)
        let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)
        XCTAssertTrue(CalorieEngine.goalProgress(day: day, plan: plan, targets: targets)
                        .first { $0.goal == .workout }?.met ?? false)

        day.setCheckedOff(session, true)
        XCTAssertEqual(day.workouts.count, 1, "checking twice doesn't double-log")
        day.setCheckedOff(session, false)
        XCTAssertTrue(day.workouts.isEmpty)
    }
}

final class WidgetLayoutTests: XCTestCase {
    func testDefaultsFollowTrackedGoals() {
        XCTAssertEqual(WidgetLayout.defaults(for: .small, trackedGoals: nil), [.calories])
        XCTAssertEqual(WidgetLayout.defaults(for: .medium, trackedGoals: nil), [.calories, .protein, .water])
        // Only protein and photo tracked: protein leads, the rest fill in.
        XCTAssertEqual(WidgetLayout.defaults(for: .medium, trackedGoals: ["protein", "photo"]),
                       [.protein, .weight, .carbs])
        XCTAssertEqual(WidgetLayout.defaults(for: .large, trackedGoals: nil).count, 6)
    }
}
