import XCTest
@testable import _5

/// Swiping an exercise off a workout used to delete it from the store but
/// leave it on the workout's own array, so the editor kept listing it.
final class PresetExerciseRemovalTests: XCTestCase {

    private func preset() -> WorkoutPreset {
        let p = WorkoutPreset(name: "Upper Body")
        p.exercises.append(PresetExercise(name: "Bench Press", orderIndex: 0, sets: 3, reps: 8, weightLbs: 135))
        p.exercises.append(PresetExercise(name: "Pull Up", orderIndex: 1, sets: 3, reps: 8, weightLbs: nil))
        p.exercises.append(PresetExercise(name: "Curl", orderIndex: 2, sets: 3, reps: 12, weightLbs: 30))
        return p
    }

    func testRemovedExerciseLeavesTheWorkout() {
        let p = preset()
        p.removeExercises([p.orderedExercises[1]])
        XCTAssertEqual(p.orderedExercises.map(\.name), ["Bench Press", "Curl"])
    }

    func testRemovingSeveralAtOnce() {
        let p = preset()
        let ordered = p.orderedExercises
        p.removeExercises([ordered[0], ordered[2]])
        XCTAssertEqual(p.orderedExercises.map(\.name), ["Pull Up"])
    }

    func testRemovingNothingIsHarmless() {
        let p = preset()
        p.removeExercises([])
        XCTAssertEqual(p.exercises.count, 3)
    }
}
