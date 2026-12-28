import Foundation

/// A workout being logged, kept on this phone until it's logged or cleared, so
/// leaving the screen (or iOS closing the app between sets) loses nothing.
struct WorkoutDraft: Codable, Equatable {
    struct Entry: Codable, Equatable {
        struct Set: Codable, Equatable {
            var reps: Int
            var weight: Double?
            var type: SetType
            var done: Bool
        }
        var name: String
        var superset: String?
        var sets: [Set]
    }

    /// `DayKey` of the day it's for.
    var day: String
    var preset: String?
    var name: String
    var minutes: Int
    var outdoor: Bool
    var category: WorkoutCategory
    var intensity: WorkoutIntensity
    var startTime: Date
    var entries: [Entry]

    static var file: URL {
        let folder = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("workout-draft.json")
    }

    static func load(day: String, preset: String?, from file: URL = file) -> WorkoutDraft? {
        guard let data = try? Data(contentsOf: file), let draft = try? JSONDecoder().decode(WorkoutDraft.self, from: data),
              draft.day == day else { return nil }
        // Opening a particular workout never brings back a different one.
        if let preset, draft.preset?.caseInsensitiveCompare(preset) != .orderedSame { return nil }
        return draft
    }

    func save(to file: URL = file) { try? JSONEncoder().encode(self).write(to: file, options: .atomic) }
    static func clear(_ file: URL = file) { try? FileManager.default.removeItem(at: file) }
}
