import XCTest
import UserNotifications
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

final class FriendTrainingTests: XCTestCase {
    private let cal = Calendar.current
    private func key(_ ago: Int, from now: Date = Date()) -> String {
        DayKey.string(cal.date(byAdding: .day, value: -ago, to: now)!)
    }
    private func status(_ name: String, _ history: [String: Double] = [:]) -> FriendStatus {
        FriendStatus(name: name, day: key(0), goals: [], streak: nil, history: history, updatedAt: Date())
    }
    private func challenge(_ kind: Challenge.Kind, start: String, end: String, repeats: Challenge.Repeat? = nil) -> Challenge {
        Challenge(id: "c", creatorID: "me", participantIDs: ["me", "f"], kind: kind, start: start, end: end,
                  createdAt: Date(), repeats: repeats)
    }
    private func plan() -> Plan {
        Plan(startDate: cal.date(byAdding: .day, value: -5, to: Date())!, startingWeight: 200, goalWeight: 180,
             paceLbsPerWeek: 1, proteinTargetGrams: 150)
    }
    private func offer(_ id: String = "o", startsAt: Date? = nil, workout: SharedWorkout? = nil) -> FriendOffer {
        FriendOffer(id: id, fromID: "f", fromName: "Riley", to: ["me"], createdAt: Date(), name: "Ride", minutes: 60,
                    category: "cardio", intensity: "moderate", workout: workout, startsAt: startsAt)
    }

    // MARK: Repeating challenges

    func testWeeklyRounds() {
        let c = challenge(.points, start: "2026-03-02", end: "2026-03-08", repeats: .weekly)
        XCTAssertEqual(c.round(on: "2026-03-01").start, "2026-03-02")
        XCTAssertEqual(c.round(on: "2026-03-08").end, "2026-03-08")
        XCTAssertEqual(c.round(on: "2026-03-09").start, "2026-03-09")
        XCTAssertEqual(c.recentRounds(today: "2026-03-20").map(\.start), ["2026-03-16", "2026-03-09"])
        XCTAssertEqual(c.recentRounds(today: "2026-03-05").count, 1, "no round before the first")
    }

    func testMonthlyRoundsDontDrift() {
        let c = challenge(.points, start: "2026-01-31", end: "2026-02-27", repeats: .monthly)
        XCTAssertEqual(c.round(on: "2026-03-01").start, "2026-02-28")
        XCTAssertEqual(c.round(on: "2026-04-01").start, "2026-03-31")
        XCTAssertEqual(c.round(on: "2027-02-01").start, "2027-01-31")
    }

    func testChallengesFromOlderVersionsStillDecode() throws {
        let json = #"{"id":"a","creatorID":"b","participantIDs":["b"],"kind":"points","start":"2026-01-01","end":"2026-01-07","createdAt":0}"#
        let c = try JSONDecoder().decode(Challenge.self, from: Data(json.utf8))
        XCTAssertNil(c.repeats)
        XCTAssertEqual(c.round(on: "2026-05-01"), c)
    }

    /// They share a record type, so each payload must only decode as itself.
    func testPayloadsDontPassForEachOther() throws {
        let o = try JSONEncoder().encode(offer()), r = try JSONEncoder().encode(FriendReply(about: "o", answer: .yes, at: Date()))
        let c = try JSONEncoder().encode(challenge(.steps, start: key(1), end: key(0)))
        XCTAssertNil(try? JSONDecoder().decode(Challenge.self, from: o))
        XCTAssertNil(try? JSONDecoder().decode(Challenge.self, from: r))
        XCTAssertNil(try? JSONDecoder().decode(FriendOffer.self, from: c))
        XCTAssertNil(try? JSONDecoder().decode(FriendOffer.self, from: r))
        XCTAssertNil(try? JSONDecoder().decode(FriendReply.self, from: o))
    }

    // MARK: Miles and steps

