import Foundation

/// Turns a day's worth of targets into a day's worth of *meals*.
///
/// A daily calorie number is a summary, not a plan. It tells you nothing
/// about the two things that actually decide whether the day works: how much
/// to eat at each sitting, and where the training sits among them. Eating
/// 3,200 calories is a different problem when 90 minutes of intervals starts
/// at seven than when it starts at seven in the evening, and the daily number
/// is identical in both cases.
///
/// So this walks the clock. It lays the day's meals and sessions out in the
/// order they happen, carves the workout-adjacent fuel out first because
/// that's the part with a deadline attached, spreads protein evenly because
/// that's how protein works, and lets carbs and fat fill in around them. What
/// comes out is a list of targets with times on them.
///
/// Three things bend the shape, and they're the ones that come up in real
/// days rather than in theory:
///
/// - **A late start.** Slots before you woke up aren't meals you skipped;
///   they're meals that were never going to happen. They come out and the
///   rest of the day absorbs them.
/// - **A meal you're planning around.** A dinner out doesn't mean the day is
///   blown, it means the other meals should be smaller. Marking it says so.
/// - **What you already ate.** On today, any meal that has passed and has
///   food logged against it is locked to what actually went in, and
///   everything still ahead is re-planned around that. This is what makes
///   "I skipped lunch, reallocate" a real answer rather than a shrug — and
///   it works the same when you ate double, just in the other direction.
///
/// When the leftovers genuinely can't fit in what's left of the day, it says
/// so instead of printing a 2,400-calorie dinner and pretending.
enum MealPlanEngine {

    // MARK: - Shape of the output

    /// Why this meal looks the way it does. One per meal, priority-ordered —
    /// a pre-session breakfast that's also the day's big meal reads as
    /// pre-session, because that's the constraint with a clock on it.
    enum MealRole: String {
        case preWorkout
        case recovery
        case normal

        var badge: String? {
            switch self {
            case .preWorkout: return "PRE"
            case .recovery: return "RECOVERY"
            case .normal: return nil
            }
        }
    }

    /// One meal, with a time and a number.
    struct MealTarget: Identifiable, Equatable {
        let id: String
        let meal: Meal
        let label: String
        let minutesOfDay: Int
        let role: MealRole
        let isBig: Bool
        let isIronFocus: Bool
        let skipped: Bool
        /// True when the engine invented this slot to carry workout fuel that
        /// no scheduled meal was close enough to handle.
        let isSynthetic: Bool
        /// True when this meal is in the past and locked to what was eaten.
        let isLocked: Bool
        /// Minutes-of-day this meal sits at on the schedule, when training
        /// moved it somewhere else today.
        let movedFrom: Int?
        /// Someone dragged it there, rather than training moving it.
        var movedByHand = false

        let calories: Int
        let carbGrams: Int
        let proteinGrams: Int
        let fatGrams: Int

        /// What's actually been logged against this meal so far.
        let eatenCalories: Int
        let eatenProtein: Int

        /// The one-line reason this meal is sized and timed the way it is.
        let why: String
        /// Extra context worth a second line — the iron note, a fat caution.
        let notes: [String]

        var timeString: String {
            let comps = DateComponents(hour: minutesOfDay / 60, minute: minutesOfDay % 60)
            let date = Calendar.current.date(from: comps) ?? Date()
            return date.formatted(date: .omitted, time: .shortened)
        }

        /// The phrasing the whole feature is built around. Targets are aims,
        /// not quotas, and saying so is the difference between a plan someone
        /// uses and a number someone fails.
        var aim: String {
            if skipped { return "Skipped — spread across the rest of the day" }
            return "Aim to eat about \(calories) cal"
        }

        var macroLine: String {
            "\(carbGrams) g carbs · \(proteinGrams) g protein · \(fatGrams) g fat"
        }

        /// Progress against the aim, 0…1+, for the row's bar.
        var progress: Double {
            guard calories > 0 else { return 0 }
            return Double(eatenCalories) / Double(calories)
        }

        var hasLoggedFood: Bool { eatenCalories > 0 }

        /// "Moved up from 12:30 PM" — said out loud, because a meal that
        /// silently isn't where the schedule says it is looks like a bug.
        var movedNote: String? {
            guard let movedFrom else { return nil }
            let comps = DateComponents(hour: movedFrom / 60, minute: movedFrom % 60)
            let date = Calendar.current.date(from: comps) ?? Date()
            let was = date.formatted(date: .omitted, time: .shortened)
            if movedByHand && !isLocked { return "Moved from \(was)." }
            if isLocked { return "Planned for \(was) — this is when you ate." }
            if role == .recovery && movedFrom > minutesOfDay {
                return "Moved up from \(was) to land in the window after you train."
            }
            return movedFrom > minutesOfDay
                ? "Moved up from \(was) so it's cleared before you train."
                : "Pushed back from \(was) — the day shifted around it."
        }
    }

    /// A session on the timeline, with its fueling already worked out.
    struct SessionBlock: Identifiable, Equatable {
        let id: String
        let session: TrainingSession
        let fuel: FuelingPlan
        /// Called off for today. Still drawn — there has to be something to
        /// tap to put it back — but it fuels nothing and costs nothing.
        var isSkipped = false

        static func == (lhs: SessionBlock, rhs: SessionBlock) -> Bool {
            lhs.id == rhs.id && lhs.isSkipped == rhs.isSkipped
        }

        var minutesOfDay: Int { session.hour * 60 + session.minute }
        var endMinutesOfDay: Int { minutesOfDay + session.minutes }

        /// "90 min · Hard · 8:00 AM"
        var subtitle: String { session.subtitle }

        /// What to take in *during* the session, when it runs long enough to
        /// need anything. Empty for everything short.
        var duringLine: String? {
            guard fuel.needsInWorkoutFuel else { return nil }
            return "\(fuel.carbsPerHour) g carbs/hr during — about \(fuel.duringCarbs) g across the session"
        }

        var hydrationLine: String {
            var line = Units.perHour(Double(fuel.fluidOzPerHour))
            if fuel.sodiumMgPerHour > 0 { line += " · \(fuel.sodiumMgPerHour) mg sodium/hr" }
            if fuel.fluidIsMeasured { line += " · from your sweat tests" }
            return line
        }
    }

    /// One entry on the day's timeline.
    enum Item: Identifiable {
        case meal(MealTarget)
        case session(SessionBlock)

        var id: String {
            switch self {
            case .meal(let m): return "meal-\(m.id)"
            case .session(let s): return "session-\(s.id)"
            }
        }

        var minutesOfDay: Int {
            switch self {
            case .meal(let m): return m.minutesOfDay
            case .session(let s): return s.minutesOfDay
            }
        }

        /// Meals sort before a session starting at the same minute — you eat,
        /// then you train.
        var sortRank: Int {
            switch self {
            case .meal: return 0
            case .session: return 1
            }
        }
    }

    /// The whole day, ready to render.
    struct DayPlan {
        let date: Date
        let items: [Item]
        let targets: DailyTargets
        let headline: String
        let subhead: String
        /// Things worth saying out loud — a shortfall that can't be made up,
        /// a heat warning off the fueling plans, a stale lab panel.
        let advisories: [String]
        let iron: IronCoach.Finding?
        /// Carbs spoken for mid-session and therefore not in any meal.
        let duringSessionCarbs: Int

        var meals: [MealTarget] {
            items.compactMap { if case .meal(let m) = $0 { return m } else { return nil } }
        }

