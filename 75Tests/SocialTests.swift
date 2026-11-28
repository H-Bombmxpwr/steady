import XCTest
@testable import _5

final class SocialTests: XCTestCase {
    private let today = DayKey.string(Date())

    private func status(_ name: String, goals: [GoalProgress] = [], streak: Int? = nil,
                        history: [String: Double] = [:], day: String? = nil) -> FriendStatus {
        FriendStatus(name: name, day: day ?? today, goals: goals, streak: streak,
                     history: history, updatedAt: Date())
    }

    private func keys(_ n: Int) -> [String] {
        let cal = Calendar.current
        return (0..<n).map { DayKey.string(cal.date(byAdding: .day, value: -$0, to: Date())!) }
    }

    // MARK: Day keys

    func testDayKeysRoundTrip() {
        let key = DayKey.string(Date())
        XCTAssertEqual(DayKey.date(key).map { DayKey.string($0) }, key)
        let range = DayKey.range(from: DayKey.date("2026-02-27")!, to: DayKey.date("2026-03-02")!)
        XCTAssertEqual(range, ["2026-02-27", "2026-02-28", "2026-03-01", "2026-03-02"])
    }

    // MARK: Leaderboard

    func testLeaderboardIsFairAcrossDifferentGoalSets() {
        // One tracks five goals, one tracks two: both perfect = same points.
        let days = keys(3)
        let full = Dictionary(uniqueKeysWithValues: days.map { ($0, 1.0) })
        let half = Dictionary(uniqueKeysWithValues: days.map { ($0, 0.5) })
        let ranked = Leaderboard.rank([("a", status("Ana", history: full)),
                                       ("b", status("Ben", history: full)),
                                       ("c", status("Cy", history: half))], days: days)
        XCTAssertEqual(ranked.map(\.points), [300, 300, 150])
        XCTAssertEqual(ranked.map(\.rank), [1, 1, 3])
    }

    // MARK: Challenges

    func testChallengeScoring() {
        let days = keys(3).reversed()
        let challenge = Challenge(id: "x", creatorID: "a", participantIDs: ["a", "b"],
                                  kind: .perfectDays, start: days.first!, end: days.last!, createdAt: Date())
        let a = status("Ana", history: Dictionary(uniqueKeysWithValues: days.map { ($0, 1.0) }))
        let b = status("Ben", history: [days.first!: 1, days.last!: 0.8])
        let outsider = status("Zed", history: Dictionary(uniqueKeysWithValues: days.map { ($0, 1.0) }))
        let standings = challenge.standings([("a", a), ("b", b), ("z", outsider)])
        XCTAssertEqual(standings.map(\.id), ["a", "b"])
        XCTAssertEqual(standings.map(\.score), [3, 1])

        var points = challenge
        points.kind = .points
        XCTAssertEqual(points.score(b), 180)
    }

    // MARK: Events

    func testClosingAllGoalsIsNewsOnce() {
        let open = status("Ana", goals: [GoalProgress(goal: .protein, progress: 0.5, met: false)])
        let closed = status("Ana", goals: [GoalProgress(goal: .protein, progress: 1, met: true)])
        XCTAssertEqual(SocialEvent.diff(old: open, new: closed, today: today), [.closedAllGoals(name: "Ana")])
        XCTAssertEqual(SocialEvent.diff(old: closed, new: closed, today: today), [])
        XCTAssertEqual(SocialEvent.diff(old: nil, new: closed, today: today), [], "first sighting isn't news")
    }

    func testStreakMilestones() {
        XCTAssertEqual(SocialEvent.diff(old: status("Ana", streak: 6), new: status("Ana", streak: 7), today: today),
                       [.streakMilestone(name: "Ana", days: 7)])
        XCTAssertEqual(SocialEvent.diff(old: status("Ana", streak: 7), new: status("Ana", streak: 8), today: today), [])
    }

    // MARK: What gets shared

