import XCTest
@testable import _5

final class BedtimeTests: XCTestCase {
    func testAShortWeekMeansEarlierUpToThreeQuarters() {
        XCTAssertEqual(Bedtime.catchUp(goal: 8, nights: [7.5, 7.5, 7.5]), 30)
        XCTAssertEqual(Bedtime.catchUp(goal: 8, nights: [5, 5, 5, 5]), 45)
        XCTAssertEqual(Bedtime.catchUp(goal: 8, nights: [7.9, 7.9, 7.9]), 0, "six minutes isn't short")
        XCTAssertEqual(Bedtime.catchUp(goal: 8, nights: [9, 9, 9]), 0)
        XCTAssertEqual(Bedtime.catchUp(goal: 8, nights: [4, 4]), 0, "two nights isn't a week")
    }

    func testThePlanComesBeforeTheUsualWakeTime() {
        let planned = Bedtime.tonight(planned: (1290, "Easy Run at 6:30 AM"), goal: 8, nights: [], wakes: [480, 480, 480])
        XCTAssertEqual(planned?.minutes, 1290)
        let usual = Bedtime.tonight(planned: nil, goal: 8, nights: [7, 7, 7], wakes: [420, 400, 440])
        XCTAssertEqual(usual?.minutes, 24 * 60 + 420 - 480 - 45)
        XCTAssertEqual(usual?.earlier, 45)
        XCTAssertNil(Bedtime.tonight(planned: nil, goal: 8, nights: [], wakes: [420]), "too little to go by")
        XCTAssertNil(Bedtime.tonight(planned: nil, goal: 8, nights: [], wakes: [900, 900, 900]), "sleeps by day")
    }

    func testAfterMidnightIsTheNextDay() throws {
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let bed = try XCTUnwrap(Bedtime(minutes: 24 * 60 + 30, reason: "").moment(on: day))
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: bed), DateComponents(hour: 0, minute: 30))
        XCTAssertEqual(cal.startOfDay(for: bed), cal.date(byAdding: .day, value: 1, to: day))
    }
}

@MainActor
final class BadgeTests: XCTestCase {
    private let keys = ["milestones.celebrated", "milestones.dates", "milestones.version"]
    private var saved: [String: Any?] = [:]
    override func setUp() async throws { for k in keys { saved[k] = UserDefaults.standard.object(forKey: k); UserDefaults.standard.removeObject(forKey: k) } }
    override func tearDown() async throws { for k in keys { UserDefaults.standard.set(saved[k] ?? nil, forKey: k) } }

    func testFriendsBadgesAreReadBackAndWeightIsNot() {
        XCTAssertEqual(Milestone.badge("streak14")?.label, "14-day streak")
        XCTAssertEqual(Milestone.badge("lifted100000")?.group, .training)
        XCTAssertEqual(Milestone.badge("liftedkg50000")?.family, "liftedkg")
        XCTAssertNil(Milestone.badge("lost10"))
        XCTAssertNil(Milestone.badge("madeup5"))
        XCTAssertNil(Milestone.badge("streak"))
    }

    func testAnUpdateSaysNothingAboutOldWinsAndNewOnesAreDated() {
        let old = Milestone.all(["workouts": 60])
        XCTAssertEqual(BadgeBook.note(old), [], "already earned when badges arrived")
        XCTAssertTrue(BadgeBook.earned.contains("workouts50"))
        let fresh = BadgeBook.note(Milestone.all(["workouts": 100]))
        XCTAssertEqual(fresh.map(\.id), ["workouts100"])
        XCTAssertNotNil(BadgeBook.dates["workouts100"])
        XCTAssertNil(BadgeBook.dates["workouts50"])
        XCTAssertEqual(BadgeBook.note(Milestone.all(["workouts": 100])), [], "once")
    }

    func testAStreakThatEndedWasStillEarnedButWeightComesAndGoes() {
        let all = Milestone.all(["streak": 2, "lost": 1], kept: ["streak7", "lost5"])
        XCTAssertEqual(all.first { $0.id == "streak7" }?.earned, true)
        XCTAssertEqual(all.first { $0.id == "lost5" }?.earned, false)
    }