        var sessions: [SessionBlock] {
            items.compactMap { if case .session(let s) = $0 { return s } else { return nil } }
        }

        var plannedMeals: [MealTarget] { meals.filter { !$0.skipped } }

        /// Everything the meals add up to — should land on the day's budget
        /// once mid-session carbs are added back.
        var plannedCalories: Int { plannedMeals.reduce(0) { $0 + $1.calories } }

        /// The next thing due, for a compact dashboard card.
        func next(after minutesOfDay: Int) -> Item? {
            items.first { $0.minutesOfDay >= minutesOfDay && !isSkippedMeal($0) }
        }

        private func isSkippedMeal(_ item: Item) -> Bool {
            switch item {
            case .meal(let m): return m.skipped
            case .session(let s): return s.isSkipped
            }
        }
    }

    // MARK: - Tuning

    /// The most of a day's macro any one sitting is asked to carry. Past
    /// this, a "reallocated" meal stops being a plan and starts being a dare.
    static let maxShareOfDay = 0.45
    /// The same ceiling for a meal someone deliberately marked as the big one.
    static let maxShareOfDayBig = 0.65
    /// Protein per sitting: below the lower bound the meal doesn't clear the
    /// threshold that actually triggers muscle protein synthesis; above the
    /// upper bound the extra is mostly just fuel.
    static let minProteinPerMeal = 15.0
    static let maxProteinPerMeal = 55.0
    /// How far before a session a meal still counts as the pre-session meal.
    static let preWorkoutWindowMinutes = 180
    /// And how long after it still counts as recovery — for an easy session,
    /// where the glycogen debt is small and there's no hurry.
    static let recoveryWindowMinutes = 150

    /// How soon after a session the next meal has to land.
    ///
    /// Unlike the pre-session lead, this one isn't a preference. After a hard
    /// session the muscle is at its most receptive to carbohydrate and the
    /// glycogen debt is real, and the guidance is consistent: eat inside
    /// thirty to sixty minutes. Easy work doesn't carry that urgency — the
    /// next normal meal is fine — so the window only tightens when the
    /// session actually earned it.
    static func recoveryWindow(for intensity: WorkoutIntensity) -> Int {
        switch intensity {
        case .hard:     return 60
        case .moderate: return 120
        case .easy:     return recoveryWindowMinutes
        }
    }
    /// And a synthetic recovery meal, after the session ends.
    static let syntheticRecoveryOffsetMinutes = 30
    /// How far past the recovery window a real meal can sit and still be
    /// worth pulling back into it, rather than leaving it alone and
    /// inventing a snack. Lunch half an hour late is a nudge; dinner two
    /// hours late is the evening, and moving it isn't a nudge at all.
    static let recoveryPullReach = 60

    /// Clock times people recognise.
    ///
    /// Every time on the plan that the engine worked out for itself — a meal
    /// moved clear of a session, an invented top-up, a day re-spread after a
    /// late start — lands on a quarter hour. "Eat at 2:12" is arithmetic
    /// showing through; nobody plans a day in twelve-minute increments, and
    /// seeing one is what makes the whole plan read as a machine's guess
    /// rather than a schedule.
    ///
    /// Times the *user* set are never touched. If someone's breakfast is at
    /// 7:05 it stays at 7:05 — this only rounds numbers the engine invented.
    static let timeGranularityMinutes = 15

    /// Which way to round, which matters more than it looks: a meal moved
    /// earlier to clear a session has to round *earlier* or it eats into the
    /// clearance it was just given, and one pushed after a session has to
    /// round *later* or it lands back inside it.
    enum Rounding { case down, up, nearest }

    static func snapped(_ minutes: Int, _ rounding: Rounding = .nearest) -> Int {
        let step = timeGranularityMinutes
        let result: Int
        switch rounding {
        case .down:    result = (minutes / step) * step
        case .up:      result = ((minutes + step - 1) / step) * step
        case .nearest: result = ((minutes + step / 2) / step) * step
        }
        return min(max(result, 0), 23 * 60 + 45)
    }
    /// Fat is pulled down before a session — it slows gastric emptying, and
    /// the last thing a hard effort needs is food still sitting there.
    static let preWorkoutFatFactor = 0.35
    /// How much extra a meal marked "big" pulls toward itself.
    static let bigMealWeightFactor = 1.9

    // MARK: - Entry point

    /// Build the day.
    ///
    /// `sessions` and `fuels` are parallel: caller-supplied so the weather,
    /// sweat profile, and cycle phase stay a view concern and this stays a
    /// pure function of its inputs.
    static func plan(date: Date,
                     day: DayLog,
                     plan: Plan,
                     profile: UserProfile,
                     targets: DailyTargets,
                     sessions: [TrainingSession],
                     fuels: [FuelingPlan],
                     skipped: [SessionBlock] = [],
                     iron: IronCoach.Finding? = nil,
                     now: Date = Date()) -> DayPlan {

        let calendar = Calendar.current
        let isToday = calendar.isDate(date, inSameDayAs: now)
        let nowMinutes: Int = {
            let c = calendar.dateComponents([.hour, .minute], from: now)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }()

        // Sessions and their fueling, paired and in clock order. Only the
        // live ones — `blocks` drives every calculation below, so a called-off
        // session simply isn't in it.
        let blocks = zip(sessions, fuels)
            .map { SessionBlock(id: $0.0.id, session: $0.0, fuel: $0.1) }
            .sorted { $0.minutesOfDay < $1.minutesOfDay }
        let skippedBlocks = skipped.map { block -> SessionBlock in
            var copy = block
            copy.isSkipped = true
            return copy
        }

        // Carbs taken in mid-session belong to the session, not to a meal.
        let duringCarbs = blocks.reduce(0) { $0 + $1.fuel.duringCarbs }

        var macros = resolveMacros(targets: targets, bodyweightLbs: plan.currentWeight)
        macros.carbs = max(0, macros.carbs - Double(duringCarbs))
        macros.calories = max(0, macros.calories - Double(duringCarbs) * 4)

        // --- Which slots are in play
        var entries = buildEntries(day: day, plan: plan, blocks: blocks, isToday: isToday)
        guard !entries.isEmpty else {
            return DayPlan(date: date,
                           items: (blocks + skippedBlocks)
                               .sorted { $0.minutesOfDay < $1.minutesOfDay }
                               .map(Item.session),
                           targets: targets,
                           headline: headline(targets: targets, mealCount: 0, blocks: blocks),
                           subhead: "No meals are switched on. Add some under Settings → Food → Meal Schedule.",
                           advisories: [], iron: iron, duringSessionCarbs: duringCarbs)
        }

        assignRoles(&entries, blocks: blocks, bigMeal: day.bigMeal,
                    baseLead: max(15, plan.preSessionLeadMinutes))

        // --- Lock what already happened, re-plan what hasn't
        var advisories: [String] = []
        if isToday {
            lockPastMeals(&entries, day: day, nowMinutes: nowMinutes, blocks: blocks)
            // Locking moves meals to when they were really eaten, which can
            // change which one fuelled the session and which one recovered
            // from it — breakfast eaten at ten, before an eleven o'clock
            // workout, is the pre-session meal however the schedule had it.
            reassignSessionRoles(&entries, blocks: blocks, day: day,
                                 baseLead: max(15, plan.preSessionLeadMinutes))
        }
        for i in entries.indices {
            entries[i].eatenCalories = day.calories(for: entries[i].meal)
            entries[i].eatenProtein = day.protein(for: entries[i].meal)
        }

        let lockedCalories = entries.filter(\.isLocked).reduce(0.0) { $0 + Double($1.eatenCalories) }
        let lockedProtein = entries.filter(\.isLocked).reduce(0.0) { $0 + Double($1.eatenProtein) }
        let lockedFacts = entries.filter(\.isLocked).reduce(into: NutritionFacts()) {
            $0.add(day.facts(for: $1.meal))
        }

        let openIndices = entries.indices.filter { !entries[$0].skipped && !entries[$0].isLocked }
        let remaining = reconciled(Macros(calories: macros.calories - lockedCalories,
                                          carbs: macros.carbs - lockedFacts.carbs(net: targets.netCarbs),
                                          protein: macros.protein - lockedProtein,
                                          fat: macros.fat - lockedFacts.fatGrams))

        if openIndices.isEmpty {
            advisories.append("Every meal today is eaten or skipped. The numbers below are what you ate.")
        } else if remaining.calories <= 0 {
            advisories.append("Today's budget is already spent. What's left of the plan is protein and vegetables.")
        }

        // --- Allocate
        allocate(&entries, openIndices: openIndices, remaining: remaining,
                 dayTotal: macros, blocks: blocks,
                 normalMealCount: max(1, plan.activeMealSlots.count),
                 advisories: &advisories)

        // --- Iron gets a home
        if let iron, iron.status.steersMeals {
            markIronFocus(&entries, openIndices: openIndices)
        }

        // --- Assemble
        let ironNote = (iron?.status.steersMeals ?? false) ? (iron?.mealNote ?? "") : ""
        let mealTargets = entries.map { $0.finish(day: day, blocks: blocks, ironNote: ironNote) }
        var items: [Item] = mealTargets.map(Item.meal)
            + (blocks + skippedBlocks).map(Item.session)
        items.sort { ($0.minutesOfDay, $0.sortRank) < ($1.minutesOfDay, $1.sortRank) }

        // Anything the fueling engine wanted to say — heat, sweat tests, caps.
        for block in blocks {
            for advisory in block.fuel.advisories where !advisories.contains(advisory) {
                advisories.append(advisory)
            }
        }
        if let staleness = iron?.staleness, iron?.status.isActionable == true {
            advisories.append(staleness)
        }

        return DayPlan(date: date,
                       items: items,
                       targets: targets,
                       headline: headline(targets: targets,
                                          mealCount: mealTargets.filter { !$0.skipped }.count,
                                          blocks: blocks),
                       subhead: subhead(day: day, entries: entries, blocks: blocks),
                       advisories: advisories,
                       iron: iron,
                       duringSessionCarbs: duringCarbs)
    }

