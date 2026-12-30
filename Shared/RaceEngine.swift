import Foundation

// Training for a race: how many weeks there are, what each one holds, and
// whether that's enough. Nothing here reads or writes the plan; `RacePlan.swift`
// does. The published guidance behind the numbers is in docs/race-training.md.

enum RaceDistance: String, Codable, CaseIterable, Identifiable {
    case fiveK = "5k", tenK = "10k", half, marathon

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fiveK: "5K"
        case .tenK: "10K"
        case .half: "Half marathon"
        case .marathon: "Marathon"
        }
    }

    var miles: Double {
        switch self {
        case .fiveK: 3.107
        case .tenK: 6.214
        case .half: 13.109
        case .marathon: 26.219
        }
    }

    /// Easing off, race week included.
    var taperWeeks: Int {
        switch self {
        case .fiveK, .tenK: 1
        case .half: 2
        case .marathon: 3
        }
    }

    /// The length of a usual plan, in weeks.
    var usualWeeks: Int {
        switch self {
        case .fiveK: 8
        case .tenK: 10
        case .half: 14
        case .marathon: 18
        }
    }

    /// The fewest weeks for someone new to running, whatever the sums allow.
    var weeksFromScratch: Int {
        switch self {
        case .fiveK: 8
        case .tenK: 12
        case .half: 21
        case .marathon: 28
        }
    }

    /// The long run to have done before the race.
    var readyMiles: Double {
        switch self {
        case .fiveK: 2.5
        case .tenK: 4.5
        case .half: 9
        case .marathon: 15
        }
    }

    /// The longest long run Steady writes, and how long it may take.
    var longRunCap: Double {
        switch self {
        case .fiveK: 5
        case .tenK: 8
        case .half: 12
        case .marathon: 20
        }
    }
    var longRunMinutes: Double { self == .marathon ? 180 : 150 }

    /// Where the weeks stop growing, for someone who wants to finish.
    var weeklyCap: Double {
        switch self {
        case .fiveK: 15
        case .tenK: 20
        case .half: 28
        case .marathon: 40
        }
    }
}

enum RacePhase: String, Codable {
    case base, build, peak, taper

    var label: String {
        switch self {
        case .base: "Base"
        case .build: "Build"
        case .peak: "Peak"
        case .taper: "Taper"
        }
    }

    var line: String {
        switch self {
        case .base: "Easy running, a little more each week."
        case .build: "Longer runs, and some faster ones."
        case .peak: "Your biggest weeks. Eat and sleep for them."
        case .taper: "Less running, so you start the race rested."
        }
    }
}

/// The race, and where the person is starting from. Kept on the plan as JSON.
struct RaceGoal: Codable, Equatable {
    var distance: RaceDistance = .fiveK
    /// The day and the start time.
    var date: Date
    /// Nil to finish.
    var goalSeconds: Int?
    var daysPerWeek = 4
    /// 1 is Sunday.
    var longRunDay = 7
    /// Running now: miles in a usual week, and the longest lately.
    var weeklyMiles = 0.0
    var longestMiles = 0.0
    /// Minutes a mile on easy days, when recorded runs say.
    var easyPace: Double?
    /// The plan is worked out from here on.
    var start: Date
    /// When runs are put on the plan, in minutes of the day.
    var runMinutes = 7 * 60
    /// Off when the runs come from a calendar or a coach.
    var writesRuns = true
    /// Weeks finished before the plan was last worked out again.
    var past: [RacePastWeek] = []
    /// Weekly sessions written out beside a run, or moved for one, as
    /// `RaceEngine.fingerprint` had them.
    var broughtAlong: [String] = []

    var day: Date { Calendar.current.startOfDay(for: date) }
    /// Where on the way from run/walk to running they are, once under way.
    var runWalkStep: Int?
    /// Run/walk to begin with.
    var isNewRunner: Bool { runWalkStep != nil || longestMiles < 3 }
    var title: String { distance.label }
}

struct RacePastWeek: Codable, Equatable {
    var start: Date
    var phase: RacePhase
    var miles: Double
}

struct RaceRun: Equatable {
    enum Kind: String { case easy, long, tempo, intervals, pace, race }
    var kind: Kind
    var date: Date
    var name: String
    var minutes: Int
    var miles: Double
    var intensity: WorkoutIntensity
    var details: String
    var isHard: Bool { kind == .tempo || kind == .intervals || kind == .pace }
}

