import Foundation
import SwiftData

/// A session planned for one specific date — imported from TrainingPeaks or
/// entered by hand. This is the athlete dashboard's unit of work.
///
/// It deliberately sits alongside `WorkoutScheduleEntry` rather than replacing
/// it: the weekly schedule ("I lift Mon/Wed/Fri") is the right model for
/// habit-building in weight-loss mode, while a training plan is a sequence of
/// distinct dated sessions that changes week to week. `TrainingSession`
/// flattens both into one shape so nothing downstream has to care which it is.
@Model
final class PlannedWorkout {
    /// Start of the day this session belongs to.
    var date: Date
    var name: String
    var minutes: Int
    var hour: Int
    var minute: Int
    var categoryRaw: String = WorkoutCategory.cardio.rawValue
    var intensityRaw: String = WorkoutIntensity.moderate.rawValue
    /// The coach's notes / workout description, kept verbatim.
    var details: String?
    /// "trainingpeaks" | "intervals" | "calendar:<name>" | "manual" | "friends" | "coach:<name>" | "race"
    var source: String = "manual"
    /// The iCalendar UID for imported sessions — the dedupe key, so re-syncing
    /// updates a session in place instead of stacking duplicates.
    var externalID: String?
    /// Planned Training Stress Score, when the source published one. Drives
    /// the intensity inference and the day's carb target.
    var tss: Double?
    var distanceMiles: Double?
    var completedAt: Date?
    /// A workout has been built in the library for this session. Once is
    /// enough: deleting that workout shouldn't bring it back on every sync.
    var workoutBuilt: Bool = false
    /// The calendar didn't say how long, so `minutes` is a guess.
    var lengthUnknown: Bool = false
    /// What the person changed on a calendar's workout (`PlanEdits`), as JSON.
    var editsData: Data? = nil
    var createdAt: Date = Date()

    init(date: Date,
         name: String,
         minutes: Int = 60,
         hour: Int = 7,
         minute: Int = 0,
         category: WorkoutCategory = .cardio,
         intensity: WorkoutIntensity = .moderate,
         details: String? = nil,
         source: String = "manual",
         externalID: String? = nil,
         tss: Double? = nil,
         distanceMiles: Double? = nil) {
        self.date = Calendar.current.startOfDay(for: date)
        self.name = name
        self.minutes = minutes
        self.hour = hour
        self.minute = minute
        self.categoryRaw = category.rawValue
        self.intensityRaw = intensity.rawValue
        self.details = details
        self.source = source
        self.externalID = externalID
        self.tss = tss
        self.distanceMiles = distanceMiles
        self.createdAt = Date()
    }

    var category: WorkoutCategory {
        get { WorkoutCategory(rawValue: categoryRaw) ?? .cardio }
        set { categoryRaw = newValue.rawValue }
    }

    var intensity: WorkoutIntensity {
        get { WorkoutIntensity(rawValue: intensityRaw) ?? .moderate }
        set { intensityRaw = newValue.rawValue }
    }

    /// From a connected calendar: TrainingPeaks, or "calendar:<name>".
    var isImported: Bool { source != "manual" && !isFromRace && !joinsDay }