    // MARK: - Macros

    struct Macros {
        var calories: Double
        var carbs: Double
        var protein: Double
        var fat: Double
    }

    /// Make the four numbers agree with each other.
    ///
    /// Logged food is where they stop agreeing. A meal recorded as 1,400
    /// calories whose macros only account for 1,260 isn't a bug in the app —
    /// it's a barcode with half a nutrition panel, or a restaurant that
    /// publishes a calorie count and nothing else. The calories are the
    /// reliable half of that, so the remaining carbs and fat are scaled to
    /// fit what's actually left of the budget rather than being subtracted
    /// naively and quietly over-feeding the rest of the day.
    ///
    /// Protein is held fixed: it's the target that shouldn't flex, and it's
    /// the one logged food reports most reliably.
    static func reconciled(_ macros: Macros) -> Macros {
        var m = macros
        m.protein = max(0, m.protein)
        let forCarbsAndFat = m.calories - m.protein * 4
        guard forCarbsAndFat > 0 else {
            m.carbs = 0
            m.fat = 0
            return m
        }
        let current = max(0, m.carbs) * 4 + max(0, m.fat) * 9
        guard current > 0 else {
            m.carbs = forCarbsAndFat / 4
            m.fat = 0
            return m
        }
        let factor = forCarbsAndFat / current
        // Rounding-sized drift isn't worth moving numbers for.
        guard abs(factor - 1) > 0.005 else { return m }
        m.carbs = max(0, m.carbs) * factor
        m.fat = max(0, m.fat) * factor
        return m
    }

    /// Weight-loss and general-health targets carry calories and protein but
    /// no carb/fat split — there's no training load to periodize against. The
    /// plan still needs all four, so the rest is derived: fat at roughly a
    /// quarter of calories with a floor that keeps hormones and fat-soluble
    /// vitamins out of it, and carbs take what's left.
    static func resolveMacros(targets: DailyTargets, bodyweightLbs: Double) -> Macros {
        let calories = Double(targets.calories)
        let protein = Double(targets.proteinGrams)
        if let carbs = targets.carbGrams, let fat = targets.fatGrams {
            return Macros(calories: calories, carbs: Double(carbs),
                          protein: protein, fat: Double(fat))
        }
        let kg = max(30, bodyweightLbs * 0.45359237)
        let fat = max(kg * 0.7, calories * 0.27 / 9)
        let carbs = max(0, (calories - protein * 4 - fat * 9) / 4)
        return Macros(calories: calories, carbs: carbs, protein: protein, fat: fat)
    }

    // MARK: - Entries (the mutable working copy of a slot)

    private struct Entry {
        var id: String
        var meal: Meal
        var label: String
        var minutesOfDay: Int
        var weight: Double
        var skipped: Bool
        var isSynthetic: Bool
        var isLocked = false
        /// Where this meal sat on the schedule before training moved it.
        var shiftedFrom: Int?
        /// Dragged to a time on purpose. Training works around it, not the
        /// other way round.
        var pinned = false

        /// How long before a session this meal needs in order to have cleared.
        ///
        /// Anchored on the athlete's own number for a normal meal — two hours
        /// is the usual recommendation but it varies enormously, and it's
        /// their stomach — then scaled by size, because that part doesn't:
        /// a full dinner takes longer than a banana whatever you're used to.
        func digestionLead(base: Int) -> Int {
            switch weight {
            case ..<0.7: return max(15, Int(Double(base) * 0.4))   // a snack
            case ..<1.3: return base                               // an ordinary meal
            default:     return Int(Double(base) * 1.5)            // a big one
            }
        }
        var role: MealRole = .normal
        var isBig = false
        var isIronFocus = false

        var carbFloor = 0.0
        var proteinFloor = 0.0

        var carbs = 0.0
        var protein = 0.0
        var fat = 0.0

        var eatenCalories = 0
        var eatenProtein = 0
        /// What a locked meal actually cost. Derived calories would disagree
        /// with it whenever the logged food's macro panel was incomplete, and
        /// the number on the label is the one to trust.
        var lockedCalories: Int?

        var calories: Double {
            if let lockedCalories { return Double(lockedCalories) }
            return carbs * 4 + protein * 4 + fat * 9
        }

        func finish(day: DayLog, blocks: [SessionBlock], ironNote: String) -> MealTarget {
            var notes: [String] = []
            if isIronFocus, !ironNote.isEmpty { notes.append(ironNote) }
            if let shiftedFrom, !pinned {
                let comps = DateComponents(hour: shiftedFrom / 60, minute: shiftedFrom % 60)
                let date = Calendar.current.date(from: comps) ?? Date()
                notes.append(shiftedFrom > minutesOfDay
                    ? "Normally \(date.formatted(date: .omitted, time: .shortened)) — moved so it has time to clear before training."
                    : "Normally \(date.formatted(date: .omitted, time: .shortened)) — moved because you're training then.")
            }
            if role == .preWorkout {
                notes.append("Keep the fat and fiber low here, because both slow digestion.")
            }
            return MealTarget(id: id,
                              meal: meal,
                              label: label,
                              minutesOfDay: minutesOfDay,
                              role: role,
                              isBig: isBig,
                              isIronFocus: isIronFocus,
                              skipped: skipped,
                              isSynthetic: isSynthetic,
                              isLocked: isLocked,
                              movedFrom: shiftedFrom,
                              movedByHand: pinned,
                              calories: Int(calories.rounded()),
                              carbGrams: Int(carbs.rounded()),
                              proteinGrams: Int(protein.rounded()),
                              fatGrams: Int(fat.rounded()),
                              eatenCalories: eatenCalories,
                              eatenProtein: eatenProtein,
                              why: MealPlanEngine.why(for: self, blocks: blocks),
                              notes: notes)
        }
    }

