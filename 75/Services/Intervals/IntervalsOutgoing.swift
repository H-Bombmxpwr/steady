import Foundation

/// The next week of the Day Plan, as Intervals.icu events. From there its own
/// "Upload planned workouts" setting puts them on a Garmin.
enum IntervalsOutgoing {
    static let prefix = "steady-"
    static let days = 7

    struct Item: Equatable {
        let key: String
        let day: String
        let body: [String: AnyHashable]

        var type: String? { body["type"] as? String }

        /// Changes when anything that would be sent does.
        var fingerprint: String {
            body.keys.sorted().map { "\($0)=\(body[$0]!)" }.joined(separator: "\u{1f}")
        }
    }

    /// What was sent, so it can be changed or taken back.
    struct Sent: Codable, Equatable {
        var id: Int
        var day: String
        var fingerprint: String
        var type: String?
        /// Deleted over there. That's a decision, so it isn't sent again.
        var gone = false
    }

    struct Week {
        var items: [Item] = []
        /// Done already: left alone there, to pair with the recording.
        var finished: Set<String> = []
    }

    static func week(of plan: Plan, includingImported: Bool, from today: Date = Calendar.current.startOfDay(for: Date())) -> Week {
        var out = Week()
        for offset in 0..<days {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: today) else { continue }
            for session in plan.sessions(on: date) {
                let mine = session.origin == .schedule || session.origin == .planned
                // What came from Intervals.icu never goes back to it.
                guard mine || (includingImported && session.origin == .trainingPeaks && session.sourceName != Intervals.name) else { continue }
                let day = DayKey.string(date), key = "\(prefix)\(day)-\(stable(session.skipKey))"
                if session.completed { out.finished.insert(key); continue }
                out.items.append(Item(key: key, day: day, body: body(session, date: date, preset: plan.preset(named: session.name), key: key)))
            }
        }
        return out
    }

    /// The same in every launch, which `hashValue` isn't.
    private static func stable(_ text: String) -> String {
        String(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
    }

    static func body(_ session: TrainingSession, date: Date, preset: WorkoutPreset?, key: String) -> [String: AnyHashable] {
        var out: [String: AnyHashable] = [
            "category": "WORKOUT", "external_id": key,
            "start_date_local": IntervalsAPI.text(date, minutes: session.hour * 60 + session.minute),
            "type": type(of: session), "name": session.name, "moving_time": session.minutes * 60,
            "description": steps(session, exercises: preset?.orderedExercises ?? [])
        ]
        if let tss = session.tss, tss > 0 { out["icu_training_load"] = Int(tss.rounded()) }
        return out
    }

    static func type(of session: TrainingSession) -> String {
        switch session.category {
        case .strength: return "WeightTraining"
        case .mobility: return "Yoga"
        default:
            let sports = Sport.named(in: session.name)
            guard sports.count == 1, let sport = sports.first else { return "Workout" }
            switch sport {
            case .bike: return "Ride"
            case .run: return "Run"
            case .swim: return "Swim"
            case .row: return "Rowing"
            case .walk: return "Walk"
            }
        }
    }

    /// Steps the watch can follow: a line starting with "-", its label, a
    /// length and, for cardio, a heart-rate zone. A step with no length is
    /// dropped on the way to the watch, so each exercise gets a fair guess.
    static func steps(_ session: TrainingSession, exercises: [PresetExercise]) -> String {
        let notes = (session.details ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Written as steps already.
        if notes.split(separator: "\n").contains(where: { $0.hasPrefix("- ") }) { return notes }
        var lines: [String] = notes.isEmpty ? [] : [notes, ""]
        if !exercises.isEmpty {
            lines += exercises.map { "\($0.name): \($0.targetText)" } + [""]
            lines += exercises.map { e in
                let minutes = max(1, Int((Double(e.sets) * (Double(e.reps) * 4 + 90) / 60).rounded()))
                // A number in the label would read as the length.
                let label = e.name.filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces)
                return "- \(label.isEmpty ? "Exercise" : label) \(minutes)m"
            }
        } else if session.category == .cardio {
            switch session.intensity {
            case .easy: lines.append("- \(session.minutes)m Z2 HR")
            case .moderate: lines.append("- \(session.minutes)m Z2-Z3 HR")
            case .hard where session.minutes >= 30:
                lines += ["- Warm up 10m Z1-Z2 HR", "- \(session.minutes - 15)m Z3-Z4 HR", "- Cool down 5m Z1 HR"]
            case .hard: lines.append("- \(session.minutes)m Z3-Z4 HR")
            }
        } else {
            lines.append("- \(session.minutes)m")
        }
        return lines.joined(separator: "\n")
    }

    struct Changes: Equatable {
        var create: [Item] = []
        var update: [(id: Int, item: Item, oldKey: String)] = []
        var delete: [(key: String, id: Int)] = []

        static func == (a: Changes, b: Changes) -> Bool {
            a.create == b.create && a.update.map(\.item) == b.update.map(\.item) && a.delete.map(\.id) == b.delete.map(\.id)
        }
    }

    static func changes(_ week: Week, sent: [String: Sent], today: String) -> Changes {
        var out = Changes()
        let wanted = Set(week.items.map(\.key)).union(week.finished)
        var stale = sent.sorted { $0.key < $1.key }.filter { !$0.value.gone && $0.value.day >= today && !wanted.contains($0.key) }
        for item in week.items {
            if let known = sent[item.key] {
                if !known.gone, known.fingerprint != item.fingerprint { out.update.append((known.id, item, item.key)) }
            } else if let i = stale.firstIndex(where: { $0.value.day == item.day && $0.value.type == item.type }) {
                // A new length or time makes a new key. It's still the same
                // workout, so it keeps its entry.
                let old = stale.remove(at: i)
                out.update.append((old.value.id, item, old.key))
            } else {
                out.create.append(item)
            }
        }
        out.delete = stale.map { ($0.key, $0.value.id) }
        return out
    }
}
