import SwiftData
import XCTest
@testable import _5

/// What you change on a calendar's workout stays changed, and the rest keeps
/// following the calendar.
final class PlanEditsTests: XCTestCase {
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

    private func event(_ id: String, _ name: String, _ n: Int, hour: Int = 6, minutes: Int? = 60, notes: String? = nil) -> ICSEvent {
        let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day(n))!
        return ICSEvent(uid: id, summary: name, description: notes, start: start, end: minutes.map { start.addingTimeInterval(Double($0) * 60) }, isAllDay: false)
    }
    @MainActor @discardableResult private func sync(_ events: ICSEvent..., source: String = "trainingpeaks") -> TrainingPeaksSync.Result {
        let result = TrainingPeaksSync.apply(events, to: plan, source: source)
        try! container.mainContext.save()
        return result
    }
    private func names(_ n: Int) -> [String] { plan.sessions(on: day(n)).map(\.name).sorted() }
    private func session(_ n: Int, _ name: String? = nil) -> TrainingSession { plan.sessions(on: day(n)).first { name == nil || $0.name == name }! }
    @MainActor private func edit(_ n: Int, _ change: (inout WorkoutFacts) -> Void) {
        let s = session(n)
        var facts = plan.stored(s, on: day(n))!.facts
        facts.lengthUnknown = false
        change(&facts)
        XCTAssertTrue(plan.edit(session(n), on: day(n), to: facts))
        try! container.mainContext.save()
    }

    @MainActor func testAMoveSurvivesASync() {
        sync(event("a", "Tempo Run", 1), event("b", "Bike", 5))
        XCTAssertTrue(plan.move(session(1), from: day(1), to: day(3)))
        XCTAssertTrue(sync(event("a", "Tempo Run", 1), event("b", "Bike", 5)).isEmpty, "nothing new to say")
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Tempo Run"])
        XCTAssertNil(session(3).calendarHas)

        // Its new name and length still come in.
        sync(event("a", "Threshold Run", 1, minutes: 75), event("b", "Bike", 5))
        XCTAssertEqual(names(3), ["Threshold Run"]); XCTAssertEqual(session(3).minutes, 75); XCTAssertEqual(names(1), [])
    }

    @MainActor func testTheCalendarMovesItToo() {
        sync(event("a", "Tempo Run", 1))
        plan.move(session(1), from: day(1), to: day(3))
        sync(event("a", "Tempo Run", 4, hour: 9))
        XCTAssertEqual(names(4), [], "yours stays"); XCTAssertEqual(session(3).calendarHas, day(4))
        XCTAssertEqual(plan.useCalendarVersion(session(3), on: day(3)), day(4))
        XCTAssertEqual(names(3), []); XCTAssertEqual(names(4), ["Tempo Run"])
        XCTAssertFalse(session(4).isEdited); XCTAssertEqual(session(4).hour, 9)
        // And it follows the calendar again.
        sync(event("a", "Tempo Run", 5))
        XCTAssertEqual(names(5), ["Tempo Run"])
    }

    @MainActor func testTheCalendarCatchesUpWithYou() {
        sync(event("a", "Tempo Run", 1))
        plan.move(session(1), from: day(1), to: day(3))
        sync(event("a", "Tempo Run", 3))
        XCTAssertFalse(session(3).isEdited, "you agree")
        sync(event("a", "Tempo Run", 4))
        XCTAssertEqual(names(4), ["Tempo Run"])
    }

    @MainActor func testOnlyWhatYouChangedIsYours() {
        sync(event("a", "Run", 1, minutes: 60, notes: "TSS: 50"))
        XCTAssertEqual(session(1).tss, 50)
        edit(1) { $0.minutes = 30 }
        XCTAssertNil(session(1).tss, "the score was for the full hour")
        sync(event("a", "Hill Run", 1, hour: 8, minutes: 70, notes: "TSS: 60"))
        XCTAssertEqual(session(1).minutes, 30); XCTAssertEqual(session(1).name, "Hill Run"); XCTAssertEqual(session(1).hour, 8)
        XCTAssertNil(session(1).tss)
        edit(1) { $0.minutes = 70 }
        XCTAssertFalse(session(1).isEdited, "back to what the calendar says")
        XCTAssertEqual(session(1).tss, 60)
    }

    @MainActor func testSettingAnUnknownLength() {
        sync(event("a", "Run", 1, minutes: nil))
        XCTAssertTrue(session(1).lengthUnknown)
        plan.move(session(1), from: day(1), to: day(2))
        XCTAssertTrue(session(2).lengthUnknown, "moving it answers nothing")
        edit(2) { $0.minutes = 60 }
        XCTAssertFalse(session(2).lengthUnknown, "sixty was right")
        sync(event("a", "Run", 1, minutes: nil))
        XCTAssertFalse(session(2).lengthUnknown)
    }

    @MainActor func testDeletedThereGoesHere() {
        sync(event("a", "Run", 1), event("b", "Bike", 2))
        plan.move(session(1), from: day(1), to: day(4))
        XCTAssertEqual(sync(event("b", "Bike", 2)).removed, 1)
        XCTAssertEqual(names(4), [])
    }

    /// Its own day has scrolled off the feed. That isn't a deletion.
    @MainActor func testMovedOutOfThePastStays() {
        sync(event("a", "Run", -1), event("b", "Bike", 2))
        plan.move(session(-1), from: day(-1), to: day(1))
        sync(event("b", "Bike", 2))
        XCTAssertEqual(names(1), ["Run"])
    }

    @MainActor func testTwoCalendarsWithTheSameWorkout() {
        sync(event("a", "Tempo Run", 1))
        sync(event("z", "Tempo Run", 1, hour: 7), source: "calendar:Club")
        XCTAssertEqual(names(1), ["Tempo Run"])
        plan.move(session(1), from: day(1), to: day(3))
        XCTAssertEqual(names(1), [], "the other one came along"); XCTAssertEqual(names(3), ["Tempo Run"])
        sync(event("a", "Tempo Run", 1)); sync(event("z", "Tempo Run", 1, hour: 7), source: "calendar:Club")
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Tempo Run"])
        edit(3) { $0.name = "Easy Jog"; $0.minutes = 25 }
        XCTAssertEqual(names(3), ["Easy Jog"])
        // A third, connected after the move.
        sync(event("y", "Tempo Run", 1), source: "calendar:New")
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Easy Jog"])
        plan.useCalendarVersion(session(3), on: day(3))
        XCTAssertEqual(names(1), ["Tempo Run"]); XCTAssertEqual(names(3), [])
    }

    @MainActor func testTheWeeklyScheduleDoesntFillTheGap() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(3), name: "Swim", minutes: 45))
        sync(event("a", "Run", 1))
        XCTAssertEqual(names(1), ["Run"])
        plan.move(session(1), from: day(1), to: day(3))
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Run", "Swim"])
        sync(event("a", "Run", 1))
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Run", "Swim"])
    }

    @MainActor func testPushingBackAWeekSurvivesASync() {
        sync(event("a", "Run", 0, hour: 23), event("b", "Bike", 9))
        plan.pushBack(from: day(0), scope: .day)
        XCTAssertEqual(names(0), []); XCTAssertEqual(names(1), ["Run"])
        sync(event("a", "Run", 0, hour: 23), event("b", "Bike", 9))
        XCTAssertEqual(names(0), []); XCTAssertEqual(names(1), ["Run"], "once, not twice")
    }

    @MainActor func testEditingAWeeklyWorkoutChangesOneDay() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(1), name: "Gym", minutes: 45))
        try! container.mainContext.save()
        XCTAssertTrue(plan.edit(session(1), on: day(1), to: WorkoutFacts(date: day(1), name: "Gym", minutes: 20, hour: 18, minute: 0,
                                                                         category: .strength, intensity: .easy)))
        XCTAssertEqual(session(1).minutes, 20); XCTAssertEqual(session(1).hour, 18)
        XCTAssertEqual(session(8).minutes, 45)
    }

    @MainActor func testWhatIsntYoursToEdit() {
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Intervals", source: "coach:Riley", externalID: "coach-1"))
        try! container.mainContext.save()
        XCTAssertFalse(plan.canEdit(session(1))); XCTAssertTrue(plan.canMove(session(1)))
        XCTAssertFalse(plan.canEdit(session(1).asCompleted))
    }

    @MainActor func testUndoPutsEverythingBack() {
        sync(event("a", "Run", 1))
        ensureDay(plan: plan, date: day(1)).setMovedTime(DayLog.moveKey(session: "a"), to: 600)
        let undo = plan.trainingRestore(for: [day(1), day(3)])
        plan.move(session(1), from: day(1), to: day(3))
        XCTAssertEqual(session(3).hour, 10, "the time it was dragged to goes with it")
        undo()
        XCTAssertEqual(session(1).hour, 10); XCTAssertFalse(session(1).isEdited); XCTAssertEqual(names(3), [])
        XCTAssertEqual(plan.plannedWorkouts(on: day(1)).first?.externalID, "a")
    }

    /// Half the time is half the distance, on a calendar's workout or not.
    @MainActor func testMilesFollowTheLength() {
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Run", minutes: 60, source: "trainingpeaks", externalID: "a", distanceMiles: 6))
        plan.plannedWorkouts.append(PlannedWorkout(date: day(2), name: "Run", minutes: 60, distanceMiles: 6))
        try! container.mainContext.save()
        for n in 1...2 {
            edit(n) { $0.minutes = 30 }
            XCTAssertEqual(session(n).distanceMiles ?? 0, 3, accuracy: 0.001)
            edit(n) { $0.minutes = 60 }
            XCTAssertEqual(session(n).distanceMiles ?? 0, 6, accuracy: 0.001)
        }
    }

    /// What earlier versions left behind.
    @MainActor func testOldCopiesAreJoinedToTheirOriginals() {
        sync(event("a", "Tempo Run", 1), event("b", "Swim", 2))
        ensureDay(plan: plan, date: day(1)).setWorkoutSkipped("a", true)
        ensureDay(plan: plan, date: day(2)).setWorkoutSkipped("b", true)
        plan.plannedWorkouts.append(PlannedWorkout(date: day(3), name: "Tempo Run", minutes: 60, hour: 17))
        try! container.mainContext.save()
        XCTAssertEqual(plan.joinMovedCopies(), 1)
        XCTAssertEqual(names(1), []); XCTAssertEqual(names(3), ["Tempo Run"]); XCTAssertEqual(session(3).hour, 17)
        XCTAssertEqual(plan.plannedWorkouts.count, 2)
        XCTAssertEqual(names(2), [], "just called off, still called off")
        sync(event("a", "Tempo Run", 1), event("b", "Swim", 2))
        XCTAssertEqual(names(3), ["Tempo Run"]); XCTAssertEqual(names(1), [])
    }
}