    /// The first food in a meal that says when it was eaten. A filled-in time
    /// is only the schedule's guess, so it doesn't hold the meal in place.
    private static func firstTimedFood(_ meal: Meal, on day: DayLog) -> FoodLog? {
        guard day.calories(for: meal) > 0 else { return nil }
        return day.foods(for: meal).first {
            !$0.timeIsDefault && Calendar.current.isDate($0.occurredAt, inSameDayAs: day.date)
        }
    }

    /// Slots → entries, dropping anything that fell before the day started
    /// and inserting synthetic meals where workout fuel has nowhere to go.
    private static func buildEntries(day: DayLog, plan: Plan, blocks: [SessionBlock], isToday: Bool) -> [Entry] {
        let baseLead = max(15, plan.preSessionLeadMinutes)
        let slots = plan.activeMealSlots
        var entries: [Entry] = slots.map {
            Entry(id: "slot-\($0.meal.rawValue)",
                  meal: $0.meal,
                  label: $0.label,
                  minutesOfDay: $0.minutesOfDay,
                  weight: max(0.1, $0.share),
                  // Food in it is a better answer than an earlier "skip".
                  skipped: day.isSkipped($0.meal) && day.calories(for: $0.meal) == 0,
                  isSynthetic: false)
        }

        // A late start compresses the day rather than deleting meals from it.
        //
        // The first instinct — drop every slot before you woke up — is wrong,
        // and wrong in a way that matters: someone who gets up at one o'clock
        // still eats two or three times before bed, and telling them a whole
        // day's food has to fit in one dinner is both useless and a good way
        // to make them stop opening the app. So the meals that fell before
        // waking get re-timed into the hours that are actually left, and only
        // the ones that genuinely don't fit — too many meals for too few
        // hours — come out.
        if let wake = day.wakeMinutesOfDay {
            entries = recompressed(entries, wake: wake)
        }

        for i in entries.indices {
            guard let to = day.movedTime(DayLog.moveKey(entries[i].meal)) else { continue }
            if to != entries[i].minutesOfDay { entries[i].shiftedFrom = entries[i].minutesOfDay }
            entries[i].minutesOfDay = to
            entries[i].pinned = true
        }

        // A time set on the food says when the meal was, on any day and
        // however small the change. Food only stamped when it was logged says
        // so too once the day is over; today, `lockPastMeals` reads those.
        for i in entries.indices where !entries[i].skipped {
            guard let food = firstTimedFood(entries[i].meal, on: day) else { continue }
            let off = abs(food.minutesOfDay - entries[i].minutesOfDay)
            guard food.timeWasAdjusted || (!isToday && off >= 20) else { continue }
            if off > 0 { entries[i].shiftedFrom = entries[i].shiftedFrom ?? entries[i].minutesOfDay }
            entries[i].minutesOfDay = food.minutesOfDay
            entries[i].pinned = true
        }

        // Training gets the clock. A session is a commitment with a time on
        // it; a meal time is a habit, and habits are the thing that should
        // bend. Meals that would land mid-session — or too close to the start
        // to have cleared — move first, so the synthetic-slot pass below sees
        // the day as it will actually be eaten and doesn't invent a
        // pre-session snack next to a lunch that just moved into the slot.
        entries = shiftedAroundTraining(entries, blocks: blocks,
                                        wake: day.wakeMinutesOfDay, baseLead: baseLead)

        // And a meal that just missed the window after a hard session comes
        // back to meet it, before the pass below decides it needs inventing.
        entries = pulledIntoRecovery(entries, blocks: blocks)

        // Workout fuel that no meal is near enough to carry gets its own slot.
        for block in blocks {
            let start = block.minutesOfDay
            let end = block.endMinutesOfDay

            if block.fuel.preCarbs > 0 {
                let hasPre = entries.contains {
                    !$0.skipped && $0.minutesOfDay <= start
                        && $0.minutesOfDay >= start - max(preWorkoutWindowMinutes, baseLead)
                }
                if !hasPre, hasFreeMeal(entries) {
                    // Their number, not ours. Someone who set two hours and
                    // gets a top-up seventy-five minutes out has been told
                    // their setting is a suggestion.
                    //
                    // The one thing that overrides it is the hour: a dawn
                    // session and a two-hour lead works out to eating at
                    // five, and the answer to that isn't a 5 a.m. alarm, it's
                    // a smaller gap. Same reason the real meals have a floor.
                    //
                    // And the floor itself yields to the session: a five
                    // o'clock start means eating before five, whatever the
                    // hour says about it.
                    let earliest = max(earliestTopUpMinutes, day.wakeMinutesOfDay ?? 0)
                    let latest = snapped(start - minimumTopUpLead, .down)
                    let at = min(latest,
                                 max(snapped(earliest, .up), snapped(start - baseLead, .down)))
                    entries.append(Entry(id: "pre-\(block.id)",
                                         meal: availableMeal(at: at, taken: Set(entries.map(\.meal))),
                                         label: "Pre-Session Fuel",
                                         minutesOfDay: at,
                                         weight: 0.45,
                                         skipped: false,
                                         isSynthetic: true))
                }
            }

            if block.fuel.recoveryProtein > 0 || block.fuel.recoveryCarbs > 0 {
                let window = recoveryWindow(for: block.session.intensity)
                let hasPost = entries.contains {
                    !$0.skipped && $0.minutesOfDay >= end
                        && $0.minutesOfDay <= end + window
                }
                if !hasPost, hasFreeMeal(entries) {
                    let at = min(23 * 60 + 30,
                                 snapped(end + syntheticRecoveryOffsetMinutes, .up))
                    entries.append(Entry(id: "recovery-\(block.id)",
                                         meal: availableMeal(at: at, taken: Set(entries.map(\.meal))),
                                         label: "Recovery Snack",
                                         minutesOfDay: at,
                                         weight: 0.55,
                                         skipped: false,
                                         isSynthetic: true))
                }
            }
        }

        return entries.sorted { $0.minutesOfDay < $1.minutesOfDay }
    }

