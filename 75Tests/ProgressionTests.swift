import XCTest
@testable import _5

final class ProgressionTests: XCTestCase {
    private let date = Date()

    private func session(_ sets: [(Int, Double?)]) -> Progression.Session {
        Progression.Session(date: date, sets: sets.map { Progression.LoggedSet(reps: $0.0, weight: $0.1) })
    }

    func testAllSetsHitGoesUpByTheIncrement() {
        let s = Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5,
                                    last: session([(8, 135), (8, 135), (9, 135)]))
        XCTAssertEqual(s.verdict, .ready)
        XCTAssertEqual(s.weight, 140)
        XCTAssertEqual(s.reps, 8)
    }

    func testMissedSetsHold() {
        let s = Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5,
                                    last: session([(8, 135), (6, 135), (5, 135)]))
        XCTAssertEqual(s.verdict, .notYet(setsHit: 1))
        XCTAssertEqual(s.weight, 135)
    }

    func testLighterSetsDontCount() {
        let s = Progression.suggest(sets: 2, reps: 8, weight: 135, increment: 5,
                                    last: session([(8, 135), (8, 115)]))
        XCTAssertEqual(s.verdict, .notYet(setsHit: 1))
    }

    func testBodyweightAddsARep() {
        let s = Progression.suggest(sets: 3, reps: 10, weight: nil, increment: 5,
                                    last: session([(10, nil), (10, nil), (12, nil)]))
        XCTAssertEqual(s.verdict, .ready)
        XCTAssertNil(s.weight)
        XCTAssertEqual(s.reps, 11)
    }

    func testNoHistory() {
        XCTAssertEqual(Progression.suggest(sets: 3, reps: 8, weight: 100, increment: 5, last: nil).verdict, .noHistory)
    }

    func testLowerBodyGetsTheBiggerJump() {
        let squat = ExerciseDatabase.shared.byName("Barbell Squat")
        let curl = ExerciseDatabase.shared.byName("Barbell Curl")
        XCTAssertEqual(Progression.defaultIncrement(for: squat), 10)
        XCTAssertEqual(Progression.defaultIncrement(for: curl), 5)
    }

    func testEveryBundledExerciseHasPhotos() {
        let all = ExerciseDatabase.shared.exercises
        XCTAssertGreaterThan(all.count, 800)
        XCTAssertTrue(all.allSatisfy { $0.photoURLs.count == 2 })
    }

    func testPerformedTargetUsesTheTopSet() {
        typealias S = WorkoutFormView.SetEntry
        let t = WorkoutFormView.performedTarget([S(reps: 10, weight: 95), S(reps: 8, weight: 140),
                                                 S(reps: 7, weight: 140), S(reps: 0, weight: 140)])
        XCTAssertEqual(t, WorkoutFormView.PresetTarget(sets: 3, reps: 8, weight: 140))
        let bw = WorkoutFormView.performedTarget([S(reps: 12, weight: nil), S(reps: 10, weight: nil)])
        XCTAssertEqual(bw, WorkoutFormView.PresetTarget(sets: 2, reps: 12, weight: nil))
        XCTAssertNil(WorkoutFormView.performedTarget([S(reps: 0, weight: 50)]))
    }

    // MARK: Rep ranges (double progression)

    func testInsideTheRangeAddsReps() {
        let s = Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5, range: 8...12,
                                    last: session([(8, 135), (8, 135), (8, 135)]))
        XCTAssertEqual(s.verdict, .ready)
        XCTAssertEqual(s.weight, 135)
        XCTAssertEqual(s.reps, 9)
    }

    func testBeatingTheTargetJumpsToWhatYouDid() {
        let s = Progression.suggest(sets: 3, reps: 8, weight: 135, increment: 5, range: 8...12,
                                    last: session([(11, 135), (10, 135), (10, 135)]))
        XCTAssertEqual(s.reps, 11, "worst working set was 10, so aim for 11")
        XCTAssertEqual(s.weight, 135)
    }

    func testTopOfTheRangeAddsWeightAndDropsToTheBottom() {
        let s = Progression.suggest(sets: 3, reps: 12, weight: 135, increment: 5, range: 8...12,
                                    last: session([(12, 135), (12, 135), (12, 135)]))
        XCTAssertEqual(s.verdict, .ready)
        XCTAssertEqual(s.weight, 140)
        XCTAssertEqual(s.reps, 8)
    }

    func testTopOfTheRangeWithoutDroppingKeepsTheReps() {
        let s = Progression.suggest(sets: 3, reps: 12, weight: 135, increment: 5, range: 8...12,
                                    dropToBottom: false,
                                    last: session([(12, 135), (12, 135), (12, 135)]))
        XCTAssertEqual(s.weight, 140)
        XCTAssertEqual(s.reps, 12)
    }

    func testMissingTheTargetInsideTheRangeHolds() {
        let s = Progression.suggest(sets: 3, reps: 10, weight: 135, increment: 5, range: 8...12,
                                    last: session([(10, 135), (9, 135), (8, 135)]))
        XCTAssertEqual(s.verdict, .notYet(setsHit: 1))
        XCTAssertEqual(s.reps, 10)
    }

    func testBodyweightAtTheTopStaysPut() {
        let s = Progression.suggest(sets: 3, reps: 15, weight: nil, increment: 5, range: 10...15,
                                    last: session([(15, nil), (15, nil), (16, nil)]))
        XCTAssertNil(s.weight)
        XCTAssertEqual(s.reps, 15)
    }
}
