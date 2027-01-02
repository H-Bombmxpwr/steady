import SwiftUI
import SwiftData

/// The day, in the order it happens.
///
/// Every other screen in the app answers "how am I doing?" — a total, a
/// remainder, a ring. This one answers "what am I doing next?", which is the
/// question people actually have at nine in the morning. Meals and sessions
/// share one column in clock order, each meal carrying its own target rather
/// than a share of an abstract daily number, and the whole thing re-plans
/// itself the moment the day stops going to plan.
struct DayPlanView: View {
    @AppStorage("labs.enabled") private var labsEnabled = false
    @Environment(\.modelContext) private var context
    @Environment(\.openWorkout) private var openWorkout
    @StateObject private var weather = WeatherService.shared
    var plan: Plan
    var profile: UserProfile

    /// The day another screen asked for.
    var request: DayRequest?

    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var showLog = false
    @State private var recovery = Recovery()
    /// Planned meals already asked about ("Ate this instead?") and put off.
    @AppStorage("dayplan.instead.notyet") private var notYet = ""

    @State private var expanded: Set<String> = []
    @State private var showShapeSheet = false
    @State private var foodEntry: FoodEntryRequest?
    @State private var ideasRequest: MealIdeasRequest?
    @State private var fuelDetail: FuelingPlan?
    @State private var sweatTest = false
    @State private var fueling: FuelRequest?
    @State private var recorded: WorkoutLog?
    /// A logged meal opened for its full detail, so the plan doesn't have to
    /// hand you off to the Today screen to answer "what did I eat there?".
    @State private var mealDetail: MealDetailRequest?

    // Food planning: what's chosen for each meal, and what it needs next.
    @Query(sort: \MealAssignment.createdAt) private var allAssignments: [MealAssignment]
    @Query private var sessions: [PrepSession]
    @Query private var batches: [PreparedBatch]
    @State private var foodDestination: FoodDestination?
    /// The empty meal Discover was opened to fill.
    @State private var discovering: MealPickTarget?
    @State private var logging: MealAssignment?
    @State private var detailAssignment: MealAssignment?
    @State private var cooking: PrepSession?
    @State private var foodError: String?

    private var foodStore: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    /// Planned food for the date on screen. Quick "log now" picks from Meal
    /// Ideas are already ordinary logs and aren't shown twice.
    private var dayAssignments: [MealAssignment] {
        let cal = Calendar.current
        return allAssignments.filter { cal.isDate($0.date, inSameDayAs: date) && !$0.occurrenceKey.hasPrefix("now-") }
    }

    private func assignment(for target: MealPlanEngine.MealTarget) -> MealAssignment? {
        let key = FoodOccurrence.key(for: target)
        let mine = dayAssignments.filter { $0.occurrenceKey == key }
        return mine.first { $0.status == .planned } ?? mine.last
    }

    private var day: DayLog { ensureDay(plan: plan, date: date) }

    private var cyclePhase: CyclePhase? {
        guard profile.cycleTracking else { return nil }
        return CycleEngine.status(entries: plan.cycles, on: date)?.phase
    }

    /// Whether this screen talks about fuelling at all.
    ///
    /// Carbs per hour, fluid per hour, sodium, the mid-session line — that is
    /// the language of a training block, and it is noise on a screen whose job
    /// is a calorie deficit. Someone in weight loss who rides on Saturday wants
    /// to know the ride happened and what it cost, not what to drink during
    /// it, unless they've linked a training plan.
    private var showsFueling: Bool { plan.showsFueling(profile) }

    // MARK: Cached day plan
    //
    // `MealPlanEngine.plan` walks the whole day — slots, roles, locking,
    // allocation — and `CalorieEngine.targets` walks history behind it. Both
    // used to run on *every* body pass: expanding a meal, opening a sheet, a
    // keystroke in the weight field. That is what made logging from this screen
    // feel heavy. Neither result changes unless something the day is built from
    // changes, so they're computed once per real change and reused.

    private struct PlanCache {
        let key: String
        let targets: DailyTargets
        let plan: MealPlanEngine.DayPlan
        var bedtime: Bedtime?
        var mealTimes: [EatingRhythm.Drift] = []
    }

    @State private var cache: PlanCache?
    /// Bumped every minute while today's plan is on screen. The plan
    /// depends on the clock — meals that have passed lock, a workout whose
    /// slot went by unlogged moves to now — so the cache key carries the
    /// quarter-hour, and this is what makes the view look at it again.
    @State private var clockTick = 0
    @State private var drag: TimelineDrag?
    @State private var dayDrop = DayDrop()
    /// The other days the workout being dragged can go to.
    @State private var dropDays: [Date] = []
    @State private var editing: SessionRequest?
    @State private var moving: SessionRequest?
    @State private var editingLog: LogRequest?
    /// A finished coach's session being rated.
    @State private var feeling: WorkoutLog?
    /// Letting go of a dragged row isn't a tap on it.
    @State private var droppedAt = Date.distantPast