    /// Nudge meals out of the way of training.
    ///
    /// Two things are wrong with a meal that overlaps a session, and they
    /// need different answers. A meal *during* the session simply can't
    /// happen. A meal shortly *before* it can happen, but shouldn't: food
    /// still being digested is blood flow that the working muscle wants, and
    /// it's why the session feels terrible. So each meal claims a clear
    /// window ahead of the session scaled to its own size, and if the
    /// schedule puts it inside that window it moves — earlier if there's room
    /// to digest, otherwise to after the session, whichever is the smaller
    /// disruption to the day.
    private static func shiftedAroundTraining(_ entries: [Entry],
                                              blocks: [SessionBlock],
                                              wake: Int?,
                                              baseLead: Int) -> [Entry] {
        guard !blocks.isEmpty, !entries.isEmpty else { return entries }
        var result = entries
        let floor = max(earliestMealMinutes, (wake.map { $0 + 15 }) ?? earliestMealMinutes)

        func clash(_ time: Int, lead: Int) -> SessionBlock? {
            blocks.first {
                time > $0.minutesOfDay - lead && time < $0.endMinutesOfDay + postSessionGap
            }
        }

        for i in result.indices where !result[i].skipped && !result[i].pinned {
            let original = result[i].minutesOfDay
            var time = original
            let lead = result[i].digestionLead(base: baseLead)

            // Bounded: moving clear of one session can land on the next, but
            // each pass moves strictly forward past one more session.
            for _ in 0..<blocks.count {
                guard let block = clash(time, lead: lead) else { break }
                // Rounded away from the session in both directions, so the
                // quarter-hour never quietly shortens the clearance.
                let earlier = snapped(block.minutesOfDay - lead, .down)
                let later = snapped(block.endMinutesOfDay + postSessionGap, .up)
                let canGoEarlier = earlier >= floor
                let canGoLater = later <= bedtimeMinutes

                if canGoEarlier && canGoLater {
                    // Whichever asks less of the day — but with a thumb on
                    // the scale for eating *before*. Going into a session
                    // already fuelled beats finishing it and then having your
                    // first real meal of the afternoon, and a meal moved
                    // earlier keeps its job as the pre-session meal instead of
                    // leaving a hole that has to be filled with an invented
                    // snack. Only a session late enough that moving back would
                    // drag the meal hours off its time flips it.
                    let earlierCost = (time - earlier) - earlierBias
                    time = earlierCost <= (later - time) ? earlier : later
                } else if canGoEarlier {
                    time = earlier
                } else if canGoLater {
                    time = later
                } else {
                    break   // nowhere left to put it; leave it where it was
                }
            }

            if time != original {
                result[i].minutesOfDay = time
                result[i].shiftedFrom = original
            }
        }

        return spaced(result, blocks: blocks)
    }

    /// Keep meals in order and off each other, without shoving one back into
    /// a session on the way.
    private static func spaced(_ entries: [Entry], blocks: [SessionBlock]) -> [Entry] {
        var result = entries.sorted { $0.minutesOfDay < $1.minutesOfDay }
        for i in result.indices.dropFirst() where !result[i].skipped && !result[i].isLocked && !result[i].pinned {
            let earliest = result[i - 1].minutesOfDay + minimumMealGap
            guard result[i].minutesOfDay < earliest else { continue }
            var time = snapped(earliest, .up)
            // Pushed into a session? Go past the end of it instead.
            if let block = blocks.first(where: {
                time >= $0.minutesOfDay && time < $0.endMinutesOfDay + postSessionGap
            }) {
                time = snapped(block.endMinutesOfDay + postSessionGap, .up)
            }
            time = min(time, 23 * 60 + 30)
            if result[i].shiftedFrom == nil, time != result[i].minutesOfDay {
                result[i].shiftedFrom = result[i].minutesOfDay
            }
            result[i].minutesOfDay = time
        }
        return result.sorted { $0.minutesOfDay < $1.minutesOfDay }
    }

    /// Bring the next meal back to meet a hard session, instead of inventing
    /// a snack in front of it.
    ///
    /// Two hours of hard work finishing at eleven, with lunch on the schedule
    /// for half twelve, is the case this exists for. The window that matters
    /// after a hard effort closes an hour later, so the old answer was to
    /// leave lunch alone and invent a Recovery Snack at half eleven — which
    /// is two meals an hour apart, one of them filed under whichever meal
    /// name happened to still be free. Nobody eats that way. They eat lunch,
    /// early, because they just trained for two hours and they're hungry.
    ///
    /// So the meal moves: back to half an hour after the session, which is
    /// where the carbohydrate wanted to go anyway. What comes out is one
    /// meal at the right time rather than two at the wrong ones.
    ///
    /// Only hard sessions, and only meals that are *close*. Easy and moderate
    /// work has no deadline worth rearranging a day around — their windows
    /// are wide enough that the next normal meal already lands inside one —
    /// and a dinner two hours past the window isn't a meal that slipped, it's
    /// the evening. Dragging that back to half four would be the same kind of
    /// wrong, in the other direction.
    private static func pulledIntoRecovery(_ entries: [Entry],
                                           blocks: [SessionBlock]) -> [Entry] {
        var result = entries.sorted { $0.minutesOfDay < $1.minutesOfDay }

        for block in blocks where block.session.intensity == .hard {
            guard block.fuel.recoveryCarbs > 0 || block.fuel.recoveryProtein > 0 else { continue }
            let end = block.endMinutesOfDay
            let window = recoveryWindow(for: block.session.intensity)

            // Something already lands in the window — nothing to move.
            let covered = result.contains {
                !$0.skipped && $0.minutesOfDay >= end && $0.minutesOfDay <= end + window
            }
            if covered { continue }

            // The first meal after the window that's near enough to be a
            // nudge. Locked meals are facts about when someone ate and don't
            // move for anyone.
            guard let i = result.indices.first(where: {
                !result[$0].skipped && !result[$0].isLocked && !result[$0].pinned
                    && result[$0].minutesOfDay > end + window
                    && result[$0].minutesOfDay <= end + window + recoveryPullReach
            }) else { continue }

            // Not on top of the meal before it, and not before the session
            // has actually finished.
            let floor = i > 0 ? result[i - 1].minutesOfDay + minimumMealGap : end
            let target = snapped(max(end + syntheticRecoveryOffsetMinutes, floor), .up)
            guard target < result[i].minutesOfDay, target <= end + window else { continue }

            if result[i].shiftedFrom == nil { result[i].shiftedFrom = result[i].minutesOfDay }
            result[i].minutesOfDay = target
        }

        return result.sorted { $0.minutesOfDay < $1.minutesOfDay }
    }

    /// And the earliest an invented pre-session top-up may land.
    ///
    /// Earlier than a real meal's floor, because that's the whole point of a
    /// top-up — it's the thing that makes a dawn session workable without a
    /// proper breakfast in front of it — but not by much. Past here the
    /// honest answer is a shorter gap, not an earlier alarm.
    private static let earliestTopUpMinutes = 5 * 60 + 30
    /// However tight the morning gets, a top-up still goes in *before* the
    /// session rather than at the gun.
    private static let minimumTopUpLead = 15

    /// The earliest a planned meal should ever be pulled back to.
    ///
    /// Six, not five. A real meal two hours before a 7 a.m. session means
    /// eating at five, which nobody does and nobody should be told to do —
    /// the actual answer for an early session is a small top-up beforehand
    /// and the proper meal afterwards. Holding the floor here is what makes
    /// the engine reach that answer instead of the literal one.
    private static let earliestMealMinutes = 6 * 60
    /// Long enough after a session to have stopped and changed.
    private static let postSessionGap = 20
    /// The least two meals can sit apart and still be two meals.
    private static let minimumMealGap = 60
    /// How much further a meal will travel to land *before* a session rather
    /// than after it, when both would work.
    private static let earlierBias = 45
    /// The most of a day's carbohydrate the pre-session and recovery floors
    /// may claim between them before they start being scaled back.
    private static let maxWorkoutFloorShare = 0.7

    /// The last sensible hour to be eating a planned meal.
    private static let bedtimeMinutes = 22 * 60
    /// How far apart meals have to be to be worth planning separately.
    private static let minimumMealSpacing = 150