struct RaceWeek: Identifiable, Equatable {
    /// Seven days, the last week's ending on race day.
    var start: Date
    var end: Date
    var phase: RacePhase
    /// About every fourth, to recover.
    var isEasier = false
    /// Without the race itself.
    var miles: Double
    var longMiles: Double
    var runs: [RaceRun] = []

    var id: Date { start }
    func contains(_ day: Date) -> Bool { day >= start && day <= end }
}

enum RaceEngine {
    struct Load: Equatable {
        var phase: RacePhase
        var miles: Double
        var long: Double
        var isEasier = false
    }

    // MARK: Pace

    /// Minutes a mile on an easy day: recorded, or guessed from the goal.
    static func easyPace(_ goal: RaceGoal) -> Double {
        if let pace = goal.easyPace, (5...20).contains(pace) { return pace }
        // Easy running is a good quarter slower than 10K pace. Riegel's
        // formula puts the goal on that distance.
        if let seconds = goal.goalSeconds {
            let tenK = Double(seconds) / 60 * pow(RaceDistance.tenK.miles / goal.distance.miles, 1.06) / RaceDistance.tenK.miles
            return min(16, max(6, tenK * 1.28))
        }
        return goal.isNewRunner ? 13.5 : 11
    }

    /// How long the race is likely to take, in minutes.
    static func raceMinutes(_ goal: RaceGoal) -> Double {
        if let seconds = goal.goalSeconds { return Double(seconds) / 60 }
        let share = switch goal.distance { case .fiveK: 0.9; case .tenK: 0.93; case .half: 0.97; case .marathon: 1.03 }
        return easyPace(goal) * goal.distance.miles * share
    }

    // MARK: Size of each week

    static func longCap(_ goal: RaceGoal) -> Double {
        let cap = min(goal.distance.longRunCap, goal.distance.longRunMinutes / easyPace(goal))
        // Someone running more than the race asks for keeps their long run.
        return max(cap, min(goal.longestMiles, goal.weeklyMiles * 0.3))
    }

    private static func longShare(_ days: Int) -> Double {
        switch days { case ...3: 0.55; case 4: 0.5; case 5: 0.45; default: 0.4 }
    }

    /// About a tenth a week. A tenth of very little is nothing, so small
    /// weeks grow by a mile and a half, and never by more than a quarter.
    static func grown(_ week: Double) -> Double { week + max(week * 0.1, min(1.5, week * 0.25)) }
    /// A tenth past the longest lately, or half a mile while that's more.
    static func grownLong(_ long: Double) -> Double { long + max(long * 0.1, 0.5) }

    /// Each week's size, for a plan this many weeks long.
    static func loads(_ goal: RaceGoal, weeks: Int) -> [Load] {
        let weeks = max(1, weeks)
        let taper = weeks >= 8 ? goal.distance.taperWeeks : min(goal.distance.taperWeeks, max(1, weeks / 3))
        let before = weeks - taper
        let peak = before >= 8 ? 3 : before >= 5 ? 2 : before >= 3 ? 1 : 0
        let base = (before - peak + 1) / 2

        let share = longShare(goal.daysPerWeek)
        var miles = max(goal.weeklyMiles, Double(goal.daysPerWeek) * 1.5)
        let cap = max(miles, goal.distance.weeklyCap * (goal.goalSeconds == nil ? 1 : 1.25))
        let longest = longCap(goal)
        var long = min(max(goal.longestMiles, 1.5), miles * share, longest)

        var out: [Load] = []
        for i in 0..<before {
            let phase: RacePhase = i < base ? .base : i < before - peak ? .build : .peak
            // Counted back from the taper, so it's never the last big week.
            if i > 0, (before - 1 - i) % 4 == 3 {
                out.append(Load(phase: phase, miles: miles * 0.75, long: long * 0.75, isEasier: true))
                continue
            }
            if i > 0 {
                miles = min(cap, grown(miles))
                long = max(long, min(longest, grownLong(long), miles * share))
            }
            out.append(Load(phase: phase, miles: miles, long: long))
        }
        for left in stride(from: taper, through: 1, by: -1) {
            let (week, run) = switch left { case 1: (taper == 1 ? 0.5 : 0.4, 0.0); case 2: (0.55, taper == 3 ? 0.4 : 0.6); default: (0.7, 0.6) }
            out.append(Load(phase: .taper, miles: miles * week, long: long * run))
        }
        return out
    }

