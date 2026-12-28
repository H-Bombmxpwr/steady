import SwiftData
import XCTest
@testable import _5

final class LiftingTests: XCTestCase {
    func testOneRepMax() {
        XCTAssertEqual(OneRepMax.estimate(weight: 200, reps: 1), 200)
        XCTAssertEqual(OneRepMax.estimate(weight: 200, reps: 6)!, 240, accuracy: 0.001)
        XCTAssertNil(OneRepMax.estimate(weight: 200, reps: 13))
        XCTAssertNil(OneRepMax.estimate(weight: nil, reps: 5))
        XCTAssertNil(OneRepMax.estimate(weight: 0, reps: 5))
        XCTAssertNil(OneRepMax.estimate(weight: 100, reps: 0))
    }

    func testSupersetsLinkAndComeApart() {
        var ids: [String?] = Superset.link([nil, nil, nil, nil], at: 0, new: "x")
        XCTAssertEqual(Superset.labels(ids), ["A1", "A2", nil, nil])
        ids = Superset.link(ids, at: 2, new: "y")
        XCTAssertEqual(Superset.labels(ids), ["A1", "A2", "B1", "B2"])
        XCTAssertEqual(Superset.labels(Superset.link(ids, at: 1)), ["A1", "A2", "A3", "A4"], "linking two groups joins them whole")
        XCTAssertEqual(Superset.labels(Superset.unlink(ids, at: 0)), [nil, nil, "A1", "A2"], "one alone isn't a superset")
        XCTAssertEqual(Superset.link(ids, at: 3), ids, "nothing below to link to")
        // Taking out the middle of three leaves nothing next to each other.
        XCTAssertEqual(Superset.unlink(["x", "x", "x"], at: 1), [nil, nil, nil])
        // Two halves cut apart are two groups, not one.
        XCTAssertEqual(Superset.labels(Superset.tidy(["x", "x", nil, "x", "x"])), ["A1", "A2", nil, "B1", "B2"])
    }

    private func ex(_ sets: [(SetType, Bool)], _ id: String? = nil) -> RestRules.Exercise { .init(superset: id, sets: sets) }