    var timeString: String {
        let comps = DateComponents(hour: hour, minute: minute)
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Unified session

/// One planned session, whatever it came from. Views and the fueling engine
/// take this so they never branch on "weekly schedule vs imported plan".
struct TrainingSession: Identifiable, Hashable {
    enum Origin: Hashable {
        case schedule          // recurring weekday slot
        case planned           // dated, hand-entered
        case trainingPeaks     // dated, imported
        case logged            // already done, reconstructed from the day's log
    }

    let id: String
    let name: String
    let minutes: Int
    let hour: Int
    let minute: Int
    let category: WorkoutCategory
    let intensity: WorkoutIntensity
    let details: String?
    var tss: Double?
    let distanceMiles: Double?
    let origin: Origin
    let completed: Bool
    /// A stable handle for "I'm not doing this one today."
    ///
    /// Derived from content rather than from a SwiftData object id on
    /// purpose: a recurring Monday slot has no per-day object to hang a flag
    /// on, and an object id wouldn't survive being read back on another
    /// launch anyway. Name plus time plus length is specific enough that two
    /// sessions on one day don't collide in practice.
    let skipKey: String
    /// Where this session sat on the plan, in minutes of the day, when it has
    /// moved: done at another time (`completed`), or overdue and not logged
    /// yet, so the day plan assumes it's still to come. Nil when it's where
    /// the plan put it.
    var rescheduledFrom: Int? = nil
    /// It was dragged there, rather than running late.
    var movedByHand = false
    /// What a watch measured, once one has recorded this session.
    var recorded: RecordedStats? = nil
    /// The calendar an imported session came from.
    var sourceName: String? = nil
    /// Agreed with a friend, so it doesn't move when the plan is pushed back.
    var withFriend = false
    /// Put there by the person's coach on Steady.
    var fromCoach = false
    /// `minutes` is a guess, and the row asks for the real one.
    var lengthUnknown = false
    /// A calendar's workout with changes of the person's own.
    var isEdited = false
    /// The day the calendar has since moved it to, when that isn't this one.
    var calendarHas: Date? = nil

    var timeString: String {
        let comps = DateComponents(hour: hour, minute: minute)
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "90 min · Hard · 7:00 AM"
    var subtitle: String {
        var parts = [lengthUnknown && !completed ? "Length not given" : "\(minutes) min", intensity.label]
        // A planned score isn't what a recorded workout scored.
        if let tss, tss > 0, recorded == nil { parts.append("\(Int(tss.rounded())) TSS") }
        parts.append(timeString)
        return parts.joined(separator: " · ")
    }

    init(_ entry: WorkoutScheduleEntry) {
        self.id = "sched-\(entry.persistentModelID.hashValue)"
        self.name = entry.name
        self.minutes = entry.minutes
        self.hour = entry.hour
        self.minute = entry.minute
        self.category = entry.category
        self.intensity = entry.intensity
        self.details = nil
        self.tss = nil
        self.distanceMiles = nil
        self.origin = .schedule
        self.completed = false
        self.skipKey = TrainingSession.skipKey(name: entry.name, hour: entry.hour,
                                               minute: entry.minute, minutes: entry.minutes)
    }

    /// Build one directly. Everything else about a session is derived, so
    /// this is the seam that lets the fueling and meal-plan math be tested
    /// without a store behind it.
    init(id: String,
         name: String,
         minutes: Int,
         hour: Int,
         minute: Int,
         category: WorkoutCategory,
         intensity: WorkoutIntensity,
         details: String? = nil,
         tss: Double? = nil,
         distanceMiles: Double? = nil,
         origin: Origin = .planned,
         completed: Bool = false,
         skipKey: String? = nil) {
        self.id = id
        self.skipKey = skipKey ?? TrainingSession.skipKey(name: name, hour: hour,
                                                          minute: minute, minutes: minutes)
        self.name = name
        self.minutes = minutes
        self.hour = hour
        self.minute = minute
        self.category = category
        self.intensity = intensity
        self.details = details
        self.tss = tss
        self.distanceMiles = distanceMiles
        self.origin = origin
        self.completed = completed
    }

    /// A workout that already happened, read back off the day's log.
    ///
    /// Someone who never opens a training plan still trains, and the day's
    /// fuel should bend around the session they actually did. This is what
    /// lets the meal plan work in weight-loss and general-health mode, where
    /// nothing is scheduled and the workout only exists after the fact.
    init(_ log: WorkoutLog) {
        self.id = "logged-\(log.persistentModelID.hashValue)"
        self.name = log.name
        self.minutes = log.minutes
        self.hour = log.minutesOfDay / 60
        self.minute = log.minutesOfDay % 60
        self.category = log.category
        self.intensity = log.intensity
        self.details = nil
        self.tss = nil
        self.distanceMiles = nil
        self.recorded = log.recorded
        self.origin = .logged
        self.completed = true
        self.skipKey = TrainingSession.skipKey(name: log.name,
                                               hour: log.minutesOfDay / 60,
                                               minute: log.minutesOfDay % 60,
                                               minutes: log.minutes)
    }

    init(_ planned: PlannedWorkout) {
        self.withFriend = planned.isFromFriend
        self.fromCoach = planned.isFromCoach
        self.lengthUnknown = planned.lengthUnknown
        if planned.editsData != nil, let edits = planned.edits {
            self.isEdited = true
            self.calendarHas = edits.movedThere ? edits.calendar.date : nil
        }
        self.id = "planned-\(planned.persistentModelID.hashValue)"
        self.name = planned.name
        self.minutes = planned.minutes
        self.hour = planned.hour
        self.minute = planned.minute
        self.category = planned.category
        self.intensity = planned.intensity
        self.details = planned.details
        self.tss = planned.tss
        self.distanceMiles = planned.distanceMiles
        self.origin = planned.isImported ? .trainingPeaks : .planned
        self.completed = planned.completedAt != nil
        self.sourceName = !planned.isImported ? planned.coachName
            : planned.source.hasPrefix("calendar:") ? String(planned.source.dropFirst("calendar:".count))
            : planned.source == "intervals" ? "Intervals.icu" : "TrainingPeaks"
        // An imported session already has a stable identifier of its own.
        self.skipKey = planned.externalID
            ?? TrainingSession.skipKey(name: planned.name, hour: planned.hour,
                                       minute: planned.minute, minutes: planned.minutes)
    }

    static func skipKey(name: String, hour: Int, minute: Int, minutes: Int) -> String {
        "\(name.lowercased())|\(hour):\(minute)|\(minutes)"
    }

    /// Already-finished work can't be un-done by skipping it — the calories
    /// were spent. Only what's still ahead can be called off.
    var canBeSkipped: Bool { origin != .logged }

    /// The same session, marked done.
    var asCompleted: TrainingSession {
        var copy = TrainingSession(id: id, name: name, minutes: minutes, hour: hour, minute: minute,
                                   category: category, intensity: intensity, details: details, tss: tss,
                                   distanceMiles: distanceMiles, origin: origin, completed: true,
                                   skipKey: skipKey)
        copy.rescheduledFrom = rescheduledFrom
        copy.sourceName = sourceName
        copy.withFriend = withFriend
        copy.fromCoach = fromCoach
        copy.movedByHand = movedByHand
        copy.recorded = recorded
        copy.lengthUnknown = lengthUnknown
        copy.isEdited = isEdited
        copy.calendarHas = calendarHas
        return copy
    }

    /// The same session at another start time, keeping its identity — id and
    /// skip key — so skipping, deleting, and checking off still find it.
    func moved(toMinutesOfDay start: Int, minutes newMinutes: Int? = nil,
               intensity newIntensity: WorkoutIntensity? = nil, completed done: Bool? = nil) -> TrainingSession {
        let original = hour * 60 + minute
        var copy = TrainingSession(id: id, name: name, minutes: newMinutes ?? minutes,
                                   hour: start / 60, minute: start % 60,
                                   category: category, intensity: newIntensity ?? intensity,
                                   details: details, tss: tss, distanceMiles: distanceMiles,
                                   origin: origin, completed: done ?? completed, skipKey: skipKey)
        let from = rescheduledFrom ?? original
        copy.rescheduledFrom = from == start ? nil : from
        copy.sourceName = sourceName
        copy.withFriend = withFriend
        copy.fromCoach = fromCoach
        copy.recorded = recorded
        copy.lengthUnknown = lengthUnknown && newMinutes == nil
        copy.isEdited = isEdited
        copy.calendarHas = calendarHas
        return copy
    }

    /// The planned session as it actually happened: the log's start time,
    /// length, and effort, so the day plan, the budget, and the fueling all
    /// work from the workout you did rather than the one on the calendar.
    func performed(as log: WorkoutLog) -> TrainingSession {
        var done = moved(toMinutesOfDay: log.minutesOfDay,
                         minutes: log.minutes > 0 ? log.minutes : minutes,
                         intensity: log.intensity,
                         completed: true)
        if let stats = log.recorded {
            done.recorded = stats
            // The planned training score, for the length actually done.
            if let tss, minutes > 0 { done.tss = tss * Double(done.minutes) / Double(minutes) }
        }
        return done
    }

    /// Pair the day's logged workouts with what was planned.
    ///
    /// The plan says 9:00; you went at 11:00 and logged it then. Without this
    /// the two never met: the plan kept the session at 9:00, and breakfast at
    /// 10:00 got filed as the recovery meal for a workout you hadn't done
    /// yet. Pairing goes from surest to loosest — the explicit link a
    /// check-off leaves, then the same name, then the same kind of training,
    /// nearest in time — and each planned session takes at most one log.
    /// Logs that match nothing are returned as extras: a bonus workout.
    static func reconciled(_ planned: [TrainingSession],
                           with logs: [WorkoutLog]) -> (sessions: [TrainingSession], unmatched: [WorkoutLog]) {
        var result = planned
        var open = Array(planned.indices)
        var pending = logs.sorted { $0.minutesOfDay < $1.minutesOfDay }

        func claim(_ match: (TrainingSession, WorkoutLog) -> Bool, nearest: Bool = false) {
            var stillPending: [WorkoutLog] = []
            for log in pending {
                let candidates = open.filter { match(planned[$0], log) }
                let pick = nearest
                    ? candidates.min { abs(planned[$0].hour * 60 + planned[$0].minute - log.minutesOfDay)
                                     < abs(planned[$1].hour * 60 + planned[$1].minute - log.minutesOfDay) }
                    : candidates.first
                if let i = pick {
                    result[i] = planned[i].performed(as: log)
                    open.removeAll { $0 == i }
                } else {
                    stillPending.append(log)
                }
            }
            pending = stillPending
        }

        func normalized(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        claim { session, log in log.scheduledKey == session.skipKey }
        claim { session, log in !normalized(log.name).isEmpty && normalized(log.name) == normalized(session.name) }
        claim({ session, log in
            guard log.scheduledKey == nil else { return false }
            // A watch records the dog walk too. It shouldn't tick off the
            // coach's long run just because both are cardio.
            if log.healthKitID != nil, session.origin == .trainingPeaks || session.fromCoach {
                return session.isAnswered(by: log.name, category: log.category, minutes: log.minutes)
            }
            return log.category == session.category
        }, nearest: true)
        return (result, pending)
    }
}

// MARK: - Recognising a recorded workout

/// The sport a workout's name says it is, when it says.
enum Sport: Hashable {
    case bike, run, swim, row, walk

    private static let stems: [(String, Sport)] = [
        ("bik", .bike), ("cycl", .bike), ("ride", .bike), ("riding", .bike),
        ("mtb", .bike), ("gravel", .bike),
        ("run", .run), ("jog", .run), ("marathon", .run), ("parkrun", .run), ("swim", .swim),
        ("rowing", .row), ("rower", .row),
        ("walk", .walk), ("hike", .walk), ("hiking", .walk)
    ]

    /// Matched on the start of each word, so "strides" isn't a ride. Anything
    /// after " · " is the recording app ("Walking · Runkeeper"), not the sport.
    static func named(in text: String) -> Set<Sport> {
        let name = text.components(separatedBy: " · ").first ?? text
        let words = name.lowercased().split { !$0.isLetter }
        return Set(words.flatMap { word in
            stems.filter { word.hasPrefix($0.0) }.map(\.1)
        })
    }
}

extension TrainingSession {
    /// Whether a workout a device recorded is plausibly this session: the
    /// same sport when both names say (the same kind of training when they
    /// don't), and at least half the planned length.
    func isAnswered(by name: String, category other: WorkoutCategory, minutes done: Int) -> Bool {
        guard done * 2 >= minutes else { return false }
        let mine = Sport.named(in: self.name), theirs = Sport.named(in: name)
        if !mine.isEmpty && !theirs.isEmpty { return !mine.isDisjoint(with: theirs) }
        // An unnamed cardio session could be most things, but not a walk.
        return other == category && theirs != [.walk]
    }
}