    /// Everything the plan is built from, cheaply. Counts and totals rather
    /// than the objects themselves — a food edited in place still moves the
    /// calorie total, which is what the plan reads.
    private var planSignature: String {
        let d = day
        var parts: [String] = []
        parts.append(String(Int(date.timeIntervalSince1970)))
        parts.append(String(d.foods.count))
        parts.append(String(d.foodCalories))
        parts.append(String(d.foodProtein))
        parts.append(String(Int(d.totalFacts.carbsGrams.rounded())))
        parts.append(String(d.workouts.count))
        parts.append(String(d.workoutMinutes))
        parts.append(String(Int(((d.weight ?? 0) * 10).rounded())))
        parts.append(d.skippedMealsRaw.sorted().joined(separator: ","))
        parts.append(d.bigMealRaw ?? "")
        parts.append(d.skippedWorkoutsRaw.sorted().joined(separator: ","))
        parts.append(d.movedTimesRaw.sorted().joined(separator: ","))
        parts.append(String(d.wakeHour ?? -1))
        parts.append(String(d.wakeMinute ?? -1))
        // The sessions themselves, not a count: a coach moving Thursday's ride
        // an hour changes nothing you can count. Tomorrow's too, for bedtime.
        for offset in 0...1 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: date) else { continue }
            parts.append(plan.allSessions(on: day)
                .map { "\($0.skipKey)@\($0.hour):\($0.minute)/\($0.minutes)/\($0.intensity.rawValue)/\($0.name)/\($0.category.rawValue)/\($0.isEdited)/\($0.calendarHas?.timeIntervalSince1970 ?? 0)" }.joined(separator: ","))
        }
        parts.append("\(plan.sleepGoalHours)")
        parts.append(String(plan.days.count))
        // The meal schedule is the first thing the plan is built from, and it
        // was the one thing missing here — so switching a meal off in "my
        // usual meal times", or moving one, left this screen serving the
        // cached plan it built before you changed anything. The toggle worked;
        // nothing downstream was told. Counts won't do it: enabling a meal
        // leaves the count alone, so the fingerprint has to be the contents.
        parts.append(plan.mealSlots
            .sorted { $0.orderIndex < $1.orderIndex }
            .map { "\($0.mealRaw)\($0.enabled ? "+" : "-")\($0.minutesOfDay)@\(Int(($0.share * 100).rounded()))\($0.customName ?? "")" }
            .joined(separator: ","))
        if let w = weather.effective {
            parts.append(String(Int(w.tempF)) + "-" + String(Int(w.humidityPercent)))
        }
        parts.append(cyclePhase?.rawValue ?? "")
        parts.append(profile.mode.rawValue)
        // Blood results place the iron meal, and only with the switch on.
        if labsEnabled, let iron = plan.latestIronLabs {
            parts.append("iron\(iron.date.timeIntervalSince1970)/\(iron.ferritin ?? -1)/\(iron.hemoglobin ?? -1)/\(iron.transferrinSaturation ?? -1)")
        }
        // Workout times and starts too, not just the count: a log moved to
        // when it really happened moves the meals around it.
        parts.append(d.workouts.map { "\($0.minutesOfDay)/\($0.recordedCalories ?? 0)/\($0.recordedHeartRate ?? 0)/\($0.recordedMiles ?? 0)" }.sorted().joined(separator: ","))
        // Same for food: moving a meal to when it was eaten changes no count
        // or total, so without the times here the plan kept its cached shape.
        parts.append(d.foods
            .map { "\($0.meal?.rawValue ?? $0.workoutKey ?? "-")@\(Int($0.occurredAt.timeIntervalSince1970 / 60))" }
            .sorted().joined(separator: ","))
        _ = clockTick   // read, so the tick re-evaluates this; the key only moves per quarter-hour
        if Calendar.current.isDateInToday(date) {
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
            parts.append("t\(((c.hour ?? 0) * 60 + (c.minute ?? 0)) / 15)")
        }
        return parts.joined(separator: "|")
    }

    private var targets: DailyTargets {
        if let cache, cache.key == planSignature { return cache.targets }
        return computeTargets()
    }

    private var dayPlan: MealPlanEngine.DayPlan {
        if let cache, cache.key == planSignature { return cache.plan }
        return computePlan(targets: computeTargets())
    }

    private func computeTargets() -> DailyTargets {
        CalorieEngine.targets(profile: profile, plan: plan, on: date,
                              weather: isToday ? weather.effective : nil, cyclePhase: cyclePhase)
    }

    private func computePlan(targets: DailyTargets) -> MealPlanEngine.DayPlan {
        MealPlanEngine.plan(for: date, day: day, plan: plan, profile: profile,
                            targets: targets, weather: isToday ? weather.effective : nil,
                            cyclePhase: cyclePhase, usesLabs: labsEnabled)
    }

    /// Rebuild the cache when — and only when — the day actually changed.
    private func refreshCache(force: Bool = false) {
        let key = planSignature
        guard force || cache?.key != key else { return }
        let t = computeTargets()
        cache = PlanCache(key: key, targets: t, plan: computePlan(targets: t),
                          bedtime: date >= Calendar.current.startOfDay(for: Date()) ? plan.bedtime(on: date, profile: profile, sleep: isToday ? .saved : SleepWeek(wakes: SleepWeek.saved.wakes)) : nil,
                          mealTimes: isToday ? plan.mealTimeOffers() : [])
    }

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    var body: some View {
        NavigationStack { content }
    }

    private struct SessionRequest: Identifiable { let id = UUID(); let session: TrainingSession }
    private struct LogRequest: Identifiable { let id = UUID(); let log: WorkoutLog; let canRename: Bool }

    @ViewBuilder
    private var content: some View {
        Group {
            ScrollViewReader { proxy in
                ScrollView {
                    dayStack(proxy: proxy).padding()
                }
                .overlay(alignment: .bottom) { if !dropDays.isEmpty { DayDropBar(days: dropDays, drop: dayDrop) } }
                .refreshesAllData(plan: plan, profile: profile) { refreshCache(force: true) }
                .keyboardDoneButton()
                .onAppear {
                    refreshCache()
                    if request == nil { scrollToNow(plan: dayPlan, proxy: proxy) }
                }
                .onChange(of: request?.id, initial: true) { show(request, proxy: proxy) }
                .onChange(of: planSignature) { old, new in
                    refreshCache()
                    // Same day, different plan: tell the reminders, widgets and
                    // calendar. Looking at another day isn't a change.
                    if old.prefix(while: { $0 != "|" }) == new.prefix(while: { $0 != "|" }) {
                        PlanCopies.updateSoon(plan: plan, profile: profile)
                    }
                }
                .task(id: isToday) {
                    guard isToday else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        clockTick += 1
                    }
                }
            }
            .brandBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Settings lives on the dashboard — one gear, one place, rather
                // than the same button repeated on every tab.
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.tap()
                        showShapeSheet = true
                    } label: {
                        Label("Adjust", systemImage: "slider.horizontal.3")
                            .font(.headline)
                    }
                    .accessibilityIdentifier("dayplan.adjust")
                }
                // What happened, beside what's planned: water, weight, photos.
                if date <= Date() {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showLog = true } label: {
                            Label("Log", systemImage: "square.and.pencil").font(.headline)
                        }
                        .accessibilityIdentifier("dayplan.log")
                    }
                }
                // Meal planning, groceries, prep and recipes: one compact menu,
                // so someone who only logs food sees nothing new on the screen.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { foodDestination = .plan } label: { Label("Plan meals", systemImage: "calendar.badge.plus") }
                        Button { foodDestination = .groceries } label: { Label("Groceries", icon: "cart") }
                        Button { foodDestination = .prep } label: { Label("Prep & leftovers", icon: "frying.pan") }
                        Button { foodDestination = .discover } label: { Label("Discover", systemImage: "safari") }
                        Button { foodDestination = .library } label: { Label("Saved meals & recipes", icon: "book.closed") }
                    } label: {
                        Label("Food", icon: "fork.knife.circle")
                            .font(.headline)
                    }
                    .accessibilityIdentifier("dayplan.food")
                }
            }
            .navigationDestination(isPresented: $showLog) {
                DayDetailView(plan: plan, profile: profile, date: date)
            }
            .sheet(isPresented: $showShapeSheet) {
                DayShapeSheet(plan: plan, day: day)
            }
            .sheet(item: $foodEntry) { request in
                NavigationStack {
                    FoodSearchView(day: day, meal: request.meal)
                }
                .themedRoot()
            }
            .sheet(item: $ideasRequest) { request in
                MealIdeasView(day: day,
                              targets: targets,
                              labs: labSnapshot,
                              preferences: FoodPreferences(plan: plan),
                              meal: request.target.meal,
                              brief: request.brief,
                              plan: plan,
                              target: request.pick)
                    .themedRoot()
            }
            .sheet(item: $discovering) { target in
                NavigationStack { DiscoverView(plan: plan, profile: profile, target: target) }.themedRoot()
            }
            .sheet(item: $foodDestination) { destination in
                FoodDestinationView(destination: destination, plan: plan, profile: profile, startDate: date)
            }
            .sheet(item: $logging) { assignment in
                LogPlannedMealSheet(assignment: assignment, plan: plan).themedRoot()
            }
            .sheet(item: $detailAssignment) { assignment in
                NavigationStack { PlannedMealDetailView(assignment: assignment, plan: plan, profile: profile) }
                    .themedRoot()
            }
            .sheet(item: $cooking) { session in
                FinishCookingSheet(session: session, plan: plan).themedRoot()
            }
            .alert("Couldn't do that", isPresented: Binding(get: { foodError != nil }, set: { if !$0 { foodError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(foodError ?? "") }
            .sheet(item: $mealDetail) { request in
                NavigationStack {
                    MealDetailView(day: day, meal: request.meal,
                                   label: request.label, icon: request.meal.icon)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") { mealDetail = nil }
                            }
                        }
                }
                .themedRoot()
            }
            .sheet(item: $recorded) { WorkoutRecordingView(log: $0, date: date).themedRoot() }
            .sheet(item: $feeling) { done in
                EffortSheet(log: done, coach: CoachDesk.shared.coach?.status.name ?? "your coach") {
                    try? context.save()
                    SocialService.shared.publishSoon(plan: plan, profile: profile)
                }
            }
            .sheet(item: $fueling) { WorkoutFuelSheet(plan: plan, day: day, request: $0) }
            .sheet(item: $editing) { e in
                PlannedWorkoutFormView(plan: plan, date: date, editing: e.session) { name, undo in planChanged("Changed \(name)", undo: undo) }
            }
            .sheet(item: $moving) { m in
                MoveSessionSheet(plan: plan, name: m.session.name, from: date) { moveSession(m.session, to: $0) }
            }
            .sheet(item: $editingLog) { EditLoggedWorkoutView(plan: plan, day: day, log: $0.log, canRename: $0.canRename) }
            .sheet(isPresented: $sweatTest) { NavigationStack { SweatTestView(plan: plan) }.themedRoot() }
            .sheet(item: $fuelDetail) { detail in
                NavigationStack {
                    Form { FuelPlanBreakdown(plan: detail, sweatPlan: plan) }
                        .themedForm()
                        .navigationTitle("Fueling")
                        .navigationBarTitleDisplayMode(.inline)
                }
                .themedRoot()
            }
            .task { await weather.refreshIfNeeded() }
            .task { if TrainingCoach.shows(profile) { recovery = await HealthKitService.shared.recovery(days: 30) } }
        }
    }

    /// The day itself. Pulled out of `content` because the whole screen in one
    /// expression is past what the type-checker will sit through.
    @ViewBuilder
    private func dayStack(proxy: ScrollViewProxy) -> some View {
        let today = dayPlan
        let log = day
        VStack(alignment: .leading, spacing: 14) {
            dayHeader(today)

            RaceDayNote(plan: plan, profile: profile, dates: [date], showsFood: true)

            if let iron = today.iron, iron.isActionable {
                IronCard(finding: iron, day: log, profile: profile)
            }

            ForEach(advisories(today), id: \.self) { advisory in
                AdvisoryRow(text: advisory)
            }

            if isToday {
                let tasks = foodStore.agenda()
                if !tasks.isEmpty {
                    FoodTasksCard(items: tasks, onAct: act, onOpenPrep: { foodDestination = .prep })
                }
            }

            if let offers = cache?.mealTimes, !offers.isEmpty {
                MealTimeOffers(plan: plan, drifts: offers) { refreshCache(force: true) }
                    .padding(14)
                    .panel(radius: 14)
            }

            NightRow(plan: plan, date: date, showsRecovery: profile.mode == .athlete)

            if today.items.contains(where: canMove) { DragTip(text: "Hold a row with this mark, then drag it to another time. Drop a workout at the bottom to change its day.") }

            timeline(today, log: log, proxy: proxy)

            if let bed = cache?.bedtime { BedtimeRow(bedtime: bed, goal: plan.sleepGoalHours) }

            unplacedFood(today)

            // Weight lives under the day, not over it: opening this screen
            // should land you on the plan, and the weigh-in is something you
            // come back to, not something you have to scroll past.
            if profile.mode == .weightLoss {
                // Fresh state per day — the field holds the day it was built for.
                DayWeightCard(plan: plan, day: log, date: date).id(date)
            }

            footerNote(today)
        }
    }

    /// Leaves the phone with a restaurant search, so only with the switch on.
    private var labSnapshot: AIFoodEstimator.LabSnapshot? {
        guard labsEnabled, profile.showsGeneralHealth || profile.mode == .athlete else { return nil }
        let iron = IronCoach.evaluate(labs: plan.latestIronLabs, sex: profile.sex)
        return AIFoodEstimator.LabSnapshot(labs: plan.latestLabs ?? plan.latestIronLabs, iron: iron)
    }

    // MARK: - Header

    private func dayHeader(_ p: MealPlanEngine.DayPlan) -> some View {
        Card(tint: Theme.foodTint) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button {
                        shift(by: -1)
                    } label: {
                        Image(systemName: "chevron.left").font(.headline)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous day")

                    Spacer()
                    VStack(spacing: 1) {
                        Text(isToday ? "Today" : date.formatted(.dateTime.weekday(.wide)))
                            .font(.title3.bold())
                        if isToday {
                            Text(date.formatted(.dateTime.month().day()))
                                .font(.caption)
                                .foregroundStyle(Theme.textDim)
                        } else {
                            Button("\(date.formatted(.dateTime.month().day())) · Back to today") { go(to: Date()) }
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                                .accessibilityIdentifier("dayplan.backToToday")
                        }
                    }
                    Spacer()

                    Button {
                        shift(by: 1)
                    } label: {
                        Image(systemName: "chevron.right").font(.headline)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next day")
                }

                Text(p.headline)
                    .font(.headline)
                    .foregroundStyle(Theme.foodTint)

                Text(p.subhead)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if isToday, let advice = TrainingCoach.read(plan: plan, profile: profile, recovery: recovery)?.advice, advice.aboutToday {
                    Label {
                        Text("\(Text(advice.title).bold()). \(advice.line)")
                    } icon: { Image(icon: DashCard.form.icon) }
                        .font(.footnote)
                        .foregroundStyle(FormCard.tint(advice.mood))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dayplan.advice")
                }

                Divider().opacity(0.4)

                HStack(spacing: 14) {
                    macroStat("\(p.targets.carbGrams ?? derivedCarbs(p))", p.targets.netCarbs ? "g net carbs" : "g carbs", Theme.foodTint)
                    macroStat("\(p.targets.proteinGrams)", "g protein", Theme.workoutTint)
                    macroStat("\(p.targets.fatGrams ?? derivedFat(p))", "g fat", Theme.alcoholTint)
                    if p.duringSessionCarbs > 0, showsFueling {
                        macroStat("\(p.duringSessionCarbs)", "g mid-session", Theme.waterTint)
                    }
                    Spacer()
                }

                if day.hasDayShapeChanges {
                    Button {
                        Haptics.tap()
                        day.resetDayShape()
                    } label: {
                        Label("Back to the normal day", systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func derivedCarbs(_ p: MealPlanEngine.DayPlan) -> Int {
        Int(MealPlanEngine.resolveMacros(targets: p.targets,
                                         bodyweightLbs: plan.currentWeight).carbs.rounded())
    }

    private func derivedFat(_ p: MealPlanEngine.DayPlan) -> Int {
        Int(MealPlanEngine.resolveMacros(targets: p.targets,
                                         bodyweightLbs: plan.currentWeight).fat.rounded())
    }

    private func macroStat(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.headline).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - Timeline

    private func timeline(_ p: MealPlanEngine.DayPlan, log: DayLog,
                          proxy: ScrollViewProxy) -> some View {
        let drift = foodStore.driftNotes(on: date, targets: p.items.compactMap {
            if case .meal(let m) = $0 { return m } else { return nil }
        })
        let now = isToday ? Self.minutesNow : nil
        // After everything that has started.
        let nowIndex = now.map { n in p.items.firstIndex { $0.minutesOfDay > n } ?? p.items.count }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(p.items.enumerated()), id: \.element.id) { index, item in
                if index == nowIndex { NowLine().id(Self.nowID) }
                TimelineRow(isFirst: index == 0,
                            isLast: index == p.items.count - 1,
                            item: item,
                            isPast: now.map { Self.end(of: item) <= $0 } ?? false && !expanded.contains(item.id) && !asks(item),
                            draggedTo: drag?.id == item.id ? drag?.minutes : nil,
                            canMove: canMove(item)) {
                    switch item {
                    case .meal(let target):
                        MealPlanRow(target: target,
                                    planned: plannedLine(for: target, drift: drift),
                                    dish: assignment(for: target)?.title,
                                    asks: assignment(for: target).map(needsAnswer) ?? false,
                                    onLogDish: assignment(for: target).flatMap { a in a.status == .planned ? { logging = a } : nil },
                                    logged: log.foods(for: target.meal),
                                    isExpanded: expanded.contains(target.id),
                                    onToggle: { toggle(target.id) },
                                    onLog: { foodEntry = FoodEntryRequest(meal: target.meal) },
                                    onIdeas: { openIdeas(target, in: p) },
                                    onDiscover: { discovering = pick(for: target, in: p) },
                                    onSkip: { skip(target) },
                                    onDetails: { mealDetail = MealDetailRequest(meal: target.meal,
                                                                                label: target.label) })
                    case .session(let block):
                        SessionPlanRow(block: block,
                                       recorded: recordedLog(block, log), date: date,
                                       canTap: { drag == nil && Date().timeIntervalSince(droppedAt) > 0.4 },
                                       showsFueling: showsFueling,
                                       weekday: date.formatted(.dateTime.weekday(.wide)),
                                       check: checkState(block, log: log),
                                       onCheck: { toggleCheck(block) },
                                       onOpen: canOpen(block) ? { open(block) } : nil,
                                       onRecording: recordedLog(block, log).map { found in { recorded = found } },
                                       onEdit: editAction(block, log),
                                       onMove: plan.canMove(block.session) ? { moving = SessionRequest(session: booked(block)) } : nil,
                                       onUseCalendar: block.session.isEdited && !block.session.completed ? { useCalendar(block) } : nil,
                                       onDetail: { fuelDetail = block.fuel },
                                       onSweatTest: { sweatTest = true },
                                       fuelTaken: taken(block, log),
                                       onFuel: profile.mode == .athlete && !block.isSkipped
                                           ? { fueling = FuelRequest(session: block.session, target: block.fuel) } : nil,
                                       effort: coachLog(block, log)?.effort,
                                       onEffort: coachLog(block, log).map { found in { feeling = found } },
                                       onToggleSkip: { toggleSkip(block) },
                                       onDeleteSeries: block.session.origin == .schedule
                                           ? { deleteSeries(block) } : nil,
                                       onDelete: [.planned, .logged].contains(block.session.origin)
                                           ? { deleteOne(block) } : nil)
                    }
                }
                .offset(y: drag?.id == item.id ? drag?.offset ?? 0 : 0)
                .zIndex(drag?.id == item.id ? 1 : 0)
                .gesture(HoldToDrag(isEnabled: canMove(item)) { phase, at in dragged(item, phase, at) })
                .accessibilityActions {
                    if canMove(item) {
                        Button("Move 15 minutes earlier") { move(item, to: item.minutesOfDay - 15) }
                        Button("Move 15 minutes later") { move(item, to: item.minutesOfDay + 15) }
                    }
                }
                .id(item.id)
            }
            if nowIndex == p.items.count, !p.items.isEmpty { NowLine().id(Self.nowID) }
        }
        .coordinateSpace(.named(HoldToDrag.space))
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { dayDrop.origin = $0 }
    }

    /// The log of a finished session a coach set, which they'd like to hear about.
    private func coachLog(_ block: MealPlanEngine.SessionBlock, _ log: DayLog) -> WorkoutLog? {
        block.session.fromCoach && block.session.completed ? log.workoutLog(for: block.session) : nil
    }

    private static let nowID = "now"

    private static var minutesNow: Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private static func end(of item: MealPlanEngine.Item) -> Int {
        if case .session(let s) = item { return s.endMinutesOfDay }
        return item.minutesOfDay
    }

    // MARK: - Moving things

    private func asks(_ item: MealPlanEngine.Item) -> Bool {
        guard case .meal(let m) = item, let a = assignment(for: m) else { return false }
        return needsAnswer(a)
    }

    /// What's still a plan can be moved, and so can when a meal was eaten.
    /// A finished workout is where it happened, and an invented snack follows
    /// the session it belongs to.
    private func canMove(_ item: MealPlanEngine.Item) -> Bool {
        switch item {
        case .meal(let m): !m.skipped && !m.isSynthetic
        case .session(let s): !s.isSkipped && !s.session.completed
        }
    }

    private func dragged(_ item: MealPlanEngine.Item, _ phase: HoldToDrag.Phase, _ at: CGPoint) {
        let y = at.y
        switch phase {
        case .began:
            Haptics.soft()
            withAnimation(.spring(response: 0.25)) {
                drag = TimelineDrag(id: item.id, from: y, start: item.minutesOfDay, y: y)
                if case .session(let s) = item, plan.canMove(s.session) { dropDays = daysAround }
            }
        case .moved:
            let before = drag?.minutes
            drag?.y = y
            if drag?.minutes != before { Haptics.selection() }
            if !dropDays.isEmpty { dayDrop.moved(to: at) }
        case .ended:
            droppedAt = Date()
            // Not before: the tip going would move the timeline under the finger.
            defer { DragTip.learned() }
            let target = drag?.minutes, day = dayDrop.end()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                drag = nil
                dropDays = []
                if let day, case .session(let s) = item {
                    moveSession(booked(s), to: day)
                } else if let target, target != item.minutesOfDay { move(item, to: target) }
            }
        case .cancelled:
            _ = dayDrop.end()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                drag = nil
                dropDays = []
            }
        }
    }

    /// The day before and the day after, never the past.
    private var daysAround: [Date] {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        return [-1, 1].compactMap { cal.date(byAdding: .day, value: $0, to: date) }.filter { $0 >= today }
    }

    /// As booked, not where an overdue session has slid to on the timeline.
    private func booked(_ block: MealPlanEngine.SessionBlock) -> TrainingSession {
        plan.bookedSessions(on: date).first { $0.skipKey == block.session.skipKey } ?? block.session
    }

    private func moveSession(_ session: TrainingSession, to: Date) {
        let to = Calendar.current.startOfDay(for: to)
        let undo = plan.trainingRestore(for: [date, to])
        guard plan.move(session, from: date, to: to) else { return }
        planChanged("\(session.name) moved to \(to.formatted(.dateTime.weekday(.wide)))", undo: undo)
    }

    private func useCalendar(_ block: MealPlanEngine.SessionBlock) {
        let has = plan.plannedWorkouts(on: date).first { $0.externalID == block.session.skipKey }?.edits?.calendar.date ?? date
        let undo = plan.trainingRestore(for: Array(Set([date, has])))
        guard plan.useCalendarVersion(block.session, on: date) != nil else { return }
        planChanged("\(block.session.name) is as the calendar has it", undo: undo)
    }

    /// Everything that copies the plan hears about it, and again if it's undone.
    private func planChanged(_ text: String, undo: @escaping () -> Void) {
        func save() {
            try? context.save()
            refreshCache(force: true)
            PlanCopies.updateSoon(plan: plan, profile: profile)
        }
        save()
        Haptics.success()
        UndoCenter.shared.add(.plan, name: text) { undo(); save() }
    }

    /// A finished one is a log, and anything still to come is a plan.
    private func editAction(_ block: MealPlanEngine.SessionBlock, _ log: DayLog) -> (() -> Void)? {
        if block.session.completed {
            guard let done = log.workoutLog(for: block.session)
                    ?? log.workouts.first(where: { "logged-\($0.persistentModelID.hashValue)" == block.session.id }) else { return nil }
            return { editingLog = LogRequest(log: done, canRename: block.session.origin == .logged) }
        }
        let session = booked(block)
        return plan.canEdit(session) ? { editing = SessionRequest(session: session) } : nil
    }

    private func move(_ item: MealPlanEngine.Item, to minutes: Int) {
        let log = day
        var to = min(max(minutes, 0), 23 * 60 + 45)
        switch item {
        case .meal(let m):
            if m.hasLoggedFood {
                // Food that's been eaten was eaten by now.
                if isToday { to = min(to, Self.minutesNow) }
                if let time = Calendar.current.date(byAdding: .minute, value: to, to: date) { log.setMealTime(m.meal, to: time) }
            }
            log.setMovedTime(DayLog.moveKey(m.meal), to: to)
        case .session(let s):
            log.setMovedTime(DayLog.moveKey(session: s.session.skipKey), to: to)
        }
        Haptics.success()
    }

    /// Something about the planned dish wants an answer, so the row shows it
    /// without being opened.
    private func needsAnswer(_ a: MealAssignment) -> Bool {
        !eatenInstead(of: a).isEmpty || (a.storage == .freezer && foodStore.readiness(a).state == .thawPlanned)
    }

    private func recordedLog(_ block: MealPlanEngine.SessionBlock, _ log: DayLog?) -> WorkoutLog? {
        guard block.session.recorded != nil else { return nil }
        let done = (log?.workouts ?? []).filter { $0.recorded != nil }
        return done.min { abs($0.minutesOfDay - block.minutesOfDay) < abs($1.minutesOfDay - block.minutesOfDay) }
    }

    /// The fuelling engine's advisories are about heat, sweat rate and carb
    /// ceilings. Outside athlete mode they're answering a question nobody on
    /// this screen asked, so only the day's own notes survive.
    private func advisories(_ p: MealPlanEngine.DayPlan) -> [String] {
        guard !showsFueling else { return p.advisories }
        let fuelNotes = Set(p.sessions.flatMap { $0.fuel.advisories })
        return p.advisories.filter { !fuelNotes.contains($0) }
    }

    /// The carbs/protein/fat this meal is aiming at, handed to the AI so a
    /// suggestion is judged against this meal rather than the day.
    private func brief(for target: MealPlanEngine.MealTarget,
                       in p: MealPlanEngine.DayPlan) -> AIFoodEstimator.MealBrief {
        let nextSession = p.sessions.first { $0.minutesOfDay >= target.minutesOfDay }
        return AIFoodEstimator.MealBrief(
            label: target.label,
            calories: target.calories,
            carbGrams: target.carbGrams,
            proteinGrams: target.proteinGrams,
            fatGrams: target.fatGrams,
            role: target.role == .normal ? nil : target.role.rawValue.lowercased(),
            minutesBeforeSession: target.role == .preWorkout
                ? nextSession.map { max(0, $0.minutesOfDay - target.minutesOfDay) }
                : nil)
    }

    // MARK: - Planned food

    private func openIdeas(_ target: MealPlanEngine.MealTarget, in p: MealPlanEngine.DayPlan) {
        ideasRequest = MealIdeasRequest(target: target, brief: brief(for: target, in: p), pick: pick(for: target, in: p))
    }

    /// This meal, as somewhere to put food.
    private func pick(for target: MealPlanEngine.MealTarget, in p: MealPlanEngine.DayPlan) -> MealPickTarget {
        let b = brief(for: target, in: p)
        return MealPickTarget(slot: PlannedMealSlot(
            date: date, meal: target.meal, occurrenceKey: FoodOccurrence.key(for: target), label: target.label,
            minutesOfDay: target.minutesOfDay, role: b.role, calories: target.calories,
            proteinGrams: target.proteinGrams, carbGrams: target.carbGrams, fatGrams: target.fatGrams,
            remainingCalories: max(0, target.calories - target.eatenCalories),
            isWorkDay: plan.foodPlanning.isWorkDay(date), isPast: target.isLocked,
            minutesBeforeSession: b.minutesBeforeSession))
    }

    private func plannedLine(for target: MealPlanEngine.MealTarget, drift: [String: String]) -> AnyView? {
        guard let a = assignment(for: target) else { return nil }
        let p = dayPlan
        return AnyView(PlannedMealLine(
            assignment: a, readiness: foodStore.readiness(a), driftNote: drift[a.uid],
            tint: target.meal.color,
            eatenInstead: eatenInstead(of: a),
            onNotYet: { notYet = (notYet.split(separator: ",").suffix(50) + [Substring(a.uid)]).joined(separator: ",") },
            onLog: { logging = a },
            onChange: { openIdeas(target, in: p) },
            onOpen: { detailAssignment = a },
            onUndo: { run { try foodStore.undoLog(a) } },
            onRelease: { status, someoneElse in
                run { status == .planned ? try foodStore.reopen(a) : try foodStore.release(a, as: status, someoneElseAte: someoneElse) }
            },
            onMoveTomorrow: { moveToTomorrow(a) },
            onRemove: { run { try foodStore.remove(a) } },
            onThaw: { run { try foodStore.thaw(a) } },
            onPack: { run { try foodStore.pack(a) } }))
    }

    /// Food logged at this meal that isn't the planned dish. Only the person
    /// knows whether it replaced the plan or came with it, so they're asked.
    private func eatenInstead(of a: MealAssignment) -> [String] {
        guard a.status == .planned, date <= Date(), !notYet.split(separator: ",").contains(Substring(a.uid)) else { return [] }
        return day.foods(for: a.meal).filter { $0.planningOpID == nil }.map(\.name)
    }

    /// Food planned for a meal that isn't on today's plan any more (the
    /// schedule changed, or a training slot moved). It's kept, not lost.
    @ViewBuilder
    private func unplacedFood(_ p: MealPlanEngine.DayPlan) -> some View {
        let keys = Set(p.items.compactMap { item -> String? in
            if case .meal(let m) = item { return FoodOccurrence.key(for: m) } else { return nil }
        })
        let stray = dayAssignments.filter { !keys.contains($0.occurrenceKey) && $0.status == .planned }
        if !stray.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Planned food without a meal today", icon: "tray.full")
                    .font(.caption.bold()).foregroundStyle(Theme.textDim)
                ForEach(stray) { a in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).font(.subheadline.weight(.semibold))
                            Text("Was \(a.label.lowercased()) · \(a.portionLine)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu("Move") {
                            ForEach(p.items.compactMap { item -> MealPlanEngine.MealTarget? in
                                if case .meal(let m) = item, !m.skipped { return m } else { return nil }
                            }) { t in
                                Button(t.label) {
                                    run { try foodStore.move(a, to: date, meal: t.meal, occurrenceKey: FoodOccurrence.key(for: t), label: t.label) }
                                }
                            }
                        }
                        .font(.caption.bold())
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        }
    }

    private func moveToTomorrow(_ a: MealAssignment) {
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: a.date) else { return }
        let targets = FoodPlanningContextBuilder.mealTargets(on: next, plan: plan, profile: profile)
        let t = targets.first { FoodOccurrence.key(for: $0.target) == a.occurrenceKey }?.target
            ?? targets.first { $0.target.meal == a.meal }?.target
        run {
            try foodStore.move(a, to: next, meal: t?.meal ?? a.meal,
                               occurrenceKey: t.map(FoodOccurrence.key(for:)) ?? a.occurrenceKey,
                               label: t?.label ?? a.label)
        }
    }

    private func act(_ item: PrepAgendaItem) {
        switch item.kind {
        case .shop: foodDestination = .groceries
        case .cook: cooking = sessions.first { $0.uid == item.targetID }
        case .thaw:
            if let a = allAssignments.first(where: { $0.uid == item.targetID }) { run { try foodStore.thaw(a) } }
        case .pack:
            if let a = allAssignments.first(where: { $0.uid == item.targetID }) { run { try foodStore.pack(a) } }
        case .attention: foodDestination = .prep
        }
    }

    private func run(_ change: () throws -> Void) {
        do {
            try withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { try change() }
            Haptics.success()
        } catch {
            foodError = error.localizedDescription
        }
    }

    private func footerNote(_ p: MealPlanEngine.DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Meals add up to \(p.plannedCalories) cal\(p.duringSessionCarbs > 0 && showsFueling ? " — the other \(p.duringSessionCarbs * 4) goes in during training" : "").")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
        .padding(.horizontal, 4)
    }

    // MARK: - Actions

    private func toggle(_ id: String) {
        guard drag == nil, Date().timeIntervalSince(droppedAt) > 0.4 else { return }
        Haptics.tap()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    /// Calling a session off re-plans the whole day around it, not just the
    /// timeline row: the budget loses its burn, the carb band steps down, and
    /// the pre-session and recovery meals stop being pre-session and recovery
    /// meals.
    private func toggleSkip(_ block: MealPlanEngine.SessionBlock) {
        Haptics.success()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            day.setWorkoutSkipped(block.session.skipKey, !block.isSkipped)
        }
    }

    /// What tapping a session offers: check it off, take that back, or
    /// neither (logged in full, or the day hasn't come yet).
    private func checkState(_ block: MealPlanEngine.SessionBlock, log: DayLog) -> SessionPlanRow.Check {
        if log.isCheckedOff(block.session) { return .done }
        if block.session.completed || date > Date() { return .unavailable }
        return .open
    }

    private func toggleCheck(_ block: MealPlanEngine.SessionBlock) {
        let session = booked(block)
        Haptics.success()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            day.setCheckedOff(session, !day.isCheckedOff(session))
        }
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        // A coach would like to hear how it went.
        if session.fromCoach { feeling = day.workouts.first { $0.scheduledKey == session.skipKey } }
    }

    /// Nil until something's been logged for it.
    private func taken(_ block: MealPlanEngine.SessionBlock, _ log: DayLog) -> FuelTaken? {
        guard !log.workoutFuel.isEmpty else { return nil }
        let foods = log.fuel(for: block.session, among: plan.trainedSessions(on: date))
        return foods.isEmpty ? nil : FuelTaken(foods)
    }

    private func canOpen(_ block: MealPlanEngine.SessionBlock) -> Bool {
        block.session.origin != .logged || plan.preset(named: block.session.name) != nil
    }

    private func open(_ block: MealPlanEngine.SessionBlock) {
        guard let preset = plan.presetToOpen(for: block.session) else { return }
        try? context.save()
        Haptics.tap()
        openWorkout(OpenedWorkout(preset: preset, date: date))
    }

    /// Take a weekly slot off the week for good — every future week, not
    /// just today. Its calendar events and reminders go with it.
    private func deleteSeries(_ block: MealPlanEngine.SessionBlock) {
        guard let entry = plan.schedule.first(where: { "sched-\($0.persistentModelID.hashValue)" == block.session.id })
        else { return }
        Haptics.success()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            day.setWorkoutSkipped(block.session.skipKey, false)
            plan.removeScheduleEntries([entry])
        }
        try? context.save()
        NotificationManager.rescheduleAll(plan: plan)
    }

    /// Delete a one-off: a session planned for this date, or a logged workout.
    private func deleteOne(_ block: MealPlanEngine.SessionBlock) {
        Haptics.success()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            switch block.session.origin {
            case .planned:
                if let planned = plan.plannedWorkouts.first(where: {
                    "planned-\($0.persistentModelID.hashValue)" == block.session.id
                }) {
                    plan.plannedWorkouts.removeAll { $0.persistentModelID == planned.persistentModelID }
                    context.delete(planned)
                }
            case .logged:
                if let log = day.workouts.first(where: {
                    "logged-\($0.persistentModelID.hashValue)" == block.session.id
                }) {
                    plan.removeWorkout(log, from: day)
                }
            default:
                break
            }
        }
        try? context.save()
    }

    private func skip(_ target: MealPlanEngine.MealTarget) {
        Haptics.success()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            day.setSkipped(target.meal, !target.skipped)
        }
    }

    private func shift(by days: Int) {
        Haptics.selection()
        if let next = Calendar.current.date(byAdding: .day, value: days, to: date) { go(to: next) }
    }

    private func go(to day: Date) {
        withAnimation(.easeInOut(duration: 0.2)) {
            date = Calendar.current.startOfDay(for: day)
            expanded.removeAll()
        }
    }

    /// Bring up the day another screen asked for, at the thing tapped there.
    private func show(_ request: DayRequest?, proxy: ScrollViewProxy) {
        guard let request else { return }
        showLog = false
        go(to: request.date)
        refreshCache()
        let items = dayPlan.items
        let target = items.first { item in
            switch (item, request.focus) {
            case (.session(let s), .session(let key)): s.session.skipKey == key
            case (.meal(let m), .meal(let meal)): m.meal == meal
            default: false
            }
        }
        guard let target else { return scrollToNow(plan: dayPlan, proxy: proxy) }
        if case .meal = target { expanded.insert(target.id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation { proxy.scrollTo(target.id, anchor: .center) }
        }
    }

    /// Open on what's next rather than at breakfast — by lunchtime the top of
    /// the list is history.
    private func scrollToNow(plan p: MealPlanEngine.DayPlan, proxy: ScrollViewProxy) {
        guard isToday else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        // Nothing behind you yet: the top of the day is the place to be.
        guard p.items.contains(where: { $0.minutesOfDay <= minutes }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation { proxy.scrollTo(Self.nowID, anchor: .center) }
        }
    }
}