    func testRestComesAfterWorkingSets() {
        let one = [ex([(.warmup, true), (.warmup, false), (.normal, false), (.normal, false)])]
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: one), .init(exercise: 0, set: 1, rest: false), "warm-ups flow")
        let working = [ex([(.normal, true), (.normal, false)]), ex([(.normal, false)])]
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: working), .init(exercise: 0, set: 1, rest: true))
        let moving = [ex([(.normal, true)]), ex([(.normal, false)])]
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: moving), .init(exercise: 1, set: 0, rest: true))
        let drop = [ex([(.normal, true), (.drop, false), (.normal, false)])]
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: drop), .init(exercise: 0, set: 1, rest: false), "a drop set follows at once")
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: [ex([(.normal, true)])]), .init(rest: false), "nothing left to rest for")
    }

    /// A1, A2, rest, A1, A2, rest, whatever order they're ticked in.
    func testASupersetRestsAfterTheRound() {
        var all = [ex([(.normal, true), (.normal, false)], "x"), ex([(.normal, false), (.normal, false)], "x")]
        XCTAssertEqual(RestRules.after(set: 0, of: 0, in: all), .init(exercise: 1, set: 0, rest: false))
        all[1].sets[0].done = true
        XCTAssertEqual(RestRules.after(set: 0, of: 1, in: all), .init(exercise: 0, set: 1, rest: true))
        all[1].sets[1].done = true
        XCTAssertEqual(RestRules.after(set: 1, of: 1, in: all), .init(exercise: 0, set: 1, rest: false))
        // Uneven sets: the one with more carries on by itself, with rest.
        let uneven = [ex([(.normal, true), (.normal, false)], "x"), ex([(.normal, true)], "x")]
        XCTAssertEqual(RestRules.after(set: 0, of: 1, in: uneven), .init(exercise: 0, set: 1, rest: true))
    }

    @MainActor func testTheRestTimerKeepsTimeAcrossALaunch() {
        let name = "LiftingTests.\(UUID().uuidString)", store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let now = Date()
        let timer = RestTimer(defaults: store, announces: false)
        timer.start(seconds: 90, next: "Row", now: now)
        timer.add(15, now: now)
        XCTAssertEqual(timer.current!.left(at: now.addingTimeInterval(5)), 100, accuracy: 0.01)
        XCTAssertEqual(RestTimer(defaults: store, announces: false).current?.next, "Row", "iOS may close the app between sets")
        timer.add(-200, now: now)
        XCTAssertNil(timer.current)
        XCTAssertNil(RestTimer(defaults: store, announces: false).current)
    }

    func testADraftComesBackForItsOwnWorkoutAndDay() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { WorkoutDraft.clear(file) }
        let draft = WorkoutDraft(day: "2026-12-27", preset: "Push", name: "Push", minutes: 50, outdoor: false, category: .strength, intensity: .hard,
                                 startTime: Date(timeIntervalSince1970: 1_800_000_000),
                                 entries: [.init(name: "Bench", superset: "x", sets: [.init(reps: 5, weight: 185, type: .normal, done: true)])])
        draft.save(to: file)
        XCTAssertEqual(WorkoutDraft.load(day: "2026-12-27", preset: nil, from: file), draft)
        XCTAssertEqual(WorkoutDraft.load(day: "2026-12-27", preset: "push", from: file), draft)
        XCTAssertNil(WorkoutDraft.load(day: "2026-12-27", preset: "Pull", from: file))
        XCTAssertNil(WorkoutDraft.load(day: "2026-12-28", preset: nil, from: file))
    }

    @MainActor private func plan(_ body: (Plan, ModelContext) -> Void) throws {
        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
        body(plan, container.mainContext)
    }

    @MainActor func testHistoryGathersAnExerciseAcrossDays() throws {
        try plan { plan, _ in
            for (i, w) in [185.0, 205, 195].enumerated() {
                let day = DayLog(date: Calendar.current.date(byAdding: .day, value: i - 5, to: Date())!)
                let log = WorkoutLog(name: "Lower", minutes: 50)
                log.sets = [SetLog(exerciseName: i == 1 ? "back squat" : "Back Squat", setIndex: 0, reps: 10, weightLbs: 300, type: .warmup),
                            SetLog(exerciseName: "Back Squat", setIndex: 1, reps: 5, weightLbs: w)]
                day.workouts = [log]
                plan.days.append(day)
            }
            let history = LiftHistory.of("BACK SQUAT", in: plan)
            XCTAssertEqual(history?.sessions.count, 3)
            XCTAssertEqual(history?.heaviest?.topWeight, 205, "a warm-up is no record")
            XCTAssertEqual(history!.best!.oneRepMax!, 205 * (1 + 5.0 / 30), accuracy: 0.001)
            XCTAssertEqual(history?.sessions.first?.volume, 925)
        }
    }

    /// Workouts imported before 2.1 still follow their coach's changes.
    @MainActor func testOldImportsStillCountAsUnedited() throws {
        try plan { plan, _ in
            let p = WorkoutPreset(name: "Lower", defaultMinutes: 50, category: .strength)
            p.exercises = [PresetExercise(name: "Squat", sets: 3, reps: 8, weightLbs: 185)]
            p.importFingerprint = "Lower\n50\nfalse\nstrength\n\nSquat|3×8 @ 185 lb|0.0|true"
            plan.presets.append(p)
            XCTAssertTrue(p.isUneditedImport)
            p.exercises[0].reps = 6
            XCTAssertFalse(p.isUneditedImport)
        }
    }

    func testSupersetsTravelWithASharedWorkout() {
        let p = WorkoutPreset(name: "Arms", defaultMinutes: 30, category: .strength)
        p.exercises = [PresetExercise(name: "Curl", orderIndex: 0), PresetExercise(name: "Dip", orderIndex: 1)]
        p.setSupersets(Superset.link([nil, nil], at: 0))
        p.exercises[0].restSeconds = 45
        let made = SharedWorkout(p, weights: false, notes: false).makePreset()
        XCTAssertEqual(Superset.labels(made.orderedExercises.map(\.superset)), ["A1", "A2"])
        XCTAssertEqual(made.orderedExercises[0].restSeconds, 45)
        // One sent by 2.0, which had neither.
        let old = #"{"name":"X","sets":3,"reps":5}"#
        XCTAssertNil(try JSONDecoder().decode(SharedWorkout.Exercise.self, from: Data(old.utf8)).superset)
    }
}
