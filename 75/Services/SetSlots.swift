import Foundation

/// How sets line up, label and read — the set table's logic, kept out of
/// the view so it can be tested.
enum SetSlots {
    /// The badge for each set, in order: working sets numbered 1, 2, 3… (a
    /// to-failure set takes its place in the count but shows F); warm-ups
    /// and drop sets lettered.
    static func labels(_ types: [SetType]) -> [String] {
        var working = 0
        return types.map { type in
            if type.isWorking { working += 1 }
            return type.letter ?? "\(working)"
        }
    }

    /// Where set `index` sits within its group: the 2nd warm-up is
    /// (.warmup, 1), the 3rd working set (.working, 2).
    static func slot(_ types: [SetType], at index: Int) -> (group: SetType.Group, ordinal: Int)? {
        guard types.indices.contains(index) else { return nil }
        let group = types[index].group
        return (group, types[..<index].filter { $0.group == group }.count)
    }

    /// The set from last time in the same slot as set `index` today — 2nd
    /// warm-up next to 2nd warm-up, 3rd working set next to 3rd working set.
    static func previous(for types: [SetType], at index: Int,
                         in last: [Progression.LoggedSet]) -> Progression.LoggedSet? {
        guard let slot = slot(types, at: index) else { return nil }
        let same = last.filter { $0.type.group == slot.group }
        return same.indices.contains(slot.ordinal) ? same[slot.ordinal] : nil
    }

    /// "135 × 8", or "BW × 12" for bodyweight.
    static func describe(_ set: Progression.LoggedSet) -> String {
        let w = (set.weight ?? 0) > 0 ? Units.weightValue(set.weight!, 0...2) : "BW"
        return "\(w) × \(set.reps)"
    }

    /// Every set from a session, for the exercise header:
    /// "Dec 3 · W 95×10, 135×8, 135×8, F 135×7".
    static func summary(_ session: Progression.Session) -> String {
        let sets = session.sets.map { set -> String in
            let w = (set.weight ?? 0) > 0 ? Units.weightValue(set.weight!, 0...2) : "BW"
            let body = "\(w)×\(set.reps)"
            return set.type.letter.map { "\($0) \(body)" } ?? body
        }
        let date = session.date.formatted(.dateTime.month(.abbreviated).day())
        return "\(date) · " + sets.joined(separator: ", ")
    }
}
