import XCTest
@testable import _5

/// How long a workout is, from what's written in it.
final class WorkoutTextTests: XCTestCase {
    func testRunWalk() {
        for text in ["3 min run / 1.5 min walk for 30 min", "Run 3 min, walk 1.5 min. Total: 30 min", "3:00 run, 1:30 walk, 30 minutes total",
                     "Run 3:00 / walk 1:30 for 30 minutes", "3m jog 90s walk for 30min"] {
            let found = WorkoutText.runWalk(in: text)
            XCTAssertEqual(found?.run, 3, text); XCTAssertEqual(found?.walk, 1.5, text); XCTAssertEqual(found?.total, 30, text)
            XCTAssertEqual(WorkoutText.minutes(in: text), 30, text)
        }
        XCTAssertEqual(WorkoutText.runWalk(in: "7 x 3 min run, 1.5 min walk")?.total, 31.5)
        XCTAssertEqual(WorkoutText.runWalk(in: "3 min run / 1.5 min walk x 6")?.total, 27)
        XCTAssertNil(WorkoutText.runWalk(in: "3 min run / 1.5 min walk")?.total, "a round isn't the workout")
        XCTAssertNil(WorkoutText.runWalk(in: "Walk the dog, then run 5 miles"))
        XCTAssertNil(WorkoutText.runWalk(in: "Easy 45 min run"))
    }

    func testSteps() {
        XCTAssertEqual(WorkoutText.minutes(in: "Warmup\n- 5m easy\n\nMain set 6x\n- 3m Run\n- 1m30 Walk\n\nCooldown\n- 5m"), 37)
        XCTAssertEqual(WorkoutText.minutes(in: "7x\n- 3m Z2 HR\n- 90s Z1 HR"), 32)
        XCTAssertEqual(WorkoutText.minutes(in: "- 1h 60%\n- 10m 50%"), 70)
        XCTAssertNil(WorkoutText.minutes(in: "- 10m easy\n- 2km hard\n- 10m easy"), "one step has no time")
        XCTAssertNil(WorkoutText.minutes(in: "- 3x10 squats\n- 3x10 bench"))
        XCTAssertNil(WorkoutText.minutes(in: "- 400mtr\n- 100m strides"))
        XCTAssertNil(WorkoutText.minutes(in: "Keep it steady."))
    }

    private func event(_ title: String, _ notes: String?, minutes: Int?) -> ICSEvent {
        let start = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!
        return ICSEvent(uid: "a", summary: title, description: notes, start: start,
                        end: minutes.map { start.addingTimeInterval(Double($0) * 60) }, isAllDay: false)
    }

    func testACalendarsHourSlotIsntTheWorkout() throws {
        let w = try XCTUnwrap(TrainingPeaksSync.interpret(event("Run/Walk Intervals", "3 min run / 1.5 min walk for 30 min", minutes: 60)))
        XCTAssertEqual(w.minutes, 30)
        XCTAssertNotEqual(w.intensity, .hard)
        XCTAssertFalse(w.lengthUnknown)
        XCTAssertEqual(TrainingPeaksSync.interpret(event("3 min run / 1.5 min walk", nil, minutes: 40))?.minutes, 40)
        XCTAssertEqual(TrainingPeaksSync.interpret(event("Easy Run", "Nice and slow", minutes: 45))?.minutes, 45)
    }

    func testNoLengthIsSaidOutLoud() throws {
        let w = try XCTUnwrap(TrainingPeaksSync.interpret(event("Easy Run", nil, minutes: nil)))
        XCTAssertTrue(w.lengthUnknown)
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        TrainingPeaksSync.apply([event("Easy Run", nil, minutes: nil)], to: plan)
        XCTAssertTrue(plan.sessions(on: Date()).first?.subtitle.hasPrefix("Length not given") ?? false)
        TrainingPeaksSync.apply([event("Easy Run", nil, minutes: 35)], to: plan)
        XCTAssertEqual(plan.sessions(on: Date()).first?.lengthUnknown, false, "the next sync fills it in")
        XCTAssertEqual(plan.sessions(on: Date()).first?.minutes, 35)
    }

    private func intervals(_ extra: String) throws -> TrainingPeaksSync.ParsedWorkout? {
        let json = #"{"id":5,"start_date_local":"\#(DayKey.string(Date()))T06:30:00","category":"WORKOUT","type":"Run","name":"Run Walk"\#(extra)}"#
        return Intervals.read(try IntervalsAPI.decoder.decode(IntervalsAPI.Event.self, from: Data(json.utf8)))?.1
    }

    func testIntervalsReadsTheSteps() throws {
        let steps = #","moving_time":3600,"workout_doc":{"steps":[{"reps":6,"steps":[{"duration":180},{"duration":90}]},{"duration":180}]}"#
        XCTAssertEqual(try intervals(steps)?.minutes, 30)
        XCTAssertEqual(try intervals(#","moving_time":3600,"description":"3 min run / 1.5 min walk for 30 min""#)?.minutes, 30)
        XCTAssertEqual(try intervals(#","moving_time":2400,"workout_doc":{"steps":[{"distance":2000},{"duration":180}]}"#)?.minutes, 40)
        XCTAssertEqual(try intervals(#","moving_time":2400,"workout_doc":"odd""#)?.minutes, 40)
        XCTAssertEqual(try intervals(#","description":"- 10m\n- 20m""#)?.minutes, 30)
        XCTAssertEqual(try intervals("")?.lengthUnknown, true)
    }

    func testRunWalkBurnsLessThanARun() {
        func burn(_ name: String, _ minutes: Int) -> Int {
            FuelingEngine.plan(for: TrainingSession(id: "x", name: name, minutes: minutes, hour: 7, minute: 0, category: .cardio, intensity: .moderate),
                               bodyweightLbs: 216).burnCalories
        }
        let mix = burn("3 min run / 1.5 min walk", 30)
        XCTAssertEqual(mix, 285, accuracy: 15)
        XCTAssertLessThan(mix, burn("Run", 30))
    }
}