    /// Re-space a day's meals into the window between waking and bed.
    private static func recompressed(_ entries: [Entry], wake: Int) -> [Entry] {
        let displaced = entries.filter { $0.minutesOfDay < wake - 15 }
        guard !displaced.isEmpty else { return entries }

        let start = wake + 30
        let end = max(start, bedtimeMinutes)
        // How many meals the remaining hours can actually hold.
        let capacity = max(1, (end - start) / minimumMealSpacing + 1)

        // Keep the meals that were already in the window, then as many of the
        // displaced ones as still fit — latest first, since an eight o'clock
        // breakfast is the one with least claim on a day that started at one.
        let survivors = entries.filter { $0.minutesOfDay >= wake - 15 }
        let room = max(0, capacity - survivors.count)
        let rescued = displaced.suffix(room)
        var kept = (survivors + rescued).sorted { $0.minutesOfDay < $1.minutesOfDay }
        if kept.isEmpty, var last = entries.last {
            // Woke past bedtime. One meal, now, rather than nothing.
            last.minutesOfDay = min(23 * 60 + 30, start)
            return [last]
        }

        // Spread whatever survived evenly across the hours that are left.
        if kept.count == 1 {
            kept[0].minutesOfDay = snapped(max(kept[0].minutesOfDay, start))
        } else {
            let step = Double(end - start) / Double(kept.count - 1)
            for i in kept.indices {
                kept[i].minutesOfDay = snapped(start + Int((Double(i) * step).rounded()))
            }
        }
        return kept
    }

    /// A meal no entry has yet, for an invented slot to log under.
    private static func hasFreeMeal(_ entries: [Entry]) -> Bool { Set(entries.map(\.meal)).count < Meal.allCases.count }

    /// Which meal an invented slot should log its food under.
    ///
    /// It can't reuse one already on the plan: two entries sharing a `Meal`
    /// means everything logged to it counts against both, so a pre-session
    /// top-up at quarter to six would eat the real breakfast's progress. The
    /// unused meal whose usual hour is nearest gets it — which lands a dawn
    /// top-up in Morning Snack and an afternoon refuel in Afternoon Snack.
    private static func availableMeal(at minutes: Int, taken: Set<Meal>) -> Meal {
        let free = Meal.allCases.filter { !taken.contains($0) }
        let suggested = Meal.suggested(at: dateAt(minutes: minutes))
        if free.contains(suggested) { return suggested }
        return free.min {
            abs($0.typicalMinutesOfDay - minutes) < abs($1.typicalMinutesOfDay - minutes)
        } ?? suggested
    }

    private static func dateAt(minutes: Int) -> Date {
        let comps = DateComponents(hour: minutes / 60, minute: minutes % 60)
        return Calendar.current.date(from: comps) ?? Date()
    }

    /// Who's the pre-session meal, who's recovery, who's the big one.
    private static func assignRoles(_ entries: inout [Entry], blocks: [SessionBlock],
                                    bigMeal: Meal?, baseLead: Int) {
        assignSessionRoles(&entries, blocks: blocks, baseLead: baseLead)
        if let bigMeal, let i = entries.firstIndex(where: { $0.meal == bigMeal && !$0.skipped }) {
            entries[i].isBig = true
            entries[i].weight *= bigMealWeightFactor
        }
    }

    /// Roles again, from the day as it was actually eaten. An invented
    /// pre-session or recovery slot that no longer has a job — a real meal
    /// now lands in its window — comes out, unless food was logged to it.
    private static func reassignSessionRoles(_ entries: inout [Entry], blocks: [SessionBlock],
                                             day: DayLog, baseLead: Int) {
        for i in entries.indices {
            entries[i].role = .normal
            entries[i].carbFloor = 0
            entries[i].proteinFloor = 0
        }
        assignSessionRoles(&entries, blocks: blocks, baseLead: baseLead)
        entries.removeAll {
            $0.isSynthetic && $0.role == .normal && !$0.isLocked && day.calories(for: $0.meal) == 0
        }
        // An invented slot that kept its food is named for the job it does
        // now, not the one it was invented for.
        for i in entries.indices where entries[i].isSynthetic {
            switch entries[i].role {
            case .preWorkout: entries[i].label = "Pre-Session Fuel"
            case .recovery: entries[i].label = "Recovery Snack"
            default: entries[i].label = entries[i].meal.label
            }
        }
    }

    private static func assignSessionRoles(_ entries: inout [Entry], blocks: [SessionBlock],
                                           baseLead: Int) {
        for block in blocks {
            let start = block.minutesOfDay
            let end = block.endMinutesOfDay

            // The pre-session meal is the last one before the session that's
            // still inside the window — closest wins, because that's the one
            // the carbs actually have to go in.
            if block.fuel.preCarbs > 0 {
                let candidates = entries.indices.filter {
                    !entries[$0].skipped
                        && entries[$0].minutesOfDay <= start
                        && entries[$0].minutesOfDay >= start - max(preWorkoutWindowMinutes, baseLead)
                }
                // With every meal taken there's no slot to invent, so the
                // nearest one before it does the job.
                let near = candidates.isEmpty && !hasFreeMeal(entries)
                    ? entries.indices.filter { !entries[$0].skipped && entries[$0].minutesOfDay <= start } : candidates
                if let i = near.max(by: { entries[$0].minutesOfDay < entries[$1].minutesOfDay }) {
                    entries[i].role = .preWorkout
                    entries[i].carbFloor = max(entries[i].carbFloor, Double(block.fuel.preCarbs))
                }
            }

            // Recovery is the first meal after the session ends.
            if block.fuel.recoveryProtein > 0 || block.fuel.recoveryCarbs > 0 {
                let candidates = entries.indices.filter {
                    !entries[$0].skipped
                        && entries[$0].minutesOfDay >= end
                        && entries[$0].minutesOfDay <= end + recoveryWindow(for: block.session.intensity)
                }
                let near = candidates.isEmpty && !hasFreeMeal(entries)
                    ? entries.indices.filter { !entries[$0].skipped && entries[$0].minutesOfDay >= end } : candidates
                if let i = near.min(by: { entries[$0].minutesOfDay < entries[$1].minutesOfDay }) {
                    // A meal can't be both; the deadline after the session is
                    // the tighter one when they collide.
                    entries[i].role = .recovery
                    entries[i].carbFloor = max(entries[i].carbFloor, Double(block.fuel.recoveryCarbs))
                    entries[i].proteinFloor = max(entries[i].proteinFloor, Double(block.fuel.recoveryProtein))
                }
            }
        }
    }

    /// Meals that have passed and have food against them stop being plans and
    /// become facts. Everything still ahead gets re-planned around them.
    ///
    /// A meal also moves to when it was *actually* eaten. The plan saying
    /// 12:20 and the log saying 1:30 is the normal case, not the exceptional
    /// one, and leaving the row at 12:20 makes everything after it wrong:
    /// dinner three hours later is a different instruction than dinner five
    /// hours later. So the row follows the food, and the meals still ahead
    /// get pushed along to keep their distance.
    private static func lockPastMeals(_ entries: inout [Entry], day: DayLog,
                                      nowMinutes: Int, blocks: [SessionBlock]) {
        for i in entries.indices where !entries[i].skipped {
            guard entries[i].minutesOfDay < nowMinutes else { continue }
            let facts = day.facts(for: entries[i].meal)
            let eaten = day.calories(for: entries[i].meal)
            guard eaten > 0 else { continue }
            entries[i].isLocked = true
            entries[i].lockedCalories = eaten
            entries[i].carbs = facts.carbsGrams
            entries[i].fat = facts.fatGrams
            entries[i].protein = Double(day.protein(for: entries[i].meal))

            // When it actually went in, if that's knowable. `occurredAt` is
            // the corrected time when the log was stamped late, so a meal
            // eaten at one and logged at three sits at one.
            if let actual = firstTimedFood(entries[i].meal, on: day)?.minutesOfDay {
                if abs(actual - entries[i].minutesOfDay) >= 20 {
                    entries[i].shiftedFrom = entries[i].minutesOfDay
                    entries[i].minutesOfDay = actual
                }
            }
        }
        entries = spaced(entries, blocks: blocks)
    }

