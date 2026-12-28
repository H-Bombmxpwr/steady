import Foundation

// The sums and rules behind logging sets. No views and no storage, so all of
// it can be tested.

/// The most someone could lift once, worked out from a set of several.
enum OneRepMax {
    /// Past this many reps a set says more about endurance than strength.
    static let mostReps = 12

    /// Epley: weight × (1 + reps ÷ 30). A single is just what was lifted.
    static func estimate(weight: Double?, reps: Int) -> Double? {
        guard let weight, weight > 0, (1...mostReps).contains(reps) else { return nil }
        return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
    }
}

/// Exercises done back to back. Those in one share an ID and sit together.
enum Superset {
    /// Links an exercise with the one below it, joining any groups they're in.
    static func link(_ ids: [String?], at index: Int, new: String = UUID().uuidString) -> [String?] {
        guard ids.indices.contains(index), ids.indices.contains(index + 1) else { return ids }
        var out = ids
        let id = ids[index] ?? ids[index + 1] ?? new
        let joined = Set([ids[index], ids[index + 1]].compactMap { $0 })
        for i in out.indices where out[i].map(joined.contains) ?? false { out[i] = id }
        out[index] = id
        out[index + 1] = id
        return tidy(out)
    }

    static func unlink(_ ids: [String?], at index: Int) -> [String?] {
        guard ids.indices.contains(index) else { return ids }
        var out = ids
        out[index] = nil
        return tidy(out)
    }

    /// A group is a run of two or more. Anything left alone, or cut off from
    /// the rest by an exercise removed or moved, isn't one.
    static func tidy(_ ids: [String?]) -> [String?] {
        var out = ids, used = Set<String>(), start = 0
        while start < ids.count {
            var end = start + 1
            while end < ids.count, ids[start] != nil, ids[end] == ids[start] { end += 1 }
            if let id = ids[start] {
                let keep = end - start > 1
                let name = used.contains(id) ? "\(id)-\(start)" : id
                for i in start..<end { out[i] = keep ? name : nil }
                if keep { used.insert(id) }
            }
            start = end
        }
        return out
    }

    /// "A1", "A2", "B1"; nil for an exercise on its own.
    static func labels(_ ids: [String?]) -> [String?] {
        var letters: [String: Int] = [:], counts: [String: Int] = [:]
        return ids.map { id in
            guard let id else { return nil }
            let letter = letters[id] ?? letters.count
            letters[id] = letter
            counts[id, default: 0] += 1
            let name = UnicodeScalar(65 + letter % 26).map(String.init) ?? "A"
            return "\(name)\(counts[id]!)"
        }
    }
}

/// What comes after a set: rest, or straight on.
enum RestRules {
    struct Exercise {
        var superset: String?
        var sets: [(type: SetType, done: Bool)]
        fileprivate var rounds: Int { sets.filter { $0.type != .warmup && $0.done }.count }
        fileprivate var nextSet: Int? { sets.firstIndex { !$0.done } }
    }
    struct Next: Equatable {
        /// Nil when that was the last set.
        var exercise: Int?
        var set: Int?
        var rest: Bool
    }

    static func after(set: Int, of exercise: Int, in all: [Exercise]) -> Next {
        let own = all[exercise]
        let type = own.sets[set].type
        // Warm-ups flow into each other, and a drop set follows at once.
        if type == .warmup, let next = own.nextSet { return Next(exercise: exercise, set: next, rest: false) }
        if set + 1 < own.sets.count, own.sets[set + 1].type == .drop, !own.sets[set + 1].done {
            return Next(exercise: exercise, set: set + 1, rest: false)
        }
        if let id = own.superset {
            let group = all.indices.filter { all[$0].superset == id }
            // Whoever hasn't done this round goes next, with no rest.
            let order = group.filter { $0 > exercise } + group.filter { $0 < exercise }
            if let partner = order.first(where: { all[$0].rounds < own.rounds && all[$0].nextSet != nil }) {
                return Next(exercise: partner, set: all[partner].nextSet, rest: false)
            }
            if let first = group.filter({ all[$0].nextSet != nil }).min(by: { (all[$0].rounds, $0) < (all[$1].rounds, $1) }) {
                return Next(exercise: first, set: all[first].nextSet, rest: true)
            }
        } else if let next = own.nextSet {
            return Next(exercise: exercise, set: next, rest: true)
        }
        let order = Array(all.indices.filter { $0 > exercise }) + all.indices.filter { $0 < exercise }
        guard let next = order.first(where: { all[$0].nextSet != nil }) else { return Next(rest: false) }
        return Next(exercise: next, set: all[next].nextSet, rest: true)
    }
}
