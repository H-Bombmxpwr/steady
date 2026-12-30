import Foundation

// Changing a workout that came from a calendar, without the next sync
// changing it back.

/// Everything about a planned workout that can be changed.
struct WorkoutFacts: Codable, Equatable {
    enum Field: String, Codable, CaseIterable { case day, time, name, length, type, effort, notes }

    var date: Date
    var name: String
    var minutes: Int
    var hour: Int
    var minute: Int
    var category: WorkoutCategory
    var intensity: WorkoutIntensity
    var details: String?
    var tss: Double?
    var miles: Double?
    var lengthUnknown = false

    /// The fields where this differs from `other`.
    func changes(from other: WorkoutFacts) -> Set<Field> {
        var out: Set<Field> = []
        if date != other.date { out.insert(.day) }
        if (hour, minute) != (other.hour, other.minute) { out.insert(.time) }
        if name != other.name { out.insert(.name) }
        // Agreeing with a guess settles it.
        if minutes != other.minutes || (other.lengthUnknown && !lengthUnknown) { out.insert(.length) }
        if category != other.category { out.insert(.type) }
        if intensity != other.intensity { out.insert(.effort) }
        if (details ?? "") != (other.details ?? "") { out.insert(.notes) }
        return out
    }

    /// This, with some fields kept as they are in `other`.
    func keeping(_ fields: Set<Field>, of other: WorkoutFacts) -> WorkoutFacts {
        var out = self
        if fields.contains(.day) { out.date = other.date }
        if fields.contains(.time) { (out.hour, out.minute) = (other.hour, other.minute) }
        if fields.contains(.name) { out.name = other.name }
        if fields.contains(.length) {
            // Half the time is half the distance, unless the time was a guess.
            if minutes > 0, !lengthUnknown, let miles { out.miles = miles * Double(other.minutes) / Double(minutes) }
            (out.minutes, out.lengthUnknown) = (other.minutes, false)
        }
        if fields.contains(.type) { out.category = other.category }
        if fields.contains(.effort) { out.intensity = other.intensity }
        if fields.contains(.notes) { out.details = other.details }
        // A published score is for the workout as published.
        if fields.contains(.length) || fields.contains(.effort) { out.tss = nil }
        return out
    }
}

/// What the person changed on a calendar's workout, and the calendar's own
/// version of it, kept up to date underneath.
struct PlanEdits: Codable, Equatable {
    var mine: Set<WorkoutFacts.Field>
    var calendar: WorkoutFacts
    /// The calendar moved it too, after the person did.
    var movedThere = false
}