    func testMilesAndStepsShareOnlyTheirOwnDays() {
        let p = plan()
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -30, to: Date())!, heightInches: 70, sex: .male, activityLevel: .moderate)
        for ago in [0, 4] {
            let day = DayLog(date: cal.date(byAdding: .day, value: -ago, to: Date())!)
            let run = WorkoutLog(name: "Run", minutes: 30)
            run.recordedMiles = 3.14
            day.workouts.append(run)
            p.days.append(day)
        }
        let c = challenge(.miles, start: key(1), end: key(0))
        let miles = FriendStatus.build(plan: p, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                       challenges: [c], myID: "me", steps: [key(0): 9000])
        XCTAssertEqual(miles.miles, [key(0): 3.14])
        XCTAssertNil(miles.steps)
        XCTAssertNil(miles.workouts)
        XCTAssertEqual(c.kind.scoreText(c.score(miles)), "3.1")

        let s = challenge(.steps, start: key(1), end: key(0))
        let steps = FriendStatus.build(plan: p, profile: profile, name: "Me", shareGoals: true, shareStreak: true,
                                       challenges: [s], myID: "me", steps: [key(0): 9000, key(1): 500, key(3): 7000],
                                       milestones: ["streak7", "lost10"])
        XCTAssertEqual(s.score(steps), 9500)
        XCTAssertEqual(steps.steps?.count, 2)
        XCTAssertNil(steps.miles)
        XCTAssertEqual(steps.milestones, ["streak7"], "weight badges never leave")
    }

    // MARK: Streaks together

    func testPairStreak() {
        let five = Dictionary(uniqueKeysWithValues: (1...5).map { (key($0), 1.0) })
        var mine = five; mine[key(6)] = 0
        XCTAssertEqual(PairStreak.update(nil, mine: mine, theirs: five)?.days, 5, "today still open doesn't break it")
        mine[key(1)] = 0.5
        XCTAssertNil(PairStreak.update(nil, mine: mine, theirs: five))
    }

    func testPairStreakOutgrowsTheSharedWindow() {
        let window = Dictionary(uniqueKeysWithValues: (0..<35).map { (key($0), 1.0) })
        let known = PairStreak(start: key(50), through: key(1))
        XCTAssertEqual(PairStreak.update(known, mine: window, theirs: window)?.days, 51)
        XCTAssertEqual(PairStreak.update(PairStreak(start: key(90), through: key(60)), mine: window, theirs: window)?.days, 35,
                       "a gap nobody saw isn't assumed")
    }

    func testPairStreakWaitsForALateSync() {
        let known = PairStreak(start: key(50), through: key(2))
        let mine = Dictionary(uniqueKeysWithValues: (0..<35).map { (key($0), 1.0) })
        var theirs = mine; theirs[key(0)] = nil; theirs[key(1)] = nil
        XCTAssertEqual(PairStreak.update(known, mine: mine, theirs: theirs), known)
        theirs[key(1)] = 0
        XCTAssertNil(PairStreak.update(known, mine: mine, theirs: theirs))
    }

    // MARK: Results and recap

    func testRecapShowsSundayAndMondayOnly() {
        let sunday = DayKey.date("2026-03-15")!.addingTimeInterval(36000)
        let ana = Dictionary(uniqueKeysWithValues: (1...7).map { (key($0, from: sunday), 1.0) } + (8...14).map { (key($0, from: sunday), 0.5) })
        let ben = Dictionary(uniqueKeysWithValues: (1...7).map { (key($0, from: sunday), 0.5) })
        let people = [(id: "a", status: status("Ana", ana)), (id: "b", status: status("Ben", ben))]
        let recap = WeeklyRecap.build(people: people, results: [], now: sunday)
        XCTAssertEqual(recap?.top, .init(id: "a", name: "Ana", value: 700))
        XCTAssertEqual(recap?.improved, .init(id: "a", name: "Ana", value: 350), "Ben only just joined")
        XCTAssertEqual(WeeklyRecap.build(people: people, results: [], now: sunday.addingTimeInterval(86400)), recap)
        XCTAssertNil(WeeklyRecap.build(people: people, results: [], now: sunday.addingTimeInterval(2 * 86400)))
    }

    func testResultsNeedTheirNumbers() {
        let days = Dictionary(uniqueKeysWithValues: (0..<35).map { (key($0), 1.0) })
        let people = [(id: "me", status: status("Me", days)), (id: "f", status: status("Riley", days))]
        let done = challenge(.points, start: key(8), end: key(2))
        XCTAssertEqual(ChallengeResult.of(done, people: people, today: key(0))?.winners(myID: "me"),
                       ListFormatter.localizedString(byJoining: ["You", "Riley"]))
        XCTAssertNil(ChallengeResult.of(challenge(.points, start: key(1), end: key(0)), people: people, today: key(0)), "still on")
        XCTAssertNil(ChallengeResult.of(challenge(.points, start: key(40), end: key(34)), people: people, today: key(0)), "history has moved on")
    }

    // MARK: Workouts and sessions

    func testSentWorkoutKeepsWeightsAndNotesPrivateUnlessChosen() {
        let preset = WorkoutPreset(name: "Push", notes: "knee hurts")
        preset.exercises = [PresetExercise(name: "Bench Press", sets: 4, reps: 6, weightLbs: 185)]
        let sent = SharedWorkout(preset, weights: false, notes: false)
        XCTAssertNil(sent.exercises[0].weightLbs)
        XCTAssertNil(sent.notes)
        XCTAssertEqual(SharedWorkout(preset, weights: true, notes: true).exercises[0].weightLbs, 185)

        let p = plan()
        p.presets.append(preset)
        XCTAssertEqual(p.addSharedWorkout(sent, from: "Riley").name, "Push (Riley)")
        XCTAssertEqual(p.addSharedWorkout(sent, from: "Riley").name, "Push (Riley 2)")
        XCTAssertEqual(p.presets.last?.exercises.first?.sets, 4)
    }

    func testFriendSessionJoinsTheDayAndStaysPutWhenPushedBack() {
        let p = plan()
        let today = cal.startOfDay(for: Date())
        p.schedule.append(WorkoutScheduleEntry(weekday: cal.component(.weekday, from: today), name: "Leg Day", minutes: 45, hour: 7, minute: 0))
        let o = offer(startsAt: cal.date(bySettingHour: 18, minute: 30, second: 0, of: today)!)
        p.planSession(o, at: o.startsAt!, with: "With Riley")
        p.planSession(o, at: o.startsAt!, with: "With Riley")
        XCTAssertEqual(Set(p.sessions(on: today).map(\.name)), ["Leg Day", "Ride"], "once, alongside the weekly workout")
        XCTAssertFalse(p.plannedSession(for: "o")!.isImported)

        p.pushBack(from: today, scope: .day)
        XCTAssertEqual(p.sessions(on: today).map(\.name), ["Ride"])
        XCTAssertEqual(p.sessions(on: cal.date(byAdding: .day, value: 1, to: today)!).map(\.name), ["Leg Day"])
    }

    func testOffersExpire() {
        let now = Date()
        XCTAssertTrue(offer(startsAt: now.addingTimeInterval(-600)).isCurrent(now: now), "still going")
        XCTAssertFalse(offer(startsAt: now.addingTimeInterval(-4000)).isCurrent(now: now))
        XCTAssertFalse(offer().isCurrent(now: now.addingTimeInterval(31 * 86400)))
    }
}

