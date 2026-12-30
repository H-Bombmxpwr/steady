import Foundation

// Eating for a race: the days before, the morning, and on the course. Numbers
// from the 2016 joint position paper of the Academy of Nutrition and Dietetics,
// Dietitians of Canada, and ACSM; see docs/race-training.md.

/// What a race asks of one day's targets.
struct RaceNeeds: Equatable {
    /// A pace is set aside, not changed.
    var noDeficit = false
    /// At least this much carbohydrate, in grams per kilogram.
    var carbsPerKg: Double?
}

enum RaceFood {
    /// Races over 90 minutes run the stores down; shorter ones don't.
    static func loads(_ goal: RaceGoal) -> Bool { RaceEngine.raceMinutes(goal) > 90 }

    static func needs(_ goal: RaceGoal, weeks: [RaceWeek], on date: Date) -> RaceNeeds? {
        let phase = weeks.first { $0.contains(Calendar.current.startOfDay(for: date)) }?.phase
        let left = Calendar.current.startOfDay(for: date).days(to: goal.day)
        guard left >= 0 else { return nil }
        guard phase == .peak || phase == .taper || left <= 2 else { return nil }
        // 10–12 g/kg a day for 36–48 hours. The low end is hard enough to eat.
        let carbs: Double? = !loads(goal) ? nil : left == 0 ? 7 : left <= 2 ? 10 : nil
        return RaceNeeds(noDeficit: true, carbsPerKg: carbs)
    }

    /// Grams an hour while racing.
    static func perHour(_ minutes: Double) -> ClosedRange<Int>? {
        switch minutes {
        case ..<75: nil
        case ...150: 30...60
        default: 60...90
        }
    }

    static func perHourText(_ minutes: Double) -> String {
        perHour(minutes).map { "\($0.lowerBound)–\($0.upperBound) g" } ?? "a few grams"
    }

    struct Line: Identifiable, Equatable {
        var when: String
        var what: String
        var id: String { when }
    }

    /// The whole plan, from two days out to the finish.
    static func plan(_ goal: RaceGoal, weightLbs: Double) -> [Line] {
        let kg = max(30, weightLbs * 0.45359237), minutes = RaceEngine.raceMinutes(goal)
        func grams(_ perKg: Double) -> Int { Int((perKg * kg / 5).rounded()) * 5 }
        var out: [Line] = []
        if loads(goal) {
            out.append(Line(when: "Two days before", what: "\(grams(10))–\(grams(12)) g of carbs a day: rice, pasta, bread, potatoes, juice. Go easy on fiber and fat."))
        } else {
            out.append(Line(when: "The day before", what: "Eat as usual. A race this short doesn't need carb loading."))
        }
        // The paper gives one to four grams per kilogram, one to four hours before.
        let perKg = loads(goal) ? 1.5 : 1.0
        let at = goal.date.addingTimeInterval(-2 * 3600).formatted(date: .omitted, time: .shortened)
        out.append(Line(when: "Race morning, \(at)", what: "A breakfast you know, with about \(grams(perKg)) g of carbs and little fat or fiber."))
        if let range = perHour(minutes) {
            let more = range.upperBound > 60 ? " Go past 60 only if you've practiced it, with a mix of glucose and fructose." : ""
            out.append(Line(when: "During", what: "\(range.lowerBound)–\(range.upperBound) g of carbs an hour. A gel is about 25 g." + more + " Drink to thirst, or to your sweat test."))
        } else {
            out.append(Line(when: "During", what: minutes < 45 ? "Nothing but water if you want it." : "Water, and a few sips of sports drink if it helps."))
        }
        out.append(Line(when: "After", what: "A meal with carbs and protein within an hour or two."))
        return out
    }
}