// MARK: - Sheet payloads

private struct FoodEntryRequest: Identifiable {
    let meal: Meal
    var id: String { meal.rawValue }
}

private struct MealDetailRequest: Identifiable {
    let meal: Meal
    let label: String
    var id: String { meal.rawValue }
}

private struct MealIdeasRequest: Identifiable {
    let target: MealPlanEngine.MealTarget
    let brief: AIFoodEstimator.MealBrief
    let pick: MealPickTarget
    var id: String { target.id }
}

// MARK: - Weight

/// The weigh-in, out of the way until you want it.
///
/// This started life as a full-size card at the top of the screen and was
/// wrong twice over: the Day Plan's job is the day, and a scale reading is one
/// number. So it's a single line under the timeline — value, change, chevron —
/// that opens into a field when tapped and stays shut otherwise. The open
/// state is remembered, so anyone who does want to type here every morning
/// only opens it once.
private struct DayWeightCard: View {
    var plan: Plan
    var day: DayLog
    let date: Date

    @Environment(\.modelContext) private var context
    @AppStorage("dayplan.weight.open") private var isOpen = false
    @State private var text: String = ""
    @FocusState private var focused: Bool

    init(plan: Plan, day: DayLog, date: Date) {
        self.plan = plan
        self.day = day
        self.date = date
        _text = State(initialValue: day.weight.map {
            Units.weightField($0)
        } ?? "")
    }

