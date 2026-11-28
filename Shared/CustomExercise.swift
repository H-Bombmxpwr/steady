import Foundation
import SwiftData

/// An exercise someone built themselves because the bundled database didn't
/// have it. Shaped like the database entries so it slots in everywhere they
/// do: workouts, logging, instructions, and progress history (all keyed by
/// name).
@Model
final class CustomExercise {
    var name: String
    var category: String = "strength"
    var muscle: String = ""
    var equipment: String = ""
    /// One step per entry.
    var steps: [String] = []
    /// Their own photo of the movement, if they added one.
    @Attribute(.externalStorage) var photo: Data?
    var createdAt: Date = Date()

    init(name: String, category: String = "strength", muscle: String = "",
         equipment: String = "", steps: [String] = [], photo: Data? = nil) {
        self.name = name
        self.category = category
        self.muscle = muscle
        self.equipment = equipment
        self.steps = steps
        self.photo = photo
        self.createdAt = Date()
    }
}
