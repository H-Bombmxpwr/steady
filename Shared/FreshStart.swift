import Foundation

/// The goals a budget is worked out from, apart from the plan they're on, so
/// a set can be tried before it's used.
struct PlanGoals: Equatable {
    var pace: Double
    var protein: Int
    var budget: Int?
    /// nil is the latest weigh-in.
    var weight: Double? = nil
}

extension PlanGoals {
    init(_ plan: Plan) { self.init(pace: plan.paceLbsPerWeek, protein: plan.proteinTargetGrams, budget: plan.calorieBudgetOverride) }
}

/// Something to be ready for: a wedding, a trip, a race.
struct PlanEvent: Codable, Equatable {
    var name: String
    /// The start of its day.
    var date: Date

    /// "12 weeks to Wedding", or nil once it's over.
    func countdown(from today: Date = Date()) -> String? {
        switch today.days(to: date) {
        case ..<0: nil
        case 0: "\(name) is today"
        case 1: "\(name) is tomorrow"
        case let days where days < 21: "\(days) days to \(name)"
        case let days: "\(days / 7) weeks to \(name)"
        }
    }
}

/// Starting over from a day: a new day one, and new goals if they're wanted.
/// What's been logged isn't touched.
struct FreshStart: Codable, Equatable {
    /// The start of its day.
    var date: Date
    /// nil is the weigh-in nearest that day.
    var startingWeight: Double? = nil
    /// Typed in, not taken from the log, so it's worth logging.
    var isWeighIn = false
    var goalWeight: Double? = nil
    var pace: Double? = nil
    var protein: Int? = nil
    /// Let go of a calorie budget typed in by hand, which would win over the pace.
    var clearsBudget = false
    /// Count the streak from here, rather than keep it going.
    var resetsStreak: Bool
    var event: PlanEvent? = nil

    /// What the plan's goals would be with this.
    func goals(for plan: Plan, profile: UserProfile) -> PlanGoals {
        PlanGoals(pace: plan.takesPace(profile) ? pace ?? plan.paceLbsPerWeek : plan.paceLbsPerWeek,
                  protein: protein ?? plan.proteinTargetGrams,
                  budget: clearsBudget ? nil : plan.calorieBudgetOverride,
                  // Only if it would be the latest.
                  weight: isWeighIn && !plan.days.contains { $0.weight != nil && $0.date >= date } ? startingWeight : nil)
    }
}

/// What starting over leaves behind.
struct StartHistory: Codable, Equatable {
    /// Set up, for a day that hasn't come.
    var next: FreshStart? = nil
    /// Has started over at least once.
    var restarted = false
    /// The streak doesn't reach back past this.
    var streakSince: Date? = nil
    /// The most lost in an earlier go, in pounds, so its badges stay earned.
    var mostLost: Double? = nil
    var event: PlanEvent? = nil
}

extension Plan {
    var startHistory: StartHistory {
        get { startHistoryData.flatMap { try? JSONDecoder().decode(StartHistory.self, from: $0) } ?? StartHistory() }
        set { startHistoryData = newValue == StartHistory() ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// Whether a goal weight and a pace change anything in this mode.
    func takesPace(_ profile: UserProfile) -> Bool {
        profile.mode.tracksGoalWeight || (profile.mode == .athlete && !eatAtMaintenance)
    }

    /// The first day Steady brings things in for. Starting over moves day one,
    /// not this.
    var importStart: Date { min(startDate, Calendar.current.startOfDay(for: createdAt)) }

    /// The last weigh-in by a day, or else the first one after it.
    func weight(around date: Date) -> Double {
        let weighed = days.filter { $0.weight != nil }.sorted { $0.date < $1.date }
        return (weighed.last { $0.date <= date } ?? weighed.first)?.weight ?? startingWeight
    }

    /// Start over: now, or when its day comes.
    func startOver(_ start: FreshStart, profile: UserProfile, now: Date = Date()) {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        var start = start
        start.date = cal.startOfDay(for: start.date)
        var history = startHistory
        guard start.date <= today else {
            history.next = start
            startHistory = history
            return
        }

        history.next = nil
        history.mostLost = max(history.mostLost ?? 0, startingWeight - CalorieEngine.progressWeight(plan: self))
        history.restarted = true
        history.event = start.event
        if start.resetsStreak { history.streakSince = start.date }

        // Days before it keep the goals they had. Finished days since take the
        // new ones, when they're different.
        let before = PlanGoals(self), after = start.goals(for: self, profile: profile)
        startHistory = history
        let changes = before.pace != after.pace || before.protein != after.protein || before.budget != after.budget
        keepPastTargets(profile: profile, now: now, before: changes ? start.date : nil)
        startingWeight = start.startingWeight ?? weight(around: start.date)
        if start.isWeighIn, let weight = start.startingWeight { logStart(weight, on: start.date) }
        startDate = start.date
        if let goal = start.goalWeight { goalWeight = goal }
        paceLbsPerWeek = after.pace
        proteinTargetGrams = after.protein
        calorieBudgetOverride = after.budget
        if changes {
            for day in days where day.date >= start.date && day.date < today { day.targetsData = nil }
            keepPastTargets(profile: profile, now: now)
        }
    }

    /// A weigh-in that's already there wins.
    private func logStart(_ weight: Double, on date: Date) {
        if let day = dayLog(on: date) {
            if day.weight == nil { day.weight = weight }
        } else {
            let day = DayLog(date: date)
            day.weight = weight
            days.append(day)
        }
    }

    /// Start the one that was set up, once its day is here.
    func beginNextStart(profile: UserProfile, now: Date = Date()) {
        guard let next = startHistory.next, next.date <= now else { return }
        startOver(next, profile: profile, now: now)
    }

    func cancelNextStart() {
        var history = startHistory
        history.next = nil
        startHistory = history
    }
}

/// The offer on the dashboard around New Year.
enum NewYearStart {
    static let dismissedKey = "newYear.dismissed"

    /// The year being offered, from December 26 to January 15.
    static func year(on date: Date, calendar: Calendar = .current) -> Int? {
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = d.year, let month = d.month, let day = d.day else { return nil }
        if month == 12, day >= 26 { return year + 1 }
        return month == 1 && day <= 15 ? year : nil
    }

    static func firstDay(of year: Int, calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? Date()
    }

    /// nil when it isn't the season, they've said no this year, they've
    /// already set it up, or they've only just started.
    static func offer(plan: Plan, dismissed: Int, now: Date = Date()) -> Int? {
        guard let year = year(on: now), dismissed != year, plan.startHistory.next == nil else { return nil }
        let today = Calendar.current.startOfDay(for: now)
        let season = Calendar.current.date(from: DateComponents(year: year - 1, month: 12, day: 26)) ?? today
        guard plan.startDate < season, plan.startDate.days(to: today) >= 14 else { return nil }
        return year
    }
}