    /// The most recent weigh-in at or before this day — what "no scale today"
    /// should still be able to say something about.
    private var lastKnown: (date: Date, weight: Double)? {
        plan.days
            .filter { $0.date <= date && $0.weight != nil }
            .sorted { $0.date < $1.date }
            .last
            .flatMap { d in d.weight.map { (d.date, $0) } }
    }

    private var shown: Double? { day.weight ?? lastKnown?.weight }

    private var toGo: Double? {
        guard let shown else { return nil }
        let remaining = shown - plan.goalWeight
        return remaining > 0.05 ? remaining : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if isOpen { editor }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.weightTint.opacity(0.22))
                )
        )
    }

    private var header: some View {
        Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isOpen.toggle() }
            if isOpen { focused = true }
        } label: {
            HStack(spacing: 8) {
                Image(icon: "scalemass.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.weightTint)
                Text(day.weight == nil ? "Log your weight" : "Weight")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let shown {
                    Text(Units.weight(shown))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(day.weight == nil ? Theme.textDim : .primary)
                    let delta = shown - plan.startingWeight
                    Text(Units.weightChange(delta))
                        .font(.caption)
                        .foregroundStyle(delta <= 0 ? Theme.accent : Theme.danger)
                }
                Image(icon: isOpen ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(Theme.textDim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dayplan.weight.toggle")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("—", text: $text)
                    .keyboardType(.decimalPad)
                    .focused($focused)
                    .font(Theme.readout(26))
                    .frame(maxWidth: 110)
                    .onChange(of: text) { newValue in
                        let cleaned = DayPage.sanitizeWeight(newValue)
                        if cleaned != newValue {
                            text = cleaned
                            return
                        }
                        save(Double(cleaned).map(Units.storedWeight))
                    }
                    .accessibilityIdentifier("dayplan.weight")
                Text(Units.weightUnit)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textDim)
                Spacer()
                if focused {
                    Button("Done") { focused = false }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                }
            }
            Text(subhead)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
        .onChange(of: UnitSettings.shared.weight) { text = day.weight.map(Units.weightField) ?? "" }
    }

    private var subhead: String {
        if day.weight != nil {
            if let toGo {
                return "Logged for \(dayName) · \(Units.weight(toGo)) to go to \(Units.weight(plan.goalWeight))."
            }
            return "Logged for \(dayName) — you're at or past the goal weight."
        }
        if let last = lastKnown {
            let days = max(0, last.date.days(to: date))
            let ago = days == 0 ? "earlier today"
                : (days == 1 ? "yesterday" : "\(days) days ago")
            return "Nothing on the scale for \(dayName) — last weigh-in was \(ago). Weigh in at the same time each day if you can."
        }
        return "First weigh-in goes here. Use the same scale, at the same time of day."
    }

    private var dayName: String {
        Calendar.current.isDateInToday(date)
            ? "today"
            : date.formatted(.dateTime.weekday(.wide))
    }

    private func save(_ value: Double?) {
        day.weight = value
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
    }
}

// MARK: - Timeline scaffolding

/// The time gutter and the connecting rail. Pulling this out keeps the meal
/// and session rows from each re-implementing the spine.
private struct TimelineRow<Content: View>: View {
    let isFirst: Bool
    let isLast: Bool
    let item: MealPlanEngine.Item
    var isPast = false
    /// The time under it, while it's being dragged.
    var draggedTo: Int?
    var canMove = false
    @ViewBuilder var content: Content

    private var timeString: String {
        let minutes = draggedTo ?? item.minutesOfDay
        let comps = DateComponents(hour: minutes / 60, minute: minutes % 60)
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private var tint: Color {
        switch item {
        case .meal(let m): return m.skipped ? Theme.textDim : m.meal.color
        case .session: return Theme.workoutTint
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 5) {
                Text(timeString)
                    .font(draggedTo == nil ? .caption2.weight(.semibold) : .footnote.weight(.bold))
                    .foregroundStyle(draggedTo == nil ? Theme.textDim : Theme.accent)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.8)
                if canMove { Grip() }
            }
            .frame(width: 58, alignment: .trailing)
            .padding(.top, 15)

            VStack(spacing: 0) {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 2)
                    .frame(height: 14)
                    .opacity(isFirst ? 0 : 1)
                Circle()
                    .fill(tint)
                    .frame(width: 9, height: 9)
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
                    .opacity(isLast ? 0 : 1)
            }
            .padding(.top, 5)
            .opacity(draggedTo == nil ? 1 : 0)

            content
                .scaleEffect(draggedTo == nil ? 1 : 1.03)
                .shadow(color: .black.opacity(draggedTo == nil ? 0 : 0.35), radius: 14, y: 6)
                .opacity(isPast && draggedTo == nil ? 0.62 : 1)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Meal row

private struct MealPlanRow: View {
    let target: MealPlanEngine.MealTarget
    /// The dish chosen for this meal, when there is one.
    var planned: AnyView?
    var dish: String?
    /// The dish needs an answer, so it shows even when the row is closed.
    var asks = false
    var onLogDish: (() -> Void)?
    /// What's actually logged against this meal, so the row can show it
    /// instead of only a progress bar.
    let logged: [FoodLog]
    let isExpanded: Bool
    let onToggle: () -> Void
    let onLog: () -> Void
    let onIdeas: () -> Void
    let onDiscover: () -> Void
    let onSkip: () -> Void
    let onDetails: () -> Void

    private var tint: Color { target.skipped ? Theme.textDim : target.meal.color }

    /// What's in it: eaten, or else chosen.
    private var food: String? {
        guard !target.skipped else { return nil }
        return logged.isEmpty ? dish : logged.map(\.name).joined(separator: ", ")
    }

    private var calories: some View {
        Text(target.skipped ? "Skipped" : target.hasLoggedFood ? "\(target.eatenCalories) cal" : "about \(target.calories) cal")
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(target.hasLoggedFood ? tint : Theme.textDim)
            .lineLimit(1)
            .fixedSize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onToggle) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(target.label)
                                .font(food == nil ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
                                .foregroundStyle(target.skipped ? Theme.textDim : food == nil ? .primary : tint)
                                .strikethrough(target.skipped)
                                .lineLimit(1)
                            if !target.isSynthetic, let badge = target.role.badge { TagChip(text: badge, tint: badgeTint) }
                            if target.isBig { TagChip(text: "BIG", tint: Theme.alcoholTint) }
                            if target.isIronFocus { TagChip(text: "IRON", tint: Theme.workoutTint) }
                            if target.movedFrom != nil {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Theme.textDim)
                                    .accessibilityLabel("Moved")
                            }
                            Spacer(minLength: 0)
                            if food == nil { calories }
                        }
                        if let food {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(food).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer(minLength: 0)
                                calories
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(isExpanded ? "Closes it" : "Shows the rest")
                .accessibilityIdentifier("meal.\(target.meal.rawValue)")

                if !isExpanded, !asks, let onLogDish, !target.skipped {
                    Button(action: onLogDish) {
                        Image(systemName: "checkmark.circle").font(.title3).foregroundStyle(tint)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Log \(dish ?? "meal")")
                    .accessibilityIdentifier("plan.logDish")
                }
            }

            if isExpanded, !target.skipped {
                VStack(alignment: .leading, spacing: 6) {
                    Text(target.macroLine).font(.caption).foregroundStyle(.secondary)
                    if let moved = target.movedNote {
                        Text(moved).font(.caption2).foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if target.hasLoggedFood {
                        MealProgressBar(progress: target.progress, tint: tint)
                        Text("\(target.eatenCalories) of \(target.calories) cal logged · \(target.eatenProtein) g protein")
                            .font(.caption2).foregroundStyle(Theme.textDim)
                    }
                }
            }

            if !target.skipped, isExpanded || asks, let planned { planned }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(target.why)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(target.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // What actually went in. The plan used to show a bar and a
                    // total and send you to the Today screen for the rest,
                    // which is a tab switch and two taps to answer "what did I
                    // eat at lunch?" — so the items live here, and the row
                    // opens the meal itself for editing.
                    if !logged.isEmpty {
                        Divider().opacity(0.3)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(logged) { food in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    if let d = FoodDensity(rawValue: food.density ?? "") {
                                        Circle().fill(d.color).frame(width: 6, height: 6)
                                            .offset(y: -1)
                                    }
                                    Text(food.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(food.timeString)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textDim)
                                    Text("\(food.calories) cal")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button(action: onDetails) {
                            Label("Open \(target.label) — edit, fix the time, add more",
                                  systemImage: "arrow.up.forward.square")
                                .font(.caption.bold())
                                .foregroundStyle(tint)
                        }
                        .buttonStyle(.pressable)
                    }

                    // Equal-width pills rather than the stock bordered
                    // styles: those size themselves to their labels, so
                    // "Log", "Ideas" and "Skipped it" came out three
                    // different widths and two different heights in a row
                    // that reads as one control.
                    HStack(spacing: 8) {
                        if !target.skipped {
                            MealActionButton(title: "Log", icon: "plus",
                                             tint: tint, filled: true, action: onLog)
                            MealActionButton(title: planned == nil ? "Choose" : "Ideas", icon: "sparkles",
                                             tint: tint, action: onIdeas)
                        }
                        // "Skipped it" doesn't fit a third of this card once
                        // the timeline gutter has taken its 58 points — and a
                        // label that clips is worse than a shorter one. The
                        // sentence it was carrying lives in the why line
                        // directly above these buttons anyway.
                        MealActionButton(title: target.skipped ? "Undo" : "Skip",
                                         icon: target.skipped ? "arrow.uturn.backward" : "xmark",
                                         tint: Theme.textDim, action: onSkip)
                    }
                    .padding(.top, 4)
                    if !target.skipped, planned == nil, logged.isEmpty {
                        Button(action: onDiscover) {
                            Label("Find something in Discover", systemImage: "safari")
                                .font(.caption.bold()).foregroundStyle(tint)
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("dayplan.discover")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(tint.opacity(target.skipped ? 0.12 : 0.24))
                )
        )
        .opacity(target.skipped ? 0.6 : 1)
    }

    private var badgeTint: Color {
        switch target.role {
        case .preWorkout: return Theme.waterTint
        case .recovery: return Theme.supplementTint
        case .normal: return Theme.textDim
        }
    }
}

/// One of the three actions under an expanded meal. Fixed height, equal
/// width, same icon weight — so the row reads as a single control instead of
/// three buttons that happen to be next to each other.
private struct MealActionButton: View {
    let title: String
    let icon: String
    let tint: Color
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(icon: icon)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    // A backstop for large Dynamic Type, not a substitute for
                    // a label that fits: these read as one control, so one of
                    // them shrinking on its own would look like a mistake.
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 6)
            .foregroundStyle(filled ? Color.white : tint)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(
                Capsule().fill(filled
                               ? AnyShapeStyle(tint)
                               : AnyShapeStyle(tint.opacity(0.15)))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }
}

private struct MealProgressBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline)
                Capsule()
                    .fill(progress > 1.15 ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(tint))
                    .frame(width: geo.size.width * min(1, max(0.02, progress)))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Session row

private struct SessionPlanRow: View {
    let block: MealPlanEngine.SessionBlock
    /// What a device recorded for it, for the shape of the route.
    var recorded: WorkoutLog?
    let date: Date
    /// False while it's being dragged, or was just let go of.
    let canTap: () -> Bool
    /// Carbs-per-hour and fluid-per-hour are a training block's vocabulary.
    /// Off, the row is just what the session is and what it cost.
    let showsFueling: Bool
    /// "Monday" — so deleting a series says which one.
    let weekday: String
    enum Check { case open, done, unavailable }
    let check: Check
    let onCheck: () -> Void
    /// Show it in the Workouts tab.
    let onOpen: (() -> Void)?
    /// The map and heart rate, for a session a device recorded.
    let onRecording: (() -> Void)?
    let onEdit: (() -> Void)?
    /// To another day.
    let onMove: (() -> Void)?
    /// Undo the person's changes to a calendar's workout.
    let onUseCalendar: (() -> Void)?
    let onDetail: () -> Void
    var onSweatTest: (() -> Void)?
    /// Gels and drinks logged for it, and logging more (athlete mode).
    var fuelTaken: FuelTaken?
    var onFuel: (() -> Void)?
    /// How it felt, and asking. Only for a finished session a coach set.
    var effort: Int?
    var onEffort: (() -> Void)?
    let onToggleSkip: () -> Void
    /// Weekly slots: take it off every week.
    let onDeleteSeries: (() -> Void)?
    /// One-offs (planned for this date, or logged): delete it.
    let onDelete: (() -> Void)?

    @State private var showActions = false
    @State private var confirmSeries = false
    @State private var confirmDelete = false

    private var tint: Color { block.isSkipped ? Theme.textDim : Theme.workoutTint }

    @ViewBuilder
    private var actions: some View {
        if block.isSkipped {
            Button {
                onToggleSkip()
            } label: {
                Label("Put it back on the plan", systemImage: "arrow.uturn.backward")
            }
        } else {
            switch check {
            case .open:
                Button(action: onCheck) { Label("Check it off", systemImage: "checkmark.circle") }
            case .done:
                Button(action: onCheck) { Label("Undo check-off", systemImage: "arrow.uturn.backward.circle") }
            case .unavailable:
                EmptyView()
            }
            if let onEdit {
                Button(action: onEdit) { Label("Edit", systemImage: "pencil") }
            }
            if let onMove {
                Button(action: onMove) { Label("Move to another day", icon: "calendar") }
            }
            if let onUseCalendar {
                Button(action: onUseCalendar) {
                    Label(block.session.calendarHas.map { "Use the calendar's \($0.formatted(.dateTime.weekday(.wide)))" } ?? "Use the calendar's version",
                          systemImage: "arrow.uturn.backward")
                }
            }
            if let onEffort {
                Button(action: onEffort) { Label(effort == nil ? "Say how it felt" : "Change how it felt", icon: "gauge.with.dots.needle.50percent") }
            }
            if let onRecording {
                Button(action: onRecording) { Label("Map and heart rate", systemImage: "map") }
            }
            if let onOpen {
                Button(action: onOpen) { Label("Open workout", icon: "figure.strengthtraining.traditional") }
            }
            if let onFuel {
                Button(action: onFuel) { Label("Add fuel", icon: "bolt.fill") }
            }
            if showsFueling {
                Button {
                    onDetail()
                } label: {
                    Label("See the fueling", icon: "drop.fill")
                }
                if !block.fuel.fluidIsMeasured, let onSweatTest {
                    Button(action: onSweatTest) { Label("Take a sweat test", icon: "drop.fill") }
                }
            }
            if block.session.canBeSkipped && !block.session.completed {
                Button {
                    onToggleSkip()
                } label: {
                    Label("Not doing this today", systemImage: "xmark.circle")
                }
            }
        }
        if onDeleteSeries != nil {
            Button(role: .destructive) {
                confirmSeries = true
            } label: {
                Label("Delete this series", systemImage: "trash")
            }
        }
        if onDelete != nil {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete workout", systemImage: "trash")
            }
        }
    }

    /// Tap anywhere on the row for the menu.
    var body: some View {
        // A button and not a Menu: a Menu opens on touch-down, which leaves
        // nothing to hold and drag.
        Button { if canTap() { showActions = true } } label: { card }
        .buttonStyle(.plain)
        .confirmationDialog(block.session.name, isPresented: $showActions, titleVisibility: .visible) { actions }
        .accessibilityIdentifier("session.menu")
        .confirmationDialog("Delete \(block.session.name) from every \(weekday)?",
                            isPresented: $confirmSeries, titleVisibility: .visible) {
            Button("Delete this series", role: .destructive) { onDeleteSeries?() }
            Button("Just not today") { if !block.isSkipped { onToggleSkip() } }
        } message: {
            Text("It comes off your weekly schedule. Past workouts you logged stay.")
        }
        .confirmationDialog("Delete \(block.session.name)?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { onDelete?() }
        } message: {
            Text(block.session.origin == .logged
                 ? "Removes this logged workout, its sets, and the calories it added back."
                 : "Removes it from this day.")
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(icon: block.session.category.icon)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(block.session.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(block.isSkipped ? Theme.textDim : .primary)
                    .strikethrough(block.isSkipped)
                    .lineLimit(1)
                if block.session.completed && !block.isSkipped {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Spacer(minLength: 0)
                if let recorded { RouteThumbnail(log: recorded, date: date, size: 38).padding(.vertical, -6) }
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textDim)
                    .padding(.leading, 4)
            }

            if let from = block.session.rescheduledFrom, !block.isSkipped {
                let was = Calendar.current.date(from: DateComponents(hour: from / 60, minute: from % 60))
                    .map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
                Label(block.session.movedByHand && !block.session.completed ? "Moved from \(was)." : block.session.completed
                      ? "Planned for \(was) — you did it at \(block.session.timeString), so the meals around it follow."
                      : "Planned for \(was), not logged yet — the plan has it coming up next. Log it when you train and it moves to the real time.",
                      icon: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if block.isSkipped {
                Text("Called off — the day's calories and carbs came down with it. Tap to put it back.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // Outside a training block: what it is, how long, what it's
                // worth against the day's budget. Nothing to drink or time.
                if let there = block.session.calendarHas, !block.session.completed {
                    Label("The calendar has this on \(there.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())). Tap to use that.", icon: "calendar")
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if block.session.lengthUnknown, !block.session.completed {
                    Label("Length not given, so \(block.session.minutes) min is a guess. Tap, then Edit, to set it.", icon: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("\(block.session.minutes) min · \(block.session.intensity.label) · \(block.fuel.burnCalories) cal\(showsFueling ? "" : " burned")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let coach = block.session.fromCoach ? block.session.sourceName : nil {
                    Label("From \(coach)" + (effort.map { ", felt \($0) out of 10" } ?? (block.session.completed ? ". Tap to say how it felt." : "")),
                          icon: "figure.strengthtraining.functional")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                }
                if let stats = block.session.recorded?.distanceAndHeartRate {
                    Label(stats, icon: "applewatch")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let fuelTaken {
                    Label("Took \(fuelTaken.line(target: block.fuel.duringCarbs))", icon: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.foodTint)
                }
                if showsFueling {
                    if fuelTaken == nil, let during = block.duringLine {
                        Label(during, icon: "bolt.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.foodTint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Label(block.hydrationLine, icon: "drop.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.waterTint)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(tint.opacity(block.isSkipped ? 0.05 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(tint.opacity(block.isSkipped ? 0.14 : 0.28))
                )
        )
        .opacity(block.isSkipped ? 0.65 : 1)
        .contentShape(Rectangle())
    }
}

// MARK: - Small parts

struct TagChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy))
            .kerning(0.6)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.16)))
    }
}

struct AdvisoryRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.alcoholTint.opacity(0.10))
            )
    }
}
