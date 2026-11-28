import Foundation

// App-side: the bundled database (`Exercise`) isn't in the widget target,
// so the bridge between it and `CustomExercise` lives here.

extension CustomExercise {
    /// As a database-style entry, for the pickers and editors.
    var asExercise: Exercise {
        Exercise(n: name, c: category, m: muscle.isEmpty ? [] : [muscle],
                 e: equipment.isEmpty ? nil : equipment, l: nil, i: steps,
                 p: nil, k: nil, u: true)
    }
}

extension Plan {
    func customExercise(named name: String) -> CustomExercise? {
        customExercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A built exercise first (it was made on purpose), then the database.
    func exercise(named name: String) -> Exercise? {
        customExercise(named: name)?.asExercise ?? ExerciseDatabase.shared.byName(name)
    }
}
