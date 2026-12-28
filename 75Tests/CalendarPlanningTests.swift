import SwiftData
import XCTest
@testable import _5

final class CalendarPlanningTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
    private func weekday(_ n: Int) -> Int { cal.component(.weekday, from: day(n)) }

    private var container: ModelContainer!
    private var plan: Plan!

    @MainActor override func setUp() {
        super.setUp()
        container = try! ModelContainer(for: PersistenceController.shared.container.schema,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        plan = Plan(startDate: day(-40), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
    }

    private func names(_ n: Int) -> [String] { plan.sessions(on: day(n)).map(\.name).sorted() }

    @MainActor func testMovingAWeeklySessionChangesOnlyThatWeek() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(2), name: "Swim", minutes: 30))
        try! container.mainContext.save()

        XCTAssertTrue(plan.move(plan.sessions(on: day(1))[0], from: day(1), to: day(2)))
        XCTAssertEqual(names(1), [], "it left its day")
        XCTAssertEqual(names(2), ["Gym", "Swim"], "and joined what was already there")
        XCTAssertEqual(names(8), ["Gym"], "next week is untouched")
        XCTAssertEqual(names(9), ["Swim"])
    }

    @MainActor func testAnImportedSessionIsCopiedSoASyncCantUndoTheMove() {
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Tempo Run", minutes: 50, source: "trainingpeaks", externalID: "tp1", tss: 60))
        try! container.mainContext.save()
        XCTAssertTrue(plan.move(plan.sessions(on: day(1))[0], from: day(1), to: day(3)))
        XCTAssertEqual(names(1), [])
        XCTAssertEqual(names(3), ["Tempo Run"])
        XCTAssertEqual(plan.plannedWorkouts(on: day(1)).first?.externalID, "tp1", "the original stays, called off")
        XCTAssertFalse(plan.plannedWorkouts(on: day(3))[0].isImported)
        XCTAssertEqual(plan.plannedWorkouts(on: day(3))[0].tss, 60)
    }

    @MainActor func testWhatCantMove() {
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Ride", source: PlannedWorkout.friendsSource, externalID: "o"))
        plan.plannedWorkouts.append(PlannedWorkout(date: day(2), name: "Run"))
        try! container.mainContext.save()
        XCTAssertFalse(plan.move(plan.sessions(on: day(1))[0], from: day(1), to: day(2)), "agreed with a friend")
        XCTAssertFalse(plan.move(plan.sessions(on: day(2))[0], from: day(2), to: day(-1)), "the past")
        XCTAssertFalse(plan.move(plan.sessions(on: day(2))[0], from: day(2), to: day(2)))
        let done = plan.sessions(on: day(2))[0].asCompleted
        XCTAssertFalse(plan.move(done, from: day(2), to: day(3)), "already done")
    }

    @MainActor func testAddingBesideTheWeeklySchedule() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        plan.addSession(name: "Run", minutes: 30, hour: 18, minute: 0, category: .cardio, intensity: .easy, on: day(1), weekly: false)
        XCTAssertEqual(names(1), ["Gym", "Run"], "adding one doesn't replace the other")
        XCTAssertEqual(names(8), ["Gym"])
        plan.addSession(name: "Yoga", minutes: 20, hour: 6, minute: 0, category: .mobility, intensity: .easy, on: day(1), weekly: true)
        XCTAssertEqual(names(1), ["Gym", "Run", "Yoga"])
        XCTAssertEqual(names(8), ["Gym", "Yoga"])
    }

    @MainActor func testRestDayAndBack() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        try! container.mainContext.save()
        plan.makeRestDay(day(1))
        XCTAssertEqual(names(1), [])
        XCTAssertTrue(plan.isRestDay(on: day(1)))
        XCTAssertEqual(names(8), ["Gym"])
        XCTAssertEqual(plan.allSessions(on: day(1)).map(\.name), ["Gym"], "still there to put back")
        plan.clearRestDay(day(1))
        XCTAssertEqual(names(1), ["Gym"])
        XCTAssertFalse(plan.isRestDay(on: day(1)))
    }

    @MainActor func testUndoPutsBothDaysBack() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        plan.plannedWorkouts.append(PlannedWorkout(date: day(2), name: "Long Ride", minutes: 120, source: "calendar:Club", externalID: "c1"))
        try! container.mainContext.save()
        var undo = plan.trainingRestore(for: [day(1), day(2)])
        plan.move(plan.sessions(on: day(1))[0], from: day(1), to: day(2))
        undo()
        XCTAssertEqual(names(1), ["Gym"])
        XCTAssertEqual(names(2), ["Long Ride"])
        XCTAssertEqual(plan.plannedWorkouts(on: day(2)).first?.externalID, "c1")
        XCTAssertTrue(plan.plannedWorkouts(on: day(1)).isEmpty)

        undo = plan.trainingRestore(for: [day(1)])
        plan.addSession(name: "Yoga", minutes: 20, hour: 6, minute: 0, category: .mobility, intensity: .easy, on: day(1), weekly: true)
        undo()
        XCTAssertEqual(names(1), ["Gym"])
        XCTAssertEqual(plan.schedule.count, 1)
    }

    @MainActor func testCoachSessionsJoinTheDayAndKeepTheirIdentityWhenMoved() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Intervals", source: "coach:Riley", externalID: "coach-1"))
        try! container.mainContext.save()
        XCTAssertEqual(names(1), ["Gym", "Intervals"])
        let s = plan.sessions(on: day(1)).first { $0.fromCoach }!
        XCTAssertEqual(s.sourceName, "Riley")
        XCTAssertFalse(plan.plannedWorkouts[0].isImported)
        XCTAssertTrue(plan.move(s, from: day(1), to: day(3)))
        XCTAssertEqual(plan.plannedWorkouts(on: day(3)).first?.externalID, "coach-1")
        XCTAssertEqual(names(1), ["Gym"])

        plan.pushBack(from: day(3), scope: .day)
        XCTAssertEqual(plan.plannedWorkouts(on: day(4)).filter(\.isFromCoach).map(\.externalID), ["coach-1"])
        XCTAssertEqual(plan.plannedWorkouts.filter { $0.name == "Intervals" }.count, 1)
    }

    @MainActor func testWeekTotalsAndHowLongAMonthTakes() {
        let profile = UserProfile(birthDate: day(-11000), heightInches: 70, sex: .male, activityLevel: .moderate)
        container.mainContext.insert(profile)
        for i in 0..<400 {
            let d = DayLog(date: day(-i))
            d.weight = 180
            d.foods.append(FoodLog(name: "Food", calories: 1800, proteinGrams: 150))
            if i % 2 == 0 { d.workouts.append(WorkoutLog(name: "Lift", minutes: 40, category: .strength)) }
            plan.days.append(d)
        }
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Run", minutes: 30))
        try! container.mainContext.save()

        let totals = TrainingTotals(CalendarDay.build([day(-2), day(-1), day(0), day(1)], plan: plan, profile: profile))
        XCTAssertEqual(totals.workouts, 3)
        XCTAssertEqual(totals.minutesDone, 80)
        XCTAssertEqual(totals.minutesAhead, 30)
        XCTAssertEqual(TrainingTotals.text(200), "3 h 20 min")

        let start = Date()
        _ = CalendarDay.build((0..<31).map { day(-$0) }, plan: plan, profile: profile)
        let took = Date().timeIntervalSince(start)
        print("MONTHBUILD \(Int(took * 1000)) ms")
        XCTAssertLessThan(took, 0.5, "a month is drawn on every tap")
    }
}
