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
        XCTAssertEqual(plan.enabledGoals, DailyGoal.allCases.filter { $0 != .sleep }, "sleep waits to be turned on")
        // Calories (none logged) and photo missed; no workout scheduled.
        XCTAssertEqual(CalorieEngine.completionFraction(day: day(), plan: plan, targets: targets), 0.5)
    }

    func testOnlyTrackedGoalsAreScored() {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        plan.setTracking(.calories, false)
        plan.setTracking(.photo, false)
        XCTAssertEqual(plan.enabledGoals, [.protein, .water, .workout, .supplements])
        XCTAssertEqual(CalorieEngine.completionFraction(day: day(), plan: plan, targets: targets), 1)
        XCTAssertTrue(CalorieEngine.dayMet(day: day(), plan: plan, targets: targets))
    }

    func testTheLastGoalCannotBeSwitchedOff() {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        for goal in DailyGoal.allCases { plan.setTracking(goal, false) }
        XCTAssertEqual(plan.enabledGoals, [.supplements])
        plan.setTracking(.water, true)
        XCTAssertEqual(plan.enabledGoals, [.water, .supplements])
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
        plan.streakMode = .anything   // this is about backfilling, not which days count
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

final class StreakModeTests: XCTestCase {
    private let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)

    private func plan() -> Plan {
        Plan(startDate: Date(), startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
    }

    func testDefaultIsOneGoal() {
        XCTAssertEqual(plan().streakMode, .oneGoal)
        let old = plan()
        old.strictStreak = true
        XCTAssertEqual(old.streakMode, .allGoals, "old strict plans keep a strict streak")
    }

    func testEachModeCountsTheRightDays() {
        let plan = plan()
        let waterOnly = DayLog(date: Date())
        waterOnly.waterOunces = 120          // water met, nothing else
        let notesOnly = DayLog(date: Date())
        notesOnly.notes = "rough day"        // logged, no goal met
        let all = DayLog(date: Date())
        all.caloriesEaten = 1800; all.proteinGrams = 160; all.waterOunces = 120
        plan.setTracking(.photo, false)      // so "all" is reachable without a photo

        plan.streakMode = .anything
        XCTAssertTrue(CalorieEngine.dayCounts(day: waterOnly, plan: plan, targets: targets))
        XCTAssertTrue(CalorieEngine.dayCounts(day: notesOnly, plan: plan, targets: targets))

        plan.streakMode = .oneGoal
        XCTAssertTrue(CalorieEngine.dayCounts(day: waterOnly, plan: plan, targets: targets))
        XCTAssertFalse(CalorieEngine.dayCounts(day: notesOnly, plan: plan, targets: targets))

        plan.streakMode = .allGoals
        XCTAssertFalse(CalorieEngine.dayCounts(day: waterOnly, plan: plan, targets: targets))
        XCTAssertTrue(CalorieEngine.dayCounts(day: all, plan: plan, targets: targets))
    }
}

final class SupplementGoalTests: XCTestCase {
    func testSupplementsGoalCountsOnlyWhatsDue() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let plan = Plan(startDate: today, startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)
        let day = DayLog(date: today)
        plan.days.append(day)

        // Nothing set up: the goal doesn't apply.
        XCTAssertNil(CalorieEngine.goalProgress(day: day, plan: plan, targets: targets)
                        .first { $0.goal == .supplements })

        plan.supplements.append(Supplement(name: "Creatine"))
        plan.supplements.append(Supplement(name: "Vitamin D"))
        let otherDay = (cal.component(.weekday, from: today) % 7) + 1
        plan.supplements.append(Supplement(name: "Fish oil", frequency: .weekly, weekday: otherDay))

        day.takenSupplements = ["Creatine"]
        var g = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets).first { $0.goal == .supplements }
        XCTAssertEqual(g?.progress, 0.5, "fish oil isn't due today")
        XCTAssertEqual(g?.met, false)

        day.takenSupplements = ["Creatine", "Vitamin D"]
        g = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets).first { $0.goal == .supplements }
        XCTAssertEqual(g?.met, true)

        plan.setTracking(.supplements, false)
        XCTAssertNil(CalorieEngine.goalProgress(day: day, plan: plan, targets: targets)
                        .first { $0.goal == .supplements })
    }
}

