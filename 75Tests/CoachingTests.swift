import CryptoKit
import SwiftData
import XCTest
@testable import _5

final class CoachingTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

    private var container: ModelContainer!
    private var plan: Plan!

    @MainActor override func setUp() {
        super.setUp()
        container = try! ModelContainer(for: PersistenceController.shared.container.schema,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        plan = Plan(startDate: day(-40), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
        plan.schedule.append(WorkoutScheduleEntry(weekday: cal.component(.weekday, from: day(1)), name: "Gym", minutes: 45))
        try! container.mainContext.save()
    }

    private func session(_ id: String, _ n: Int, _ name: String = "Tempo Run", rev: Int = 1) -> CoachSession {
        CoachSession(id: id, day: DayKey.string(day(n)), name: name, minutes: 40, hour: 6, minute: 30, category: "cardio", intensity: "hard",
                     notes: "Hold 7:30s", rev: rev)
    }
    private func names(_ n: Int) -> [String] { plan.sessions(on: day(n)).map(\.name).sorted() }

    // MARK: Sealing

    func testOnlyTheTwoPeopleCanOpenIt() throws {
        let coach = Curve25519.KeyAgreement.PrivateKey(), athlete = Curve25519.KeyAgreement.PrivateKey(), other = Curve25519.KeyAgreement.PrivateKey()
        let note = try SealedNote.seal([session("a", 1)], mine: coach, theirs: athlete.publicKey.rawRepresentation, context: "plan|c|a")
        XCTAssertEqual(try note.open([CoachSession].self, mine: athlete, context: "plan|c|a"), [session("a", 1)])
        XCTAssertEqual(try note.open([CoachSession].self, mine: coach, context: "plan|c|a").count, 1, "its author can read it back")
        XCTAssertThrowsError(try note.open([CoachSession].self, mine: other, context: "plan|c|a"))
        XCTAssertThrowsError(try note.open([CoachSession].self, mine: athlete, context: "report|c|a"), "opened as something else")
        XCTAssertNil(String(data: try JSONEncoder().encode(note), encoding: .utf8)!.range(of: "Tempo"))

        // Another friend passing it off as addressed to them, or altering it.
        var forged = note
        forged.to = other.publicKey.rawRepresentation
        XCTAssertThrowsError(try forged.open([CoachSession].self, mine: other, context: "plan|c|a"))
        var changed = note
        changed.box[changed.box.count - 1] ^= 1
        XCTAssertThrowsError(try changed.open([CoachSession].self, mine: athlete, context: "plan|c|a"))
    }

    /// Everything here travels as the same record type as older kinds, and is
    /// told apart by what decodes.
    func testPayloadsArentMistakenForEachOther() throws {
        let plan = try JSONEncoder().encode(CoachPlan(coaching: "a", offeredAt: Date()))
        let grant = try JSONEncoder().encode(CoachGrant(grantedTo: "c", since: Date()))
        var answers = FeedAnswers()
        answers.react("🔥", to: "x|y")
        let feed = try JSONEncoder().encode(answers), post = try JSONEncoder().encode(FeedPost(postID: "p", text: "Hi", at: Date(), hasPhoto: false))
        func reads<T: Decodable>(_ type: T.Type, _ data: Data) -> Bool { (try? JSONDecoder().decode(type, from: data)) != nil }
        for data in [plan, grant, feed, post] {
            XCTAssertFalse(reads(Challenge.self, data)); XCTAssertFalse(reads(FriendOffer.self, data))
            XCTAssertFalse(reads(FriendReply.self, data)); XCTAssertFalse(reads(FriendStatus.self, data))
        }
        XCTAssertFalse(reads(CoachGrant.self, plan)); XCTAssertFalse(reads(CoachPlan.self, grant))
        XCTAssertFalse(reads(FeedAnswers.self, plan)); XCTAssertFalse(reads(FeedAnswers.self, grant)); XCTAssertFalse(reads(CoachPlan.self, feed))
        let status = try JSONEncoder().encode(FriendStatus(name: "A", day: "", goals: [], streak: nil, history: [:], updatedAt: Date()))
        XCTAssertFalse(reads(FeedPost.self, status))
    }

    func testWhoeverSpokeLastDecidesWhetherCoachingIsOn() {
        let t = Date()
        let grant = CoachGrant(grantedTo: "c", since: t)
        XCTAssertTrue(grant.isActive(plan: nil), "asked for by the person coached, before the coach has planned anything")
        XCTAssertTrue(grant.isActive(plan: CoachPlan(coaching: "a", offeredAt: t)))
        XCTAssertFalse(grant.isActive(plan: CoachPlan(coaching: "a", offeredAt: t, endedAt: t.addingTimeInterval(60))))
        XCTAssertTrue(grant.isActive(plan: CoachPlan(coaching: "a", offeredAt: t, endedAt: t.addingTimeInterval(-60))), "ended before, started again")
        XCTAssertFalse(CoachGrant(grantedTo: "c", since: t, endedAt: t).isActive(plan: nil))
    }

    // MARK: On the calendar

    @MainActor func testACoachsPlanJoinsTheCalendar() {
        var applied = plan.applyCoach([session("a", 1), session("b", 2, "Long Run")], from: "Riley", applied: [:])
        XCTAssertEqual(names(1), ["Gym", "Tempo Run"], "beside the weekly schedule, not instead of it")
        XCTAssertEqual(names(2), ["Long Run"])
        let tempo = plan.sessions(on: day(1)).first { $0.fromCoach }!
        XCTAssertEqual(tempo.sourceName, "Riley")
        XCTAssertEqual(tempo.details, "Hold 7:30s")

        // The same again changes nothing.
        applied = plan.applyCoach([session("a", 1), session("b", 2, "Long Run")], from: "Riley", applied: applied)
        XCTAssertEqual(plan.plannedWorkouts.count, 2)

        // Moved and renamed by the coach; the other taken off.
        applied = plan.applyCoach([session("a", 3, "Threshold Run", rev: 2)], from: "Riley", applied: applied)
        XCTAssertEqual(names(1), ["Gym"]); XCTAssertEqual(names(2), []); XCTAssertEqual(names(3), ["Threshold Run"])
        XCTAssertEqual(applied, ["a": 2])
    }

    @MainActor func testWhatThePersonDecidedStands() {
        let list = [session("a", 1), session("b", 2)]
        var applied = plan.applyCoach(list, from: "Riley", applied: [:])
        XCTAssertTrue(plan.move(plan.sessions(on: day(1)).first { $0.fromCoach }!, from: day(1), to: day(4)))
        let gone = plan.plannedWorkouts.first { $0.externalID == "coach-b" }!
        plan.plannedWorkouts.removeAll { $0 === gone }
        applied = plan.applyCoach(list, from: "Riley", applied: applied)
        XCTAssertEqual(names(4), ["Tempo Run"], "a sync moved it back")
        XCTAssertEqual(names(2), [], "a sync put back what was taken off")
        applied = plan.applyCoach([session("a", 5, rev: 2), session("b", 2)], from: "Riley", applied: applied)
        XCTAssertEqual(names(5), ["Tempo Run"], "the coach's newer change wins"); XCTAssertEqual(names(4), [])
    }

    @MainActor func testDoneAndPastSessionsAreLeftAlone() {
        let log = DayLog(date: today)
        plan.days.append(log)
        var applied = plan.applyCoach([session("a", 0), session("old", -2)], from: "Riley", applied: [:])
        XCTAssertEqual(names(-2), [], "a coach can't write history")
        log.setCheckedOff(plan.sessions(on: today).first { $0.fromCoach }!, true)
        applied = plan.applyCoach([session("a", 3, rev: 2)], from: "Riley", applied: applied)
        XCTAssertEqual(plan.plannedWorkouts.count, 1); XCTAssertEqual(plan.plannedWorkouts[0].date, today)
        _ = plan.applyCoach([], from: "Riley", applied: applied)
        XCTAssertEqual(plan.plannedWorkouts.count, 1, "removing it took a finished workout")
    }

    @MainActor func testEndingCoaching() {
        _ = plan.applyCoach([session("a", 1), session("b", 2)], from: "Riley", applied: [:])
        plan.endCoaching(keeping: true)
        XCTAssertEqual(names(1), ["Gym", "Tempo Run"], "keeping them lost the weekly workout")
        XCTAssertFalse(plan.plannedWorkouts.contains(where: \.isFromCoach))

        _ = plan.applyCoach([session("c", 3)], from: "Riley", applied: [:])
        plan.endCoaching(keeping: false)
        XCTAssertEqual(names(3), []); XCTAssertEqual(names(2), ["Tempo Run"])
    }

    // MARK: What the coach sees

    @MainActor func testTheReport() {
        let log = DayLog(date: today)
        plan.days.append(log)
        let applied = plan.applyCoach([session("a", 0), session("b", 1)], from: "Riley", applied: [:])
        log.setCheckedOff(plan.sessions(on: today).first { $0.fromCoach }!, true)
        let done = log.workouts[0]
        done.effort = 8
        done.effortNote = "Hot"
        done.recordedMiles = 5.2
        done.recordedHeartRate = 171
        done.recordedCalories = 512
        done.sets = [8, 8].enumerated().map { SetLog(exerciseName: "Squat", setIndex: $0.offset, reps: $0.element, weightLbs: 155) }
        // Something of their own, with numbers a coach has no business with.
        let own = WorkoutLog(name: "Bench", minutes: 30, category: .strength, startHour: 20, startMinute: 0)
        own.sets = [SetLog(exerciseName: "Bench", setIndex: 0, reps: 5, weightLbs: 999)]
        log.workouts.append(own)

        let report = TrainingReport.build(plan: plan, applied: applied)
        let now = report.days.first { $0.day == DayKey.string(today) }!
        let tempo = now.sessions.first { $0.coachID == "a" }!
        XCTAssertEqual(tempo.state, .done)
        XCTAssertEqual(tempo.result, .init(minutes: 40, miles: 5.2, lifts: [8, 8].map { .init(exercise: "Squat", reps: $0, weightLbs: 155) }, effort: 8, note: "Hot"))
        XCTAssertEqual(tempo.result?.liftLines, ["Squat 8, 8 @ 155 lb"])
        let bench = now.sessions.first { $0.name == "Bench" }!
        XCTAssertNil(bench.coachID); XCTAssertNil(bench.result)
        XCTAssertEqual(report.days.first { $0.day == DayKey.string(day(1)) }?.sessions.map(\.name).sorted(), ["Gym", "Tempo Run"])
        let text = String(data: try! JSONEncoder().encode(report), encoding: .utf8)!
        for secret in ["999", "171", "512"] { XCTAssertFalse(text.contains(secret), "\(secret) was sent") }
        XCTAssertNil(TrainingReport.build(plan: plan, shareDistance: false).days.first { $0.day == now.day }?
            .sessions.first { $0.coachID == "a" }?.result?.miles)
    }

    @MainActor func testTheCoachsNewerChangesShowOnTopOfTheReport() {
        let applied = plan.applyCoach([session("a", 1), session("b", 2), session("c", 2, "Bike")], from: "Riley", applied: [:])
        XCTAssertTrue(plan.move(plan.sessions(on: day(2)).first { $0.name == "Bike" }!, from: day(2), to: day(4)))
        let report = TrainingReport.build(plan: plan, applied: applied)
        // Since then: "a" moved to day 3, "b" removed, "d" added.
        let mine = [session("a", 3, rev: 2), session("c", 2, "Bike"), session("d", 1, "Swim")]
        let days = CoachedDay.build((1...4).map(day), report: report, sessions: mine)
        XCTAssertEqual(days.map { $0.items.map(\.session.name) }, [["Swim", "Gym"], [], ["Tempo Run"], ["Bike"]])
        XCTAssertTrue(days[2].items[0].pending); XCTAssertFalse(days[3].items[0].pending)
        XCTAssertEqual(days[3].items[0].mine?.day, DayKey.string(day(4)), "changing it would move it back to where the coach had it")
        XCTAssertNil(days[0].items.first { $0.session.name == "Gym" }?.mine, "someone else's isn't the coach's to change")
        // Nothing reported yet: the coach still sees what they've planned.
        XCTAssertEqual(CoachedDay.build([day(3)], report: nil, sessions: mine)[0].items.count, 1)
    }

    func testChangesInWords() {
        XCTAssertNil(CoachChanges.summary(from: [session("a", 1)], to: [session("a", 1)]))
        XCTAssertEqual(CoachChanges.summary(from: [session("a", 1), session("b", 1)], to: [session("a", 2, rev: 2), session("c", 1), session("d", 1)]),
                       "2 added, 1 changed, 1 removed")
    }
}

final class FeedTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date())! }
    private func key(_ ago: Int) -> String { DayKey.string(cal.date(byAdding: .day, value: -ago, to: now)!) }
    private func status(_ name: String, goals: [GoalProgress] = [GoalProgress(goal: .water, progress: 0.5, met: false)],
                        history: [String: Double] = [:]) -> FriendStatus {
        FriendStatus(name: name, day: key(0), goals: goals, streak: nil, history: history, updatedAt: now)
    }

    func testWhatShowsUp() {
        var riley = status("Riley", history: [key(0): 1, key(1): 1, key(2): 0.75, key(20): 1])
        riley.moments = [FeedMoment(id: "w", kind: "workout", at: now.addingTimeInterval(-60), name: "Push", number: 50, category: "strength"),
                         FeedMoment(id: "x", kind: "something newer", at: now)]
        let result = ChallengeResult(challengeID: "c", title: "Most steps", start: key(9), end: key(3), winnerIDs: ["r"], winnerNames: ["Riley"], score: "9 steps")
        let post = FeedPost(postID: "p", text: "Hello", at: now.addingTimeInterval(-30), hasPhoto: false)
        func items(_ hidden: Set<String> = []) -> [FeedItem] {
            FeedItem.build(people: [("r", riley)], posts: ["r": [post], "stranger": [post]], results: [result], hidden: hidden, now: now)
        }
        XCTAssertEqual(items().map(\.id), ["r|post-p", "r|w", "r|goals-\(key(1))", "r|win-c|\(key(9))"],
                       "newest first; today isn't closed, three weeks ago is old news, and strangers aren't shown")
        XCTAssertEqual(items(["r|w"]).count, 3)

        riley.goals = [GoalProgress(goal: .water, progress: 1, met: true)]
        XCTAssertTrue(items().contains { $0.id == "r|goals-\(key(0))" })
        riley.goals = []
        XCTAssertFalse(items().contains { $0.kind == .goals }, "they keep their goals private")
    }

    @MainActor func testFinishedWorkoutsAreSharedOnlyFromWhenItWasTurnedOn() {
        let plan = Plan(startDate: cal.date(byAdding: .day, value: -30, to: now)!, startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        for ago in [0, 1, 3] {
            let day = DayLog(date: cal.date(byAdding: .day, value: -ago, to: cal.startOfDay(for: now))!)
            let log = WorkoutLog(name: "Run \(ago)", minutes: 30, category: .cardio, startHour: 8, startMinute: 0)
            log.createdAt = cal.date(bySettingHour: 8, minute: 30, second: 0, of: day.date)!
            day.workouts.append(log)
            plan.days.append(day)
        }
        func shared(_ since: Date?) -> [String?] { FeedMoment.recent(plan: plan, streak: nil, badges: [], workoutsSince: since, now: now).map(\.name) }
        XCTAssertEqual(shared(nil), [])
        XCTAssertEqual(shared(cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))!), ["Run 0", "Run 1"])
        XCTAssertEqual(shared(now), [], "this morning's was before it was turned on")
    }

    func testStreaksAreDatedByWhenTheyWereReached() {
        let plan = Plan(startDate: now, startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        let found = FeedMoment.recent(plan: plan, streak: 23, badges: [], workoutsSince: nil, now: now)
        XCTAssertEqual(found.map(\.number), [21, 14])
        XCTAssertEqual(found.map(\.id), ["streak-21-\(key(2))", "streak-14-\(key(9))"])
    }

    func testReactionsAndComments() {
        var a = FeedAnswers()
        a.react("🔥", to: "i")
        a.comment("Nice", on: "i")
        a.react(nil, to: "i")
        XCTAssertEqual(a.feedAnswers["i"]?.comments.map(\.text), ["Nice"])
        a.removeComment(a.feedAnswers["i"]!.comments[0].id, from: "i")
        XCTAssertNil(a.feedAnswers["i"], "nothing left to keep")
        a.react("❤️", to: "old", now: now.addingTimeInterval(-100 * 86400))
        a.prune(now: now)
        XCTAssertTrue(a.feedAnswers.isEmpty)
    }
}

final class CoachWorkoutTests: XCTestCase {
    @MainActor func testACoachsExercisesFollowTheirChangesUntilYouEditThem() throws {
        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
        func sent(_ sets: Int) -> SharedWorkout {
            let p = WorkoutPreset(name: "Lower", defaultMinutes: 50, category: .strength)
            p.exercises = [PresetExercise(name: "Squat", sets: sets, reps: 5)]
            return SharedWorkout(p, weights: false, notes: false)
        }
        plan.takeCoachWorkout(sent(3))
        plan.takeCoachWorkout(sent(4))
        XCTAssertEqual(plan.presets.count, 1)
        XCTAssertEqual(plan.preset(named: "lower")?.exercises.map(\.sets), [4])
        plan.preset(named: "Lower")!.exercises[0].sets = 6
        plan.takeCoachWorkout(sent(2))
        XCTAssertEqual(plan.preset(named: "Lower")?.exercises.map(\.sets), [6], "an edit was overwritten")
    }
}