extension PlannedWorkout {
    var edits: PlanEdits? {
        get { editsData.flatMap { try? JSONDecoder().decode(PlanEdits.self, from: $0) } }
        set { editsData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var facts: WorkoutFacts {
        get {
            WorkoutFacts(date: date, name: name, minutes: minutes, hour: hour, minute: minute, category: category, intensity: intensity,
                         details: details, tss: tss, miles: distanceMiles, lengthUnknown: lengthUnknown)
        }
        set {
            // A different session now, so it earns its own workout.
            if name != newValue.name { workoutBuilt = false }
            date = Calendar.current.startOfDay(for: newValue.date)
            name = newValue.name
            minutes = newValue.minutes
            (hour, minute) = (newValue.hour, newValue.minute)
            category = newValue.category
            intensity = newValue.intensity
            details = newValue.details
            tss = newValue.tss
            distanceMiles = newValue.miles
            lengthUnknown = newValue.lengthUnknown
        }
    }

    /// The person's own change. On a calendar's workout, what differs from
    /// the calendar is theirs from now on.
    func change(to new: WorkoutFacts) {
        let before = facts
        guard isImported else {
            facts = before.keeping(new.changes(from: before), of: new)
            return
        }
        let calendar = edits?.calendar ?? before
        let mine = new.changes(from: calendar)
        facts = calendar.keeping(mine, of: new)
        edits = mine.isEmpty ? nil : PlanEdits(mine: mine, calendar: calendar)
    }

    /// The calendar's latest version: everything the person hasn't changed.
    /// True when something did.
    func sync(_ new: WorkoutFacts) -> Bool {
        let before = facts, had = edits
        guard var kept = had else {
            facts = new
            return new != before
        }
        if kept.calendar.date != new.date { kept.movedThere = kept.mine.contains(.day) }
        kept.calendar = new
        // The two may have come to agree.
        kept.mine.formIntersection(before.changes(from: new))
        if !kept.mine.contains(.day) { kept.movedThere = false }
        facts = new.keeping(kept.mine, of: before)
        edits = kept.mine.isEmpty ? nil : kept
        return facts != before || edits != had
    }
}

extension Plan {
    /// The stored workout behind a session on a date. A weekly one is written
    /// out for that date first, so only that date changes.
    func stored(_ session: TrainingSession, on date: Date) -> PlannedWorkout? {
        if session.origin == .schedule { writeOutWeekly(on: date) }
        return plannedWorkouts(on: date).first {
            session.origin == .schedule ? TrainingSession($0).skipKey == session.skipKey : TrainingSession($0).id == session.id
        }
    }

    /// Set by a friend or a coach, it's theirs to change.
    func canEdit(_ session: TrainingSession) -> Bool {
        !session.completed && !session.withFriend && !session.fromCoach && session.origin != .logged
    }

    /// Change one workout, on one date.
    @discardableResult
    func edit(_ session: TrainingSession, on date: Date, to new: WorkoutFacts) -> Bool {
        guard canEdit(session), let planned = stored(session, on: date) else { return false }
        let from = planned.date, to = Calendar.current.startOfDay(for: new.date)
        // Its time is in the workout now, not in a drag on that day.
        dayLog(on: date)?.setMovedTime(DayLog.moveKey(session: session.skipKey), to: nil)
        let others = twins(of: planned), changed = new.changes(from: planned.facts)
        if from != to { writeOutWeekly(on: to) }
        planned.change(to: new)
        // Their own names and notes stay, and only the change is copied.
        for twin in others { twin.change(to: twin.facts.keeping(changed, of: new)) }
        if from != to { keepEmptied(from) }
        return true
    }

    /// Take back every change, on the day the calendar has it.
    @discardableResult
    func useCalendarVersion(_ session: TrainingSession, on date: Date) -> Date? {
        guard let planned = stored(session, on: date), let to = planned.edits?.calendar.date else { return nil }
        let from = planned.date
        dayLog(on: date)?.setMovedTime(DayLog.moveKey(session: session.skipKey), to: nil)
        let all = [planned] + twins(of: planned)
        if from != to { writeOutWeekly(on: to) }
        for p in all {
            guard let calendar = p.edits?.calendar else { continue }
            p.facts = calendar
            p.edits = nil
        }
        if from != to { keepEmptied(from) }
        return to
    }

    /// With nothing dated left, the weekly schedule would fill the day again.
    func keepEmptied(_ date: Date) {
        if plannedWorkouts(on: date).allSatisfy(\.joinsDay), !scheduledWorkouts(on: date).isEmpty { addRest(on: date) }
    }

    /// The same workout from another connected calendar. It's hidden behind
    /// this one, and would come out if only this one changed.
    private func twins(of planned: PlannedWorkout) -> [PlannedWorkout] {
        guard planned.isImported else { return [] }
        return plannedWorkouts(on: planned.date).filter { $0 !== planned && Self.areTwins($0, planned) }
    }

    /// Moving a calendar's workout used to call it off and leave a copy, which
    /// no longer followed the calendar. Put each pair back together.
    @discardableResult
    func joinMovedCopies(now: Date = Date()) -> Int {
        let today = Calendar.current.startOfDay(for: now)
        var joined = 0
        for original in plannedWorkouts where original.isImported && original.edits == nil {
            guard let key = original.externalID, let day = dayLog(on: original.date), day.isWorkoutSkipped(key),
                  let copy = plannedWorkouts.first(where: {
                      $0.source == "manual" && $0.externalID == nil && $0.date >= today && $0.date != original.date && $0.completedAt == nil
                          && $0.name == original.name && $0.category == original.category && $0.createdAt > original.createdAt
                          && !(dayLog(on: $0.date)?.workouts.contains { $0.name == original.name } ?? false)
                  }) else { continue }
            let there = dayLog(on: copy.date), copyKey = TrainingSession(copy).skipKey
            let dragged = there?.movedTime(DayLog.moveKey(session: copyKey))
            let calledOff = there?.isWorkoutSkipped(copyKey) ?? false
            var new = original.facts
            new.date = copy.date
            new.hour = (dragged ?? copy.hour * 60 + copy.minute) / 60
            new.minute = (dragged ?? copy.minute) % 60
            there?.setMovedTime(DayLog.moveKey(session: copyKey), to: nil)
            there?.setWorkoutSkipped(copyKey, false)
            day.setWorkoutSkipped(key, false)
            let from = original.date
            plannedWorkouts.removeAll { $0 === copy }
            modelContext?.delete(copy)
            original.change(to: new)
            if calledOff { there?.setWorkoutSkipped(key, true) }
            keepEmptied(from)
            joined += 1
        }
        return joined
    }
}