final class ScheduleShiftTests: XCTestCase {
    private let cal = Calendar.current

    private func plan() -> Plan {
        Plan(startDate: Date(), startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
    }

    private func date(_ offset: Int, from base: Date) -> Date {
        cal.date(byAdding: .day, value: offset, to: base)!
    }

    private func names(_ plan: Plan, _ day: Date) -> [String] { plan.sessions(on: day).map(\.name) }

    /// A Monday, so "the rest of this week" has a known length in a
    /// Sunday-first calendar and a Monday-first one alike.
    private var monday: Date {
        cal.nextDate(after: Date(), matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)!
    }

    func testRestDayIsNeverATrainingSession() {
        let plan = plan()
        plan.ensureRestDayPreset()
        plan.ensureRestDayPreset()
        XCTAssertEqual(plan.presets.filter(\.isRestDay).count, 1)
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: WorkoutPreset.restDayName, minutes: 0))
        XCTAssertTrue(names(plan, monday).isEmpty)
        XCTAssertFalse(plan.isWorkoutScheduled(on: monday))
        XCTAssertTrue(plan.isRestDay(on: monday))
    }

    func testPushJustTodayMovesItToTomorrowOnly() {
        let plan = plan()
        let mon = monday
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: "Legs"))
        plan.schedule.append(WorkoutScheduleEntry(weekday: 3, name: "Push"))
        plan.pushBack(from: mon, scope: .day)
        XCTAssertTrue(names(plan, mon).isEmpty)
        XCTAssertTrue(plan.isRestDay(on: mon))
        XCTAssertEqual(Set(names(plan, date(1, from: mon))), ["Legs", "Push"])
        XCTAssertEqual(names(plan, date(7, from: mon)), ["Legs"], "next week untouched")
    }

    func testPushRestOfWeekShiftsEachDay() {
        let plan = plan()
        let mon = monday
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: "Legs"))
        plan.schedule.append(WorkoutScheduleEntry(weekday: 4, name: "Pull"))
        plan.pushBack(from: mon, scope: .week)
        XCTAssertTrue(names(plan, mon).isEmpty)
        XCTAssertEqual(names(plan, date(1, from: mon)), ["Legs"])
        XCTAssertTrue(names(plan, date(2, from: mon)).isEmpty)
        XCTAssertEqual(names(plan, date(3, from: mon)), ["Pull"])
    }

    func testPushForeverRotatesTheWeek() {
        let plan = plan()
        let mon = monday
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: "Legs"))
        plan.schedule.append(WorkoutScheduleEntry(weekday: 7, name: "Long Run"))
        plan.pushBack(from: mon, scope: .forever)
        XCTAssertTrue(names(plan, mon).isEmpty)
        XCTAssertEqual(names(plan, date(1, from: mon)), ["Legs"])
        XCTAssertEqual(names(plan, date(8, from: mon)), ["Legs"], "every week from now on")
        XCTAssertEqual(plan.schedule.first { $0.name == "Long Run" }?.weekday, 1, "Saturday wraps to Sunday")
    }

    func testSkippingTheDay() {
        let plan = plan()
        let mon = monday
        plan.schedule.append(WorkoutScheduleEntry(weekday: 2, name: "Legs"))
        let day = DayLog(date: mon)
        plan.days.append(day)
        plan.setSkippingDay(mon, true, day: day)
        XCTAssertTrue(plan.isSkippingDay(mon))
        XCTAssertFalse(plan.isWorkoutScheduled(on: mon))
        plan.setSkippingDay(mon, false, day: day)
        XCTAssertTrue(plan.isWorkoutScheduled(on: mon))
    }
}