    func testTheShortRowHasTheBestOfEachAndThreeToGo() {
        let short = Milestone.highlights(Milestone.all(["workouts": 60, "water": 6, "foods": 0, "perfect": 1, "photos": 0]))
        XCTAssertEqual(short.filter(\.earned).map(\.id), ["workouts50", "perfect1"])
        XCTAssertEqual(short.filter { !$0.earned }.count, 3)
        XCTAssertEqual(short.first { !$0.earned }?.id, "water7", "the closest first")
    }

    func testRecordsStartWithTheSecondTime() {
        func session(_ days: Double, _ weight: Double) -> LiftHistory.Session {
            .init(date: Date(timeIntervalSince1970: days * 86400), sets: [.init(reps: 5, weight: weight, type: .normal)])
        }
        XCTAssertEqual(LiftHistory(name: "Squat", sessions: [session(1, 100), session(2, 110), session(3, 105), session(4, 110), session(5, 115)]).records, 2)
    }

    func testABadgeReachesTheFeedOnTheDayItWasEarned() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 140)
        let today = Calendar.current.startOfDay(for: Date())
        let moments = FeedMoment.recent(plan: plan, streak: nil, badges: ["workouts50", "workouts10"], badgeDates: ["workouts50": today], workoutsSince: nil)
        XCTAssertEqual(moments.map(\.name), ["workouts50"], "one with no date is old news")
    }

    func testOnlyOnePersonMadeIt() {
        XCTAssertFalse(Creator.isCreator(nil))
        XCTAssertFalse(Creator.isCreator("_someone"))
    }
}

final class ConversationTests: XCTestCase {
    private func got(_ id: String, _ from: String, _ ago: Double) -> CheerMessage {
        CheerMessage(id: id, fromID: from, fromName: from, kind: .cheer, text: id, sentAt: Date().addingTimeInterval(-ago))
    }

    func testBothSidesInOrderAndNobodyElse() {
        let sent = [SentMessage(id: "reply-1", to: "a", kind: .cheer, text: "mine", sentAt: Date().addingTimeInterval(-50)),
                    SentMessage(id: "2", to: "b", kind: .cheer, text: "other", sentAt: Date())]
        let lines = ThreadLine.between("a", received: [got("late", "a", 10), got("early", "a", 100), got("x", "b", 1)], sent: sent)
        XCTAssertEqual(lines.map(\.text), ["early", "mine", "late"])
        XCTAssertEqual(lines.map(\.mine), [false, true, false])
        XCTAssertEqual(lines[1].topic, .reply)
    }

    func testTheScoreCountsOnlyChallengesYouWereBothIn() throws {
        func result(_ id: String, _ won: [String], _ people: [String]?) -> ChallengeResult {
            ChallengeResult(challengeID: id, title: id, start: "2026-01-01", end: "2026-01-07", winnerIDs: won, winnerNames: won, score: "", participantIDs: people)
        }
        let record = HeadToHead.between("me", "r", results: [result("1", ["me"], ["me", "r"]), result("2", ["r"], ["me", "r", "j"]), result("3", ["j"], ["me", "r", "j"]),
                                                             result("4", ["me", "r"], ["me", "r"]), result("5", ["me"], ["me", "j"]), result("6", ["me"], nil)], challenges: [])
        XCTAssertEqual([record.mine, record.theirs, record.ties], [1, 1, 1])
        XCTAssertEqual(record.results.count, 4)
        // One saved before participants were kept still opens.
        let old = #"{"challengeID":"c","title":"t","start":"a","end":"b","winnerIDs":[],"winnerNames":[],"score":"1"}"#
        XCTAssertNil(try JSONDecoder().decode(ChallengeResult.self, from: Data(old.utf8)).participantIDs)
    }
}

final class IntervalsLinkTests: XCTestCase {
    func testItsCalendarLinkIsKnownByItsAddress() {
        XCTAssertTrue(TrainingFeed.isIntervals("https://intervals.icu/api/cal/i0/0000.ics"))
        XCTAssertTrue(TrainingFeed.isIntervals("webcal://www.intervals.icu/api/cal/i0/0000.ics"))
        XCTAssertFalse(TrainingFeed.isIntervals("https://example.com/intervals.icu.ics"))
        XCTAssertFalse(TrainingFeed.isIntervals("https://notintervals.icu/a.ics"))
    }
}