    // MARK: - Allocation

    private static func allocate(_ entries: inout [Entry],
                                 openIndices: [Int],
                                 remaining: Macros,
                                 dayTotal: Macros,
                                 blocks: [SessionBlock],
                                 normalMealCount: Int,
                                 advisories: inout [String]) {
        guard !openIndices.isEmpty else { return }

        let weights = openIndices.map { entries[$0].weight }

        // The ceiling is a share of the WHOLE day, not of whatever is left of
        // it — measuring against the remainder would cap two surviving meals
        // at 45% each and lose 10% of the day for no reason, every time
        // breakfast was simply eaten.
        //
        // It's also relative to the shape of a normal day. Someone who eats
        // three meals should never see 80% of a day land on dinner because
        // lunch got skipped — but someone whose schedule genuinely is one
        // meal a day has no other sitting to put it in, and capping them
        // would be nonsense. Taking the larger of the two makes the cap bind
        // on skew and stay out of the way otherwise.
        let evenShare = 1.0 / Double(max(1, normalMealCount))
        func ceilingShare(_ i: Int) -> Double {
            max(entries[i].isBig ? maxShareOfDayBig : maxShareOfDay, evenShare)
        }

        // --- Protein: spread, not stacked.
        //
        // The per-meal number is a guideline about *effectiveness* — a dose
        // clearing roughly 0.3 g/kg is what actually triggers synthesis, and
        // much past that is mostly just fuel. It is emphatically not a limit
        // on what a person can eat, so it steers the weights and never caps
        // the day: a 170 g target across two meals is 85 g each, and telling
        // someone to eat 110 g of protein instead is simply wrong.
        let proteinCeilings = openIndices.map { _ in max(remaining.protein, 1) }
        let proteinFloors = openIndices.map { i -> Double in
            let floor = entries[i].proteinFloor
            // Don't force a full protein dose into a snack-sized slot.
            let wanted = entries[i].weight >= 0.6 ? minProteinPerMeal : 0
            return min(max(floor, wanted), max(remaining.protein, 1))
        }
        let proteinWeights = openIndices.map { max(0.35, entries[$0].weight) }
        let proteinResult = distribute(total: max(0, remaining.protein),
                                       weights: proteinWeights,
                                       floors: proteinFloors,
                                       ceilings: proteinCeilings)

        // --- Carbs: workout floors first, then by share.
        //
        // The floors can genuinely exceed what's left — a three-hour session
        // on a day whose carb target was set for something smaller. Forcing
        // them in would blow the day's total silently, so they're scaled back
        // together and the mismatch is said out loud.
        var carbFloors = openIndices.map { entries[$0].carbFloor }
        let floorTotal = carbFloors.reduce(0, +)
        // Leave something for the meals that aren't feeding the session. A day
        // whose carb target can't cover its own training will happen — but
        // answering it with a breakfast of zero carbs is not a plan, it's a
        // symptom. The other meals keep a share and the mismatch gets said.
        let floorCeiling = openIndices.count > 2
            ? max(0, remaining.carbs) * maxWorkoutFloorShare
            : max(0, remaining.carbs)
        if floorTotal > floorCeiling, floorTotal > 0 {
            let factor = floorCeiling / floorTotal
            carbFloors = carbFloors.map { $0 * factor }
            advisories.append("Today's carb target doesn't cover what the session needs, so the fuel around it was scaled down. If this happens often, raise the day's target.")
        }
        let carbCeilings = openIndices.enumerated().map { n, i -> Double in
            max(carbFloors[n], dayTotal.carbs * ceilingShare(i))
        }
        let carbResult = distribute(total: max(0, remaining.carbs),
                                    weights: weights,
                                    floors: carbFloors,
                                    ceilings: carbCeilings)

        // --- Fat: by share, held down before a session.
        let fatWeights = openIndices.map { i -> Double in
            entries[i].role == .preWorkout ? entries[i].weight * preWorkoutFatFactor : entries[i].weight
        }
        let fatCeilings = openIndices.map { i in max(1, dayTotal.fat * ceilingShare(i)) }
        let fatResult = distribute(total: max(0, remaining.fat),
                                   weights: fatWeights,
                                   floors: [Double](repeating: 0, count: openIndices.count),
                                   ceilings: fatCeilings)

        for (n, i) in openIndices.enumerated() {
            entries[i].protein = proteinResult.allocation[n]
            entries[i].carbs = carbResult.allocation[n]
            entries[i].fat = fatResult.allocation[n]
        }

        // What wouldn't fit anywhere. Saying this is the whole point of having
        // a ceiling — a plan that quietly prints an impossible dinner is worse
        // than one that admits the day got away.
        let overflowCalories = carbResult.overflow * 4 + proteinResult.overflow * 4 + fatResult.overflow * 9
        if overflowCalories > 150 {
            advisories.append("About \(Int(overflowCalories.rounded())) calories more than fits sensibly in the meals you have left. Eat what you can. Adding a snack would make room for the rest.")
        }
    }

    /// Spread `total` across weighted slots, honoring floors and ceilings.
    ///
    /// Water-filling: everyone starts at their floor, the rest goes out by
    /// weight, anything that overshoots a ceiling spills back to whoever still
    /// has room, and the loop repeats until either the total is placed or
    /// every slot is full. What's left over is returned rather than forced in.
    static func distribute(total: Double,
                           weights: [Double],
                           floors: [Double],
                           ceilings: [Double]) -> (allocation: [Double], overflow: Double) {
        let n = weights.count
        guard n > 0 else { return ([], total) }

        var allocation = (0..<n).map { min(max(0, floors[$0]), max(0, ceilings[$0])) }
        var remaining = total - allocation.reduce(0, +)

        // Floors already exceed the total: honor them and report the overrun
        // as a negative overflow — the caller decides whether that matters.
        guard remaining > 0.0001 else { return (allocation, remaining) }

        var open = Set((0..<n).filter { allocation[$0] < ceilings[$0] - 0.0001 })
        // Bounded: each pass saturates at least one slot or places everything.
        for _ in 0..<(n + 1) {
            guard remaining > 0.0001, !open.isEmpty else { break }
            let weightSum = open.reduce(0.0) { $0 + max(0, weights[$1]) }
            guard weightSum > 0 else { break }

            var spill = 0.0
            var saturated: [Int] = []
            let pool = remaining
            for i in open.sorted() {
                let want = pool * max(0, weights[i]) / weightSum
                let room = ceilings[i] - allocation[i]
                if want >= room {
                    allocation[i] = ceilings[i]
                    spill += want - room
                    saturated.append(i)
                } else {
                    allocation[i] += want
                }
            }
            saturated.forEach { open.remove($0) }
            remaining = spill
        }

        return (allocation, max(0, remaining))
    }