    // MARK: Is there time?

    enum Fit: Int, Comparable {
        case tooSoon, tight, ready
        static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue }
    }

    static func fit(_ goal: RaceGoal, weeks: Int) -> Fit {
        let reach = max(goal.longestMiles, loads(goal, weeks: weeks).map(\.long).max() ?? 0)
        let ready = min(goal.distance.readyMiles, longCap(goal))
        let fewest = goal.longestMiles < 3 && goal.runWalkStep == nil ? goal.distance.weeksFromScratch : 0
        if reach >= ready - 0.01, weeks >= fewest { return .ready }
        return reach >= ready * 0.75 && weeks * 4 >= fewest * 3 ? .tight : .tooSoon
    }

    /// Whole weeks from a day to the race, race day included.
    static func weeks(from day: Date, to goal: RaceGoal) -> Int {
        max(0, Calendar.current.startOfDay(for: day).days(to: goal.day) + 1) / 7
    }

    static func weeksNeeded(_ goal: RaceGoal) -> Int {
        (1...52).first { fit(goal, weeks: $0) == .ready } ?? 52
    }

    struct Check: Equatable {
        var fit: Fit
        /// The longest race there is time for, when this one is too close.
        var instead: RaceDistance?
        /// The first day there's time for this one.
        var from: Date?
        var longest: Double
    }

    static func check(_ goal: RaceGoal, now: Date = Date()) -> Check {
        let have = weeks(from: now, to: goal)
        let fit = fit(goal, weeks: have)
        let longest = max(goal.longestMiles, loads(goal, weeks: have).map(\.long).max() ?? 0)
        guard fit < .ready else { return Check(fit: fit, longest: longest) }
        let shorter = RaceDistance.allCases.reversed().filter { $0.miles < goal.distance.miles }.first {
            var other = goal
            other.distance = $0
            other.goalSeconds = nil
            return self.fit(other, weeks: have) == .ready
        }
        let from = Calendar.current.date(byAdding: .day, value: weeksNeeded(goal) * 7 - 1, to: Calendar.current.startOfDay(for: now))
        return Check(fit: fit, instead: shorter, from: from, longest: longest)
    }

    // MARK: The weeks

    /// From `goal.start` to the race. A race a long way off has nothing to
    /// follow yet, so the first of these can be later than the start.
    static func weeks(_ goal: RaceGoal) -> [RaceWeek] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: goal.start)
        let days = start.days(to: goal.day)
        guard days >= 0 else { return [] }
        let longest = max(goal.distance.usualWeeks, min(40, weeksNeeded(goal) + 1))
        let count = min(days / 7 + 1, longest)
        let loads = loads(goal, weeks: count)
        return loads.enumerated().compactMap { i, load in
            guard let end = cal.date(byAdding: .day, value: -7 * (count - 1 - i), to: goal.day),
                  let first = cal.date(byAdding: .day, value: -6, to: end) else { return nil }
            var week = RaceWeek(start: first, end: end, phase: load.phase, isEasier: load.isEasier, miles: load.miles, longMiles: load.long)
            week.runs = runs(goal, week: week, index: i, count: count).filter { $0.date >= start }
            if first >= start { week.miles = week.runs.filter { $0.kind != .race }.reduce(0) { $0 + $1.miles } }
            return week
        }
    }

    /// Days after the long run. Never the day before it, so legs are fresh.
    private static func pattern(_ days: Int) -> [Int] {
        switch days {
        case ...3: [0, 3, 5]
        case 4: [0, 2, 3, 5]
        case 5: [0, 2, 3, 4, 5]
        default: [0, 1, 2, 3, 4, 5]
        }
    }

    private static func runs(_ goal: RaceGoal, week: RaceWeek, index: Int, count: Int) -> [RaceRun] {
        let cal = Calendar.current
        let dates = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week.start) }
        func after(_ date: Date) -> Int { (cal.component(.weekday, from: date) - goal.longRunDay + 7) % 7 }
        let slots = pattern(goal.daysPerWeek)
        let pace = easyPace(goal)
        let isRaceWeek = index == count - 1
        // The two days before a race are for rest.
        let open = dates.filter { slots.contains(after($0)) && (!isRaceWeek || $0.days(to: goal.day) >= 3) }

        var out: [RaceRun] = []
        var left = week.miles, others = open
        if !isRaceWeek, let day = open.first(where: { after($0) == 0 }) {
            out.append(long(goal, on: day, miles: week.longMiles, pace: pace, index: index))
            left -= week.longMiles
            others.removeAll { $0 == day }
        }
        guard !others.isEmpty else { return out + (isRaceWeek ? [race(goal)] : []) }

        let longest = isRaceWeek ? 45 : min(90, max(30, (week.longMiles > 0 ? week.longMiles : left) * pace))
        // A hard run takes 35 minutes or more; the easy ones share what's left,
        // so the week stays its size. Too small a week has none.
        let time = left * pace, share = time / Double(others.count)
        let hard = share < 28 ? [] : hardDays(goal, week: week, index: index, isRaceWeek: isRaceWeek, open: others, after: after)
        let hardMinutes = min(isRaceWeek ? 45 : 75, max(35, share))
        let easyDays = Double(max(1, others.count - hard.count))
        let minutes = min(longest, max(20, (time - hardMinutes * Double(hard.count)) / easyDays))
        for day in others {
            if let n = hard.firstIndex(of: day) {
                out.append(quality(goal, on: day, minutes: hardMinutes, pace: pace, phase: week.phase, index: index + n, isRaceWeek: isRaceWeek))
            } else {
                out.append(easy(goal, on: day, minutes: minutes, pace: pace, index: index,
                                strides: goal.goalSeconds != nil && week.phase == .base && after(day) == 3))
            }
        }
        if isRaceWeek { out.append(race(goal)) }
        return out.sorted { $0.date < $1.date }
    }

    private static func hardDays(_ goal: RaceGoal, week: RaceWeek, index: Int, isRaceWeek: Bool, open: [Date], after: (Date) -> Int) -> [Date] {
        guard week.phase != .base, !week.isEasier, runWalk(goal, index: index) == nil else { return [] }
        if isRaceWeek { return open.filter { (3...5).contains($0.days(to: goal.day)) }.prefix(1).map { $0 } }
        let two = goal.daysPerWeek >= 5 && goal.goalSeconds != nil && week.miles >= 25 && week.phase != .taper
        return open.filter { (two ? [2, 4] : [3]).contains(after($0)) }
    }

    // MARK: One run

    /// Minutes of each, for someone building up to running all the way. Nil
    /// once they are.
    static func runWalk(_ goal: RaceGoal, index: Int, isLong: Bool = false) -> (run: Int, walk: Int)? {
        guard goal.isNewRunner else { return nil }
        let steps = [(1, 2), (2, 2), (3, 2), (4, 1), (5, 1), (8, 1)]
        let at = runWalkStep(goal, index: index)
        // Walk breaks stay on the long run, which is the one that's new.
        return at < steps.count ? steps[at] : isLong ? steps.last : nil
    }

    static func runWalkStep(_ goal: RaceGoal, index: Int) -> Int {
        index + (goal.runWalkStep ?? (goal.longestMiles < 1 ? 0 : goal.longestMiles < 2 ? 2 : 3))
    }

    private static func rounded(_ minutes: Double) -> Int { max(20, Int((minutes / 5).rounded()) * 5) }
    private static func tidy(_ miles: Double) -> Double { (miles * 10).rounded() / 10 }

    private static func easy(_ goal: RaceGoal, on day: Date, minutes: Double, pace: Double, index: Int, strides: Bool) -> RaceRun {
        let m = rounded(minutes)
        if let mix = runWalk(goal, index: index) {
            return RaceRun(kind: .easy, date: day, name: "Easy Run/Walk", minutes: m, miles: tidy(Double(m) / pace), intensity: .easy,
                           details: "\(mix.run) min run / \(mix.walk) min walk for \(m) min.\nSlow enough to talk the whole way.")
        }
        if strides, m >= 30 {
            return RaceRun(kind: .easy, date: day, name: "Easy Run with Strides", minutes: m, miles: tidy(Double(m) / pace), intensity: .easy,
                           details: "- \(m - 8)m easy\n\n4x\n- 20s quick and relaxed\n- 100s easy jog")
        }
        return RaceRun(kind: .easy, date: day, name: "Easy Run", minutes: m, miles: tidy(Double(m) / pace), intensity: .easy,
                       details: "Slow enough to talk the whole way.")
    }

    private static func long(_ goal: RaceGoal, on day: Date, miles: Double, pace: Double, index: Int) -> RaceRun {
        let m = rounded(miles * pace)
        let practice = m >= 75 && raceMinutes(goal) >= 75
            ? "\nPractice for race day: the breakfast you'll have, and \(RaceFood.perHourText(raceMinutes(goal))) of carbs an hour." : ""
        if let mix = runWalk(goal, index: index, isLong: true) {
            return RaceRun(kind: .long, date: day, name: "Long Run/Walk", minutes: m, miles: tidy(miles), intensity: .easy,
                           details: "\(mix.run) min run / \(mix.walk) min walk for \(m) min.\nEasy. The time on your feet is the point." + practice)
        }
        return RaceRun(kind: .long, date: day, name: "Long Run", minutes: m, miles: tidy(miles), intensity: m >= 100 ? .moderate : .easy,
                       details: "Easy. The time on your feet is the point." + practice)
    }

    private static func quality(_ goal: RaceGoal, on day: Date, minutes: Double, pace: Double, phase: RacePhase, index: Int, isRaceWeek: Bool) -> RaceRun {
        let m = min(75, max(35, rounded(minutes)))
        let short = goal.distance == .fiveK || goal.distance == .tenK
        let kind: RaceRun.Kind = phase == .build ? (short && goal.goalSeconds != nil && index % 2 == 0 ? .intervals : .tempo) : .pace
        // Work and rest, in minutes, and the most rounds of it.
        let (work, rest, most) = switch kind {
        case .intervals: (3, 2, 6)
        case .pace: isRaceWeek ? (3, 2, 3) : short ? (5, 2, 4) : (10, 2, 4)
        default: (10, 3, 3)
        }
        let rounds = max(1, min(most, (m - 20) / (work + rest)))
        let warm = m - 10 - rounds * (work + rest)
        let (name, effort) = switch kind {
        case .intervals: ("Interval Run", "hard, a few words at a time")
        case .pace: ("Race-Pace Run", goal.goalSeconds == nil ? "the effort you'll race at" : "goal pace")
        default: ("Tempo Run", "comfortably hard, short sentences")
        }
        return RaceRun(kind: kind, date: day, name: name, minutes: m, miles: tidy(Double(m) / pace),
                       intensity: goal.goalSeconds == nil || kind == .pace && isRaceWeek ? .moderate : .hard,
                       details: "- \(warm)m easy\n\n\(rounds)x\n- \(work)m \(effort)\n- \(rest)m easy jog\n\n- 10m easy")
    }

    static func raceName(_ distance: RaceDistance) -> String {
        "Race Day: " + (distance == .fiveK || distance == .tenK ? distance.label + " Run" : distance.label)
    }

    private static func race(_ goal: RaceGoal) -> RaceRun {
        RaceRun(kind: .race, date: goal.day, name: raceName(goal.distance), minutes: max(15, Int(raceMinutes(goal).rounded())),
                miles: goal.distance.miles, intensity: .hard, details: "Start slower than feels right.")
    }

    // MARK: Knowing its own

    /// A session's content, the same in every launch. One that no longer
    /// matches has been moved or edited, and belongs to the person.
    static func fingerprint(date: Date, name: String, minutes: Int, hour: Int, minute: Int, category: WorkoutCategory,
                      intensity: WorkoutIntensity, details: String?, miles: Double?) -> String {
        let text = [name, "\(minutes)", "\(hour):\(minute)", category.rawValue, intensity.rawValue, details ?? "",
                    miles.map { "\(Int(($0 * 1000).rounded()))" } ?? ""].joined(separator: "|")
        let hash = text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return mark(date) + String(hash, radix: 36)
    }

    /// How the name of anything written for a day starts, wherever it is now.
    static func mark(_ date: Date) -> String { "race-\(DayKey.string(date))-" }
}
