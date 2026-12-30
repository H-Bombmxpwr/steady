import SwiftData
import XCTest
@testable import _5

final class SleepGoalTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
    private let targets = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 100)
    private var container: ModelContainer!
    private var plan: Plan!

    @MainActor override func setUp() {
        super.setUp()
        container = try! ModelContainer(for: PersistenceController.shared.container.schema,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        plan = Plan(startDate: day(-40), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
    }

    private func sleep(_ n: Int = 0) -> GoalProgress? {
        CalorieEngine.goalProgress(day: ensureDay(plan: plan, date: day(n)), plan: plan, targets: targets).first { $0.goal == .sleep }
    }

    @MainActor func testOffUntilTurnedOnAndNeverForThePast() {
        XCTAssertFalse(plan.tracks(.sleep))
        XCTAssertFalse(plan.keepSleep([day(0): 5]), "nothing kept while it's off")
        plan.typeSleep(5, on: day(-1)); plan.typeSleep(8, on: day(0))
        XCTAssertNil(sleep())
        plan.setTracking(.sleep, true)
        XCTAssertEqual(sleep()?.met, true)
        XCTAssertNil(sleep(-1), "yesterday was over")
    }

    @MainActor func testANightWithNothingIsLeftOut() {
        let log = ensureDay(plan: plan, date: today)
        log.proteinGrams = 160; log.waterOunces = 120
        for g in [DailyGoal.calories, .photo] { plan.setTracking(g, false) }
        plan.setTracking(.sleep, true)
        XCTAssertNil(sleep())
        XCTAssertEqual(CalorieEngine.completionFraction(day: log, plan: plan, targets: targets), 1)
        plan.typeSleep(5, on: today)
        XCTAssertEqual(CalorieEngine.completionFraction(day: log, plan: plan, targets: targets), 2.0 / 3, accuracy: 0.001)
    }

    @MainActor func testFifteenMinutesShortCounts() {
        plan.setTracking(.sleep, true)
        plan.typeSleep(7.75, on: today)
        XCTAssertEqual(sleep()?.met, true)
        XCTAssertEqual(sleep()?.progress ?? 0, 7.75 / 8, accuracy: 0.001, "the ring tells the truth")
        plan.typeSleep(7.5, on: today)
        XCTAssertEqual(sleep()?.met, false)
        plan.typeSleep(nil, on: today)
        XCTAssertNil(sleep())
    }

    @MainActor func testARecordedNightBeatsATypedOne() {
        plan.setTracking(.sleep, true)
        plan.typeSleep(9, on: today)
        XCTAssertTrue(plan.keepSleep([today: 6]))
        XCTAssertEqual(sleep()?.met, false)
        XCTAssertFalse(plan.keepSleep([today: 6]), "nothing new")
        XCTAssertFalse(plan.keepSleep([:]), "Health locked")
        XCTAssertEqual(plan.dayLog(on: today)?.sleepHours, 6)
        XCTAssertEqual(plan.withTypedSleep([today: 6])[today], 6)
        plan.setTracking(.sleep, false)
        XCTAssertEqual(plan.dayLog(on: today)?.sleepHours, 9, "only what they typed is left")
    }

    @MainActor func testAFinishedNightKeepsItsGoal() {
        plan.setTracking(.sleep, true)
        plan.sleepGoalSince = day(-3)
        _ = ensureDay(plan: plan, date: day(-1))
        plan.keepSleep([day(-1): 7, day(0): 7, day(-2): 7])
        XCTAssertNil(plan.dayLog(on: day(-2)), "sleep alone doesn't make a past day")
        XCTAssertEqual(sleep(-1)?.met, false)
        plan.sleepGoalHours = 7
        XCTAssertEqual(sleep(-1)?.met, false)
        XCTAssertEqual(sleep(0)?.met, true)
    }

    /// Health data, and a goal older versions can't decode.
    @MainActor func testFriendsNeverSeeIt() throws {
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -30, to: Date())!, heightInches: 70, sex: .male, activityLevel: .light)
        container.mainContext.insert(profile)
        ensureDay(plan: plan, date: today).waterOunces = 500
        func status() -> FriendStatus { FriendStatus.build(plan: plan, profile: profile, name: "A", shareGoals: true, shareStreak: false) }
        let before = status()
        plan.setTracking(.sleep, true)
        XCTAssertFalse(status().goals.contains { $0.goal == .sleep })
        plan.typeSleep(3, on: today)
        let after = status()
        XCTAssertEqual(after.goals, before.goals)
        XCTAssertEqual(after.history, before.history)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(after), as: UTF8.self).contains("sleep"))
    }

    @MainActor func testWidgetsFollowTheGoal() {
        plan.setTracking(.sleep, true)
        XCTAssertTrue(WidgetLayout.defaults(for: .large, trackedGoals: ["protein", "sleep"]).contains(.sleep))
        XCTAssertFalse(WidgetLayout.defaults(for: .large, trackedGoals: ["protein"]).contains(.sleep))
    }
}