    /// The iron meal: the biggest one still ahead, because that's where a
    /// real portion of meat or lentils actually fits.
    private static func markIronFocus(_ entries: inout [Entry], openIndices: [Int]) {
        guard let i = openIndices.max(by: { entries[$0].protein < entries[$1].protein }) else { return }
        entries[i].isIronFocus = true
    }

    // MARK: - Words

    private static func why(for entry: Entry, blocks: [SessionBlock]) -> String {
        if entry.skipped {
            return "Skipped. Its share went to the meals still ahead of you."
        }
        if entry.isLocked {
            return "Already eaten. The rest of the day is planned around it."
        }
        switch entry.role {
        case .preWorkout:
            let session = blocks.first { $0.minutesOfDay >= entry.minutesOfDay }
            let gap = session.map { max(0, $0.minutesOfDay - entry.minutesOfDay) } ?? 0
            let when = gap >= 60
                ? "about \(gap / 60) hr\(gap % 60 >= 30 ? "½" : "") before"
                : "\(gap) min before"
            return "This one sits \(when) your session — carbs are the priority, and they need time to land."
        case .recovery:
            return "Straight after the session. Carbs to refill, protein to repair."
        case .normal:
            if entry.isBig {
                return "The meal you're planning around. The others are smaller to make room for it."
            }
            if entry.isSynthetic {
                return "Added because the training needed fuel here and no scheduled meal was close enough."
            }
            return "A normal meal — carbs, protein, and fat in the day's usual proportions."
        }
    }

    private static func headline(targets: DailyTargets, mealCount: Int, blocks: [SessionBlock]) -> String {
        var parts: [String] = []
        if let load = targets.trainingLoad { parts.append("\(load.label) day") }
        parts.append("\(targets.calories) cal")
        if mealCount > 0 { parts.append("\(mealCount) meal\(mealCount == 1 ? "" : "s")") }
        if !blocks.isEmpty { parts.append("\(blocks.count) session\(blocks.count == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private static func subhead(day: DayLog, entries: [Entry], blocks: [SessionBlock]) -> String {
        if let big = day.bigMeal, entries.contains(where: { $0.meal == big && $0.isBig }) {
            return "Built around \(big.label.lowercased()) — the rest of the day makes room for it."
        }
        let skipped = entries.filter(\.skipped)
        if !skipped.isEmpty {
            let names = skipped.map { $0.label.lowercased() }.joined(separator: " and ")
            return "\(names.prefix(1).uppercased())\(names.dropFirst()) skipped — spread across what's left."
        }
        if day.wakeMinutesOfDay != nil {
            return "Late start, so the day's food is spread over the hours left."
        }
        if let first = blocks.first, first.fuel.needsInWorkoutFuel {
            return "Fuel is built around \(first.session.name.lowercased()) — eat before it, refill after."
        }
        return "Close to these targets is fine."
    }
}

// MARK: - Convenience

extension MealPlanEngine {
    /// Build the day plan from everything the app already knows.
    ///
    /// Today's sessions whose time has come and gone without a log.
    ///
    /// A session still sitting at 9:00 at half ten, with nothing logged, is
    /// the plan describing a morning that didn't happen — and everything
    /// after it gets planned around a workout in the past: breakfast at ten
    /// becomes its "recovery". So once a session's slot is over (or food went
    /// in during it, which says you weren't training), it slides to now —
    /// still to come — and the meals re-plan around that. Logging it later
    /// moves it again, to when you really did it.
    ///
    /// Only today, only live unlogged sessions, and only while there's room
    /// left in the day; several overdue sessions queue up rather than stack.
    static func runningLate(_ sessions: [TrainingSession], day: DayLog,
                            date: Date, now: Date) -> [TrainingSession] {
        let calendar = Calendar.current
        guard calendar.isDate(date, inSameDayAs: now) else { return sessions }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)

        func ateDuring(_ start: Int, _ end: Int) -> Bool {
            day.foods.contains {
                // A gel at the start time means they are training.
                guard $0.workoutKey == nil else { return false }
                guard calendar.isDate($0.occurredAt, inSameDayAs: date) else { return false }
                let f = calendar.dateComponents([.hour, .minute], from: $0.occurredAt)
                let m = (f.hour ?? 0) * 60 + (f.minute ?? 0)
                return m >= start && m < end
            }
        }

        var cursor = snapped(nowMinutes, .up)
        var result = sessions
        let order = sessions.indices.sorted {
            (sessions[$0].hour, sessions[$0].minute) < (sessions[$1].hour, sessions[$1].minute)
        }
        for i in order {
            let s = sessions[i]
            guard !s.completed, !day.isWorkoutSkipped(s.skipKey),
                  !day.foods.contains(where: { $0.workoutKey == s.skipKey }) else { continue }
            let start = s.hour * 60 + s.minute
            let end = start + s.minutes
            let overdue = nowMinutes >= end || (nowMinutes > start && ateDuring(start, min(end, nowMinutes + 1)))
            guard overdue else { continue }
            let newStart = max(cursor, snapped(nowMinutes, .up))
            guard newStart + s.minutes <= 23 * 60 else { continue }   // too late to still happen
            result[i] = s.moved(toMinutesOfDay: newStart)
            cursor = snapped(newStart + s.minutes + 15, .up)
        }
        return result
    }

    /// Sessions come from the training plan when there is one; when there
    /// isn't, the day's *logged* workouts stand in, so the plan bends around
    /// the training someone actually did even if they never scheduled it.
    /// That's what makes this work outside athlete mode.
    static func plan(for date: Date,
                     day: DayLog,
                     plan planModel: Plan,
                     profile: UserProfile,
                     targets: DailyTargets,
                     weather: WeatherContext? = nil,
                     cyclePhase: CyclePhase? = nil,
                     usesLabs: Bool = LabCoaching.isOn,
                     now: Date = Date()) -> DayPlan {
        planModel.ensureMealSchedule()

        func fuel(_ session: TrainingSession) -> FuelingPlan {
            FuelingEngine.plan(for: session,
                               bodyweightLbs: planModel.currentWeight,
                               sweat: planModel.sweatProfile(matching: session.category, intensity: session.intensity),
                               weather: planModel.weatherAwareFueling ? weather : nil,
                               cyclePhase: cyclePhase)
        }

        // What was planned, moved to when it was actually done; plus anything
        // logged that wasn't planned, at its own time. So a 9:00 session done
        // at 11:00 sits at 11:00, and the meals around it follow.
        let paired = TrainingSession.reconciled(planModel.bookedSessions(on: date), with: day.workouts)
        var everything = paired.sessions
            + paired.unmatched.filter { $0.minutes > 0 }.map(TrainingSession.init)
        everything = runningLate(everything, day: day, date: date, now: now)
            .sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        // Done is done: a logged session can't be called off.
        let isOff: (TrainingSession) -> Bool = { !$0.completed && day.isWorkoutSkipped($0.skipKey) }
        let sessions = everything.filter { !isOff($0) }
        let skipped = everything
            .filter(isOff)
            .map { SessionBlock(id: $0.id, session: $0, fuel: fuel($0), isSkipped: true) }

        let fuels = sessions.map(fuel)

        // Blood results say nothing here unless Lab-aware coaching is on.
        let iron = usesLabs ? IronCoach.evaluate(labs: planModel.latestIronLabs, sex: profile.sex, now: now) : nil

        return MealPlanEngine.plan(date: date,
                                   day: day,
                                   plan: planModel,
                                   profile: profile,
                                   targets: targets,
                                   sessions: sessions,
                                   fuels: fuels,
                                   skipped: skipped,
                                   iron: iron,
                                   now: now)
    }
}