final class NotificationTapTests: XCTestCase {
    @MainActor private func request(_ id: String, _ info: [AnyHashable: Any] = [:]) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.userInfo = info
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }

    @MainActor func testOnlyFriendNotificationsOpenFriends() {
        let social = SocialService.shared
        social.tapped = nil
        social.opened(request("hydration-1"))
        XCTAssertNil(social.tapped)
        social.opened(request("social-f0-2026-12-27-closed"))
        XCTAssertNotNil(social.tapped)
        social.tapped = nil
    }
}

final class AISwitchTests: XCTestCase {
    func testOffSendsNothing() async {
        UserDefaults.standard.set(false, forKey: AIFoodEstimator.onKey)
        defer { UserDefaults.standard.removeObject(forKey: AIFoodEstimator.onKey) }
        var sent = 0
        do {
            _ = try await GeminiTransport.send(body: Data(), models: GeminiTransport.fast, key: "k") { _ in
                sent += 1
                throw URLError(.badURL)
            }
            XCTFail("sent with AI off")
        } catch AIFoodEstimator.EstimatorError.turnedOff {
        } catch { XCTFail("\(error)") }
        XCTAssertEqual(sent, 0)
    }
}

final class WatchTests: XCTestCase {
    func testOnlyAWatchWithItsOwnAppOffersASync() {
        XCTAssertEqual(Watch.toSync(chosen: .garmin, garminSeen: false, healthOn: true), .garmin)
        XCTAssertEqual(Watch.toSync(chosen: .samsung, garminSeen: false, healthOn: true), .samsung)
        XCTAssertNil(Watch.toSync(chosen: .apple, garminSeen: true, healthOn: true))
        XCTAssertNil(Watch.toSync(chosen: Watch.none, garminSeen: true, healthOn: true))
        XCTAssertNil(Watch.toSync(chosen: .garmin, garminSeen: true, healthOn: false))
    }

    /// Set up before the question existed: exactly what it was.
    func testNeverAskedKeepsGarmin() {
        XCTAssertEqual(Watch.toSync(chosen: nil, garminSeen: true, healthOn: true), .garmin)
        XCTAssertNil(Watch.toSync(chosen: nil, garminSeen: false, healthOn: true))
    }
}
