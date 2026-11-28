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

    func testLevelUpNames() {
        XCTAssertEqual(LevelUpView.nextName(after: "Push Day", existing: []), "Push Day 2")
        XCTAssertEqual(LevelUpView.nextName(after: "Push Day 2", existing: ["Push Day 3"]), "Push Day 4")
    }
}