    func testStatusCarriesNoRawNumbersAndRespectsGoalChoices() throws {
        let plan = Plan(startDate: Calendar.current.date(byAdding: .day, value: -3, to: Date())!,
                        startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        plan.setTracking(.water, false)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!,
                                  heightInches: 70, sex: .male, activityLevel: .moderate)
        let day = DayLog(date: Date())
        day.proteinGrams = 151
        day.waterOunces = 77
        day.caloriesEaten = 1234
        plan.days.append(day)

        var built = FriendStatus.build(plan: plan, profile: profile, name: "Me",
                                       shareGoals: true, shareStreak: false)
        // A fixed timestamp: the real one's digits could contain a "secret".
        built.updatedAt = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertFalse(built.goals.map(\.goal).contains(.water))
        XCTAssertTrue(built.goals.contains { $0.goal == .protein && $0.met })
        XCTAssertNil(built.streak)

        let json = String(decoding: try JSONEncoder().encode(built), as: UTF8.self)
        for secret in ["151", "1234", "77", "200", "180"] {
            XCTAssertFalse(json.contains(secret), "payload leaked \(secret)")
        }

        let hidden = FriendStatus.build(plan: plan, profile: profile, name: "Me",
                                        shareGoals: false, shareStreak: false)
        XCTAssertTrue(hidden.goals.isEmpty)
        XCTAssertFalse(hidden.history.isEmpty, "daily score still feeds the leaderboard")
    }
}

final class WorkoutChallengeTests: XCTestCase {
    private func challenge(_ kind: Challenge.Kind, exercise: String? = nil) -> Challenge {
        let today = DayKey.string(Date())
        let start = DayKey.string(Calendar.current.date(byAdding: .day, value: -2, to: Date())!)
        return Challenge(id: "c", creatorID: "me", participantIDs: ["me", "f"], kind: kind,
                         start: start, end: today, createdAt: Date(), exercise: exercise)
    }

    private func planWithBench() -> (Plan, UserProfile) {
        let plan = Plan(startDate: Calendar.current.date(byAdding: .day, value: -5, to: Date())!,
                        startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!,
                                  heightInches: 70, sex: .male, activityLevel: .moderate)
        let day = DayLog(date: Date())
        let log = WorkoutLog(name: "Push", minutes: 50)
        let heavy = SetLog(exerciseName: "Bench Press", reps: 5)
        heavy.weightLbs = 185
        let light = SetLog(exerciseName: "Bench Press", reps: 10)
        light.weightLbs = 135
        let curl = SetLog(exerciseName: "Barbell Curl", reps: 10)
        curl.weightLbs = 60
        log.sets = [heavy, light, curl]
        day.workouts.append(log)
        plan.days.append(day)
        return (plan, profile)
    }

    func testWorkoutNumbersAreSharedOnlyInsideAWorkoutChallenge() {
        let (plan, profile) = planWithBench()
        let none = FriendStatus.build(plan: plan, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                      challenges: [challenge(.points)], myID: "me")
        XCTAssertNil(none.workouts)
        XCTAssertNil(none.lifts)

        let notMine = FriendStatus.build(plan: plan, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                         challenges: [challenge(.volume)], myID: "someone-else")
        XCTAssertNil(notMine.workouts, "not a participant: nothing shared")
    }

    func testTotalsChallenges() {
        let (plan, profile) = planWithBench()
        let c = challenge(.volume)
        let me = FriendStatus.build(plan: plan, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                    challenges: [c], myID: "me")
        XCTAssertEqual(c.score(me), 185 * 5 + 135 * 10 + 60 * 10)
        var minutes = c; minutes.kind = .workoutMinutes
        XCTAssertEqual(minutes.score(me), 50)
        var count = c; count.kind = .workoutCount
        XCTAssertEqual(count.score(me), 1)
        XCTAssertNil(me.lifts, "totals challenges don't share individual lifts")
    }

    func testLiftPRSharesOnlyThatLift() {
        let (plan, profile) = planWithBench()
        let c = challenge(.liftPR, exercise: "Bench Press")
        let me = FriendStatus.build(plan: plan, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                    challenges: [c], myID: "me")
        XCTAssertEqual(c.score(me), 185)
        XCTAssertEqual(me.lifts?.keys.sorted(), ["bench press"])
        XCTAssertNil(me.workouts)
        XCTAssertEqual(c.title, "Bench Press PR")
    }
}
