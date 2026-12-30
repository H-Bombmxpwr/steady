import SwiftUI
import SwiftData
import PhotosUI

/// One day's page. `DayDetailView` pages through these.
struct DayPage: View {
    @Environment(\.openDay) private var openDay
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appLock: AppLockManager
    var plan: Plan
    var profile: UserProfile
    var date: Date
    @Binding var isSelecting: Bool
    @State private var day: DayLog

    // Select mode: foods checked for deletion, across every meal.
    @State private var selectedFoods: Set<PersistentIdentifier> = []
    @State private var confirmDelete = false
    @State private var transfer: FoodTransferKind?
    @State private var recorded: WorkoutLog?
    @State private var fuelDetail: FuelingPlan?
    @State private var fueling: FuelRequest?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    /// Meals expanded to show their macro breakdown.
    @State private var expandedMeals: Set<String> = []
    /// Add Food, opened from a meal's ⊕.
    @State private var addingTo: Meal?

    // Photo capture/import UI state
    @State private var showCamera = false
    @State private var selectedItems: [PhotosPickerItem] = []

    // Gemini end-of-day review
    @State private var showDaySummary = false
    /// The Calories / Protein rows open into the full-day breakdown.
    @State private var breakdownExpanded = false

    // "What should I eat?" — meal ideas that fit the remaining budget
    @State private var showMealIdeas = false

    // Weight entry, text-backed so decimals type naturally
    @State private var weightText: String

    // Lab-aware coaching (opt-in; Settings → Blood Work)
    @AppStorage("labs.enabled") private var labsEnabled = false

    @FocusState private var fieldFocused: Bool

    /// Food chosen for this date. Shown beside what was eaten, never in it.
    @Query(sort: \MealAssignment.createdAt) private var allAssignments: [MealAssignment]
    /// The meal food logged from here goes under: the schedule's pick
    /// today, the clock's on any other day.
    private var nowMeal: Meal {
        Calendar.current.isDateInToday(date) ? plan.suggestedMeal(for: day) : Meal.suggested()
    }

    private var plannedFood: [MealAssignment] {
        allAssignments.filter {
            Calendar.current.isDate($0.date, inSameDayAs: date) && $0.status == .planned && !$0.occurrenceKey.hasPrefix("now-")
        }
        .sorted { $0.meal.typicalMinutesOfDay < $1.meal.typicalMinutesOfDay }
    }

    init(plan: Plan, profile: UserProfile, date: Date, isSelecting: Binding<Bool>) {
        self.plan = plan
        self.profile = profile
        self.date = date.startOfDay()
        _isSelecting = isSelecting
        let d = ensureDay(plan: plan, date: date)
        _day = State(initialValue: d)
        _weightText = State(initialValue: d.weight.map {
            Units.weightField($0)
        } ?? "")
    }

    /// Digits and one "." only; at most 3 digits before the point (nobody
    /// weighs 1,000 lb) and 1 after (scales read tenths).
    static func sanitizeWeight(_ raw: String) -> String {
        var intPart = ""
        var fracPart = ""
        var seenDot = false
        for ch in raw.replacingOccurrences(of: ",", with: ".") {
            if ch == "." {
                seenDot = true
            } else if ch.isNumber {
                if seenDot {
                    if fracPart.count < 1 { fracPart.append(ch) }
                } else {
                    if intPart.count < 3 { intPart.append(ch) }
                }
            }
        }
        return intPart + (seenDot ? "." : "") + fracPart
    }

    /// Date-aware: training days fold the scheduled sessions' burn and
    /// fluids into the budget, matching the dashboard's Today card.
    private var targets: DailyTargets { CalorieEngine.targets(profile: profile, plan: plan, on: date) }
    private var workoutScheduled: Bool { plan.isWorkoutScheduled(on: date) }

    private func toggleBreakdown() {
        withAnimation(.snappy) { breakdownExpanded.toggle() }
    }

    private var breakdownChevron: some View {
        Image(systemName: "chevron.down")
            .font(.caption.bold())
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(breakdownExpanded ? 180 : 0))
    }

    private func statusDot(_ ok: Bool) -> some View {
        Image(icon: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(ok ? Theme.accent : Theme.danger)
    }

    var body: some View {
        PanelForm {
            // ===== Live status vs today's targets
            Section {
                if plan.tracks(.calories) {
                    Button(action: toggleBreakdown) {
                        HStack {
                            statusDot(day.totalCalories > 0 && day.totalCalories <= targets.calories)
                            Text("Calories within budget")
                            Spacer()
                            Text("\(day.totalCalories) / \(targets.calories)").foregroundStyle(.secondary)
                            breakdownChevron
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(breakdownExpanded ? "Hides the day's breakdown" : "Shows the day's full breakdown")
                }
                if plan.tracks(.protein) {
                    Button(action: toggleBreakdown) {
                        HStack {
                            statusDot(day.totalProtein >= targets.proteinGrams)
                            Text("Protein ≥ \(targets.proteinGrams) g")
                            Spacer()
                            Text("\(day.totalProtein) g").foregroundStyle(.secondary)
                            if !plan.tracks(.calories) { breakdownChevron }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if breakdownExpanded && (plan.tracks(.calories) || plan.tracks(.protein)) {
                    DayBreakdownView(summary: DaySummary(day: day, targets: targets))
                        .transition(.opacity)
                }
                if plan.tracks(.water) {
                    HStack {
                        statusDot(day.waterOunces >= targets.waterOunces)
                        Text("Water ≥ \(Units.waterGoal(targets.waterOunces))")
                        Spacer()
                        Text(Units.waterTotal(day.water)).foregroundStyle(.secondary)
                    }
                }
                if workoutScheduled && plan.tracks(.workout) {
                    // One tap to say "did it" — no need to log it in full.
                    ForEach(plan.sessions(on: date)) { session in
                        let checkedOff = day.isCheckedOff(session)
                        // Logged in full counts too — it's paired with this
                        // session — but only a check-off can be unchecked here.
                        let done = checkedOff || session.completed
                        Button {
                            withAnimation { day.setCheckedOff(session, !checkedOff) }
                            try? context.save()
                        } label: {
                            HStack {
                                Image(icon: done ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(done ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(session.name).foregroundStyle(.primary)
                                    Text(checkedOff ? "Done — checked off"
                                         : done ? "Done — logged · \(session.minutes) min at \(session.timeString)"
                                         : "Scheduled · \(session.minutes) min · \(session.timeString)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .disabled(done && !checkedOff)
                        .accessibilityLabel("\(session.name), \(done ? "done" : "not done yet")")
                        .accessibilityHint("Double-tap to \(done ? "uncheck" : "check off") this scheduled workout")
                    }
                }
                if plan.tracks(.supplements) {
                    let due = plan.supplementsDue(on: date)
                    if !due.isEmpty {
                        let taken = due.filter(day.takenSupplements.contains).count
                        HStack {
                            statusDot(taken == due.count)
                            Text("Supplements taken")
                            Spacer()
                            Text("\(taken) / \(due.count)").foregroundStyle(.secondary)
                        }
                    }
                }
                if plan.tracks(.photo) {
                    HStack {
                        statusDot(!day.photos.isEmpty)
                        Text("Progress photo attached")
                        Spacer()
                        Text("\(day.photos.count)x").foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeader(icon: "checkmark.seal.fill", title: "Status")
            }

            // ===== Food — add at the top, meals grouped below
            Section {
                NavigationLink {
                    FoodSearchView(day: day, meal: nowMeal)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add Food").font(.headline)
                            Text("Logging \(nowMeal.label.lowercased()) right now")
                                .font(.caption)
                                .opacity(0.9)
                        }
                        Spacer()
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.vertical, 10)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.gradient)
                )
            } header: {
                SectionHeader(icon: "fork.knife", title: "Food", tint: Theme.foodTint)
            }
            .listSectionSpacing(10)

            Section {
                // One row per meal — tap in to see and manage what you ate,
                // ⊕ to add to it, the calories to see its macros; Select
                // (toolbar) to move, copy or delete foods. The aims are built once for
                // the day rather than per row; the plan is cheap but not free.
                let aims = mealAims
                if isSelecting {
                    selectableFoods
                } else {
                    ForEach(mealGroups, id: \.label) { group in
                        mealRow(group, aim: group.meal.flatMap { aims[$0] })
                    }
                }
                NavigationLink {
                    DayNutritionView(day: day, targets: targets,
                                     goals: .adjusted(for: labsEnabled ? plan.latestLabs : nil))
                } label: {
                    Label("Nutrition Report", icon: "chart.bar.doc.horizontal")
                }
                Button { showMealIdeas = true } label: {
                    Label("What Should I Eat?", systemImage: "wand.and.stars")
                }
                Button { openDay(DayRequest(date: date)) } label: {
                    Label("Plan the Whole Day", icon: "list.bullet.clipboard")
                }
                if !day.foods.isEmpty {
                    Button { showDaySummary = true } label: {
                        Label("Summarize My Day", systemImage: "sparkles")
                    }
                }
                HStack {
                    Text("Quick add")
                    Spacer()
                    TextField("0", value: Binding<Int?>(
                        get: { day.caloriesEaten == 0 ? nil : day.caloriesEaten },
                        set: { day.caloriesEaten = $0 ?? 0 }
                    ), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                        .accessibilityLabel("Quick add calories")
                        .focused($fieldFocused)
                    Text("cal").foregroundStyle(.secondary)
                    TextField("0", value: Binding<Int?>(
                        get: { day.proteinGrams == 0 ? nil : day.proteinGrams },
                        set: { day.proteinGrams = $0 ?? 0 }
                    ), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 44)
                        .accessibilityLabel("Quick add protein grams")
                        .focused($fieldFocused)
                    Text("g protein").foregroundStyle(.secondary)
                }
            }

            if !plannedFood.isEmpty {
                Section {
                    ForEach(plannedFood) { a in
                        HStack(spacing: 10) {
                            Image(icon: a.meal.icon).foregroundStyle(a.meal.color).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(.subheadline)
                                Text("\(a.label) · \(a.portionLine)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            PlanStatusChip(status: a.status)
                        }
                    }
                } header: {
                    SectionHeader(icon: "calendar.badge.plus", title: "Planned", tint: Theme.foodTint)
                } footer: {
                    Text("Chosen ahead of time — not counted until logged from Day Plan.")
                }
            }

            // ===== Water, weight, drinks: the numbers that take a second
            Section {
                waterRow
                HStack(spacing: 10) {
                    SectionIcon(systemImage: "scalemass.fill", tint: Theme.weightTint)
                    Text("Weight")
                    Spacer()
                    // Text-backed on purpose: the value+format TextField mangles
                    // live decimal typing ("224.9" became 2249). This keeps every
                    // keystroke sane: digits, one decimal point, max 999.9.
                    TextField(lastWeight ?? "0", text: $weightText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.readout(20))
                        .frame(width: 90)
                        .accessibilityLabel("Weight in \(Units.weightName)")
                        .focused($fieldFocused)
                        .onChange(of: weightText) { _, newValue in
                            let cleaned = Self.sanitizeWeight(newValue)
                            if cleaned != newValue {
                                weightText = cleaned
                                return
                            }
                            day.weight = Double(cleaned).map(Units.storedWeight)
                        }
                    Text(Units.weightUnit).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    SectionIcon(systemImage: "wineglass.fill", tint: Theme.alcoholTint)
                    Stepper(value: $day.standardDrinks, in: 0...30, step: 0.5) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text("Drinks")
                                Spacer()
                                Text(day.standardDrinks.formatted()).font(Theme.readout(20))
                            }
                            if day.standardDrinks > 0 {
                                Text(Units.isMetricWater ? "One is 355 ml beer, 150 ml wine or 45 ml spirits, about 98 cal"
                                     : "One is 12 oz beer, 5 oz wine or 1.5 oz spirits, about 98 cal")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                SectionHeader(icon: "gauge.with.dots.needle.33percent", title: "Quick Log", tint: Theme.waterTint)
            }

            // ===== Supplements (only those due today)
            if plan.supplements.contains(where: { $0.isDue(on: date) }) {
                Section {
                    ForEach(plan.supplements.filter { $0.isDue(on: date) }) { s in
                        Button {
                            toggleSupplement(s.name)
                        } label: {
                            HStack {
                                Image(icon: day.takenSupplements.contains(s.name)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(day.takenSupplements.contains(s.name)
                                                     ? Theme.accent : .secondary)
                                Text(s.name).foregroundStyle(.primary)
                                Spacer()
                                Text(s.timeString).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    SectionHeader(icon: "pills.fill", title: "Supplements", tint: Theme.supplementTint)
                }
            }

            // ===== Workouts
            Section {
                if workoutScheduled && day.workouts.isEmpty {
                    let planned = plan.sessions(on: date)
                    ForEach(planned) { entry in
                        HStack {
                            Image(systemName: "calendar.badge.clock").foregroundStyle(Theme.warn)
                            Text("Planned: \(entry.name), \(entry.minutes) min at \(entry.timeString)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if day.workouts.isEmpty && !workoutScheduled {
                    Text("Rest day — nothing scheduled.").foregroundStyle(.secondary)
                }
                ForEach(day.workouts) { w in
                    Button { if w.recorded != nil { recorded = w } } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(w.name).foregroundStyle(.primary)
                                Text(w.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if w.outdoor { Image(icon: "sun.max.fill").foregroundStyle(.secondary) }
                            if w.recorded != nil { RouteThumbnail(log: w, date: date) }
                            if w.recorded != nil { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.textDim) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(w.recorded == nil ? "" : "Shows the map and heart rate")
                }
                .onDelete { idx in
                    // Off the day's own array too, or the row (and its
                    // calories) stays until the next relaunch.
                    let doomed = idx.map { day.workouts[$0] }
                    doomed.forEach { plan.removeWorkout($0, from: day) }
                    try? context.save()
                    WidgetSnapshot.refreshTotals(from: day)
                }
                NavigationLink("Log Workout") {
                    WorkoutFormView(day: day, plan: plan)
                }
            } header: {
                SectionHeader(icon: "figure.strengthtraining.traditional", title: "Workouts", tint: Theme.workoutTint)
            }

            // ===== Fueling — nutrition guidance for this day's scheduled
            // sessions, any day on the calendar (not just today).
            if plan.showsFueling(profile), !plan.sessions(on: date).isEmpty {
                DayFuelSection(plan: plan, date: date, day: profile.mode == .athlete ? day : nil,
                               onDetail: { fuelDetail = $0 }, onFuel: { fueling = $0 })
            }

            // ===== Photos (Face ID gated)
            Section {
                if !day.photos.isEmpty && !appLock.photosUnlocked {
                    PhotoLockGate(compact: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(day.photos) { p in
                                let url = photosDir().appendingPathComponent(p.filename)
                                if let img = UIImage(contentsOfFile: url.path) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 80, height: 120)
                                        .clipped()
                                        .cornerRadius(6)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        showCamera = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(icon: "camera.fill")
                            Text("Camera")
                        }
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    PhotosPicker(selection: $selectedItems,
                                 maxSelectionCount: 5,
                                 matching: .images) {
                        HStack(spacing: 6) {
                            Image(systemName: "photo.on.rectangle.angled")
                            Text("Library")
                        }
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
                .listRowBackground(Color.clear)
            } header: {
                SectionHeader(icon: "camera.fill", title: "Progress Photos", tint: Theme.photoTint)
            }
        }
        // The pager behind draws the sky once for every day.
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                VStack(spacing: 6) {
                    if selectedFoods.isEmpty {
                        Text("Tap foods to select them")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        selectionAction("Move", icon: "arrow.right.circle", tint: Theme.accent) {
                            transfer = .move
                        }
                        selectionAction("Copy", icon: "doc.on.doc", tint: Theme.foodTint) {
                            transfer = .copy
                        }
                        selectionAction("Delete", icon: "trash", tint: Theme.danger) {
                            confirmDelete = true
                        }
                    }
                    .disabled(selectedFoods.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .sheet(item: $recorded) { WorkoutRecordingView(log: $0, date: date).themedRoot() }
        .sheet(item: $fueling) { WorkoutFuelSheet(plan: plan, day: day, request: $0) }
        .sheet(item: $fuelDetail) { fp in
            NavigationStack {
                Form { FuelPlanBreakdown(plan: fp, sweatPlan: plan) }
                    .themedForm()
                    .navigationTitle("Fueling")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .themedRoot()
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $transfer) { kind in
            FoodTransferSheet(kind: kind, count: selectedFoods.count,
                              from: date,
                              currentMeals: Set(chosenFoods.compactMap(\.meal))) { meal, days in
                transferSelected(kind, to: meal, on: days)
            }
            .presentationDetents([.medium, .large])
            .themedRoot()
        }
        .sheet(item: $addingTo) { meal in
            NavigationStack {
                FoodSearchView(day: day, meal: meal)
            }
            .themedRoot()
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold())
                    .lineLimit(2)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.accent))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog("Delete \(selectedFoods.count) item\(selectedFoods.count == 1 ? "" : "s")?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(chosenFoods.map { "\($0.name) · \($0.calories) cal" }.joined(separator: "\n"))
        }
        .onChange(of: isSelecting) { _, on in
            if !on { selectedFoods.removeAll() }
        }
        .sheet(isPresented: $showMealIdeas) {
            let slot = FoodPlanningContextBuilder.recommendationSlot(on: date, meal: nowMeal,
                                                                     plan: plan, profile: profile)
            MealIdeasView(day: day, targets: targets,
                          labs: labSnapshot,
                          preferences: FoodPreferences(plan: plan),
                          meal: nowMeal,
                          brief: slot?.brief,
                          plan: plan,
                          target: slot.map { MealPickTarget(slot: $0) })
                .themedRoot()
        }
        .sheet(isPresented: $showDaySummary) {
            let labs = labSnapshot
            let preferences = FoodPreferences(plan: plan)
            CoachReviewSheet(title: "Day Summary") { [day, targets] in
                try await AIFoodEstimator.reviewDay(day: day, targets: targets,
                                                    labs: labs, preferences: preferences)
            }
            .themedRoot()
        }
        .onChange(of: selectedItems) { _ in Task { await handlePicked() } }
        .sheet(isPresented: $showCamera) { CameraCaptureView { saveImage($0) } }
        .onDisappear {
            try? context.save()
            WidgetSnapshot.refreshTotals(from: day)   // weight and quick add
            let day = self.day
            Task { await HealthKitService.shared.syncDay(day) }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Quick log

    private var waterRow: some View {
        let step = plan.waterStep
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                SectionIcon(systemImage: "drop.fill", tint: Theme.waterTint)
                Text("Water")
                Spacer()
                Text(Units.waterTotalAmount(day.water)).font(Theme.readout(20)).contentTransition(.numericText())
                Text("/ \(Units.waterGoal(targets.waterOunces))").foregroundStyle(.secondary)
            }
            GradientBar(value: Double(day.waterOunces) / Double(max(1, targets.waterOunces)), tint: Theme.waterTint)
            HStack(spacing: 8) {
                waterButton(-step).disabled(day.water == 0)
                ForEach(Array(Set([step, step * 2, Units.isMetricWater ? Units.storedWater(ml: 500) : 16].map { ($0 * 100).rounded() / 100 })).sorted(), id: \.self) { waterButton($0) }
            }
        }
        .padding(.vertical, 4)
    }

    private func waterButton(_ ounces: Double) -> some View {
        Button {
            withAnimation(.snappy) { day.addWater(ounces) }
            Haptics.soft()
            try? context.save()
            WidgetSnapshot.refreshTotals(from: day)
        } label: {
            Text(ounces > 0 ? "+\(Units.waterAmount(ounces))" : "−\(Units.waterAmount(-ounces))")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(ounces > 0 ? Theme.waterTint : Theme.textDim)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ounces > 0 ? Theme.waterTint.opacity(0.14) : Theme.surface2))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(ounces > 0 ? "Add \(Units.waterAmount(ounces)) \(Units.waterName) of water" : "Take back \(Units.waterAmount(-ounces)) \(Units.waterName)")
    }

    /// The last weigh-in before this day, as a hint in the empty field.
    private var lastWeight: String? {
        plan.days.filter { $0.weight != nil && $0.date < date }.max { $0.date < $1.date }?.weight
            .map(Units.weightField)
    }

    // MARK: Select mode

    /// Every food on the day, grouped by meal, each with a checkbox.
    @ViewBuilder
    private var selectableFoods: some View {
        if mealGroups.isEmpty {
            Text("Nothing logged yet.").foregroundStyle(.secondary)
        }
        ForEach(mealGroups, id: \.label) { group in
            let ids = Set(group.foods.map(\.persistentModelID))
            let allOn = ids.isSubset(of: selectedFoods)
            Button {
                if allOn { selectedFoods.subtract(ids) } else { selectedFoods.formUnion(ids) }
            } label: {
                HStack(spacing: 10) {
                    SectionIcon(systemImage: group.icon, size: 26,
                                tint: group.meal?.color ?? Theme.foodTint)
                    Text(group.label).font(.subheadline.bold()).foregroundStyle(.primary)
                    Spacer()
                    Text(allOn ? "Deselect all" : "Select all").font(.caption)
                }
            }
            ForEach(group.foods) { f in
                let on = selectedFoods.contains(f.persistentModelID)
                Button {
                    if on { selectedFoods.remove(f.persistentModelID) } else { selectedFoods.insert(f.persistentModelID) }
                } label: {
                    HStack(spacing: 10) {
                        Image(icon: on ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(on ? Theme.danger : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).lineLimit(1).foregroundStyle(.primary)
                            Text(foodSubtitle(f)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(f.calories) cal").foregroundStyle(.secondary)
                    }
                    .padding(.leading, 8)
                }
            }
        }
    }

    private var chosenFoods: [FoodLog] {
        day.foods.filter { selectedFoods.contains($0.persistentModelID) }
            .sorted { $0.occurredAt < $1.occurredAt }
    }

    private func selectionAction(_ title: String, icon: String, tint: Color,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, icon: icon)
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }

    /// Moves the checked foods into `meal` on a day, or copies them to several.
    private func transferSelected(_ kind: FoodTransferKind, to meal: Meal, on days: [Date]) {
        guard let target = days.first else { return }
        let sameDay = Calendar.current.isDate(target, inSameDayAs: date)
        // Moving into the meal a food already sits in, same day, is a no-op.
        let foods = chosenFoods.filter { kind == .copy || !sameDay || $0.meal != meal }
        guard !foods.isEmpty else { return }
        withAnimation {
            for each in days { plan.transferFoods(foods, from: day, to: meal, on: each, copy: kind == .copy) }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        selectedFoods.removeAll()
        isSelecting = false
        let n = foods.count
        let dayText = days.count > 1 ? " on \(days.count) days" : sameDay ? "" : " · " + target.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        showToast("\(kind == .move ? "Moved" : "Copied") \(n) item\(n == 1 ? "" : "s") to \(meal.label)\(dayText)")
    }

    private func showToast(_ text: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { toast = text }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }

    // MARK: Meal rows

    private typealias MealGroup = (meal: Meal?, label: String, icon: String, foods: [FoodLog])

    /// A meal: tap the row for its screen, ⊕ to add to it, the calories to
    /// expand its macros in place.
    @ViewBuilder
    private func mealRow(_ group: MealGroup, aim: String?) -> some View {
        let key = group.meal?.rawValue ?? group.label
        let expanded = expandedMeals.contains(key)
        let calories = group.foods.reduce(0) { $0 + $1.calories }
        let tint = group.meal?.color ?? Theme.foodTint
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SectionIcon(systemImage: group.icon, size: 30, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.label)
                        if let meal = group.meal {
                            Button { addingTo = meal } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(tint)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Add food to \(group.label)")
                        }
                    }
                    Text("\(group.foods.count) item\(group.foods.count == 1 ? "" : "s") · \(group.foods.reduce(0) { $0 + $1.proteinGrams }) g protein")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let aim {
                        Text(aim)
                            .font(.caption2)
                            .foregroundStyle(tint)
                    }
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        if expanded { expandedMeals.remove(key) } else { expandedMeals.insert(key) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(calories) cal")
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .foregroundStyle(Color.secondary)
                    .padding(.vertical, 6)
                    .padding(.leading, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(calories) calories")
                .accessibilityHint(expanded ? "Hide the macro breakdown" : "Show the macro breakdown")
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            if expanded {
                MealMacroBreakdown(foods: group.foods, tint: tint)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            NavigationLink {
                MealDetailView(day: day, meal: group.meal, isFuel: group.meal == nil && group.foods.first?.workoutKey != nil, label: group.label, icon: group.icon)
            } label: { EmptyView() }
            .opacity(0)
        )
    }

    private func deleteSelected() {
        let doomed = chosenFoods
        withAnimation {
            doomed.forEach { day.removeFood($0) }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        selectedFoods.removeAll()
        isSelecting = false
    }

    /// The lab numbers to share, iron included, when that's switched on.
    private var labSnapshot: AIFoodEstimator.LabSnapshot? {
        guard labsEnabled else { return nil }
        let iron = IronCoach.evaluate(labs: plan.latestIronLabs, sex: profile.sex)
        return AIFoodEstimator.LabSnapshot(labs: plan.latestLabs ?? plan.latestIronLabs, iron: iron)
    }

    /// Each meal's own target, so the day's biggest screen stops showing only
    /// what was eaten and starts showing what it was aiming at.
    private var mealAims: [Meal: String] {
        let plan = MealPlanEngine.plan(for: date, day: day, plan: self.plan,
                                       profile: profile, targets: targets)
        return plan.meals.reduce(into: [:]) { result, target in
            guard !target.skipped, result[target.meal] == nil else { return }
            result[target.meal] = "Aim \(target.calories) cal · \(target.carbGrams)C \(target.proteinGrams)P \(target.fatGrams)F"
        }
    }

    /// Meals with at least one food, in day order; pre-meals-era logs land
    /// in a trailing "Other" group.
    private var mealGroups: [(meal: Meal?, label: String, icon: String, foods: [FoodLog])] {
        var groups: [(Meal?, String, String, [FoodLog])] = Meal.allCases.map {
            ($0, $0.label, $0.icon, day.foods(for: $0))
        }
        groups.append((nil, "During workouts", "bolt.fill", day.workoutFuel))
        groups.append((nil, "Other", "fork.knife", day.foods(for: nil)))
        return groups.filter { !$0.3.isEmpty }.map {
            (meal: $0.0, label: $0.1, icon: $0.2, foods: $0.3)
        }
    }

    private func foodSubtitle(_ f: FoodLog) -> String {
        var parts: [String] = []
        if let g = f.grams { parts.append("\(Int(g)) g") }
        if f.proteinGrams > 0 { parts.append("\(f.proteinGrams) g protein") }
        if f.source == "barcode" { parts.append("scanned") }
        return parts.joined(separator: " · ")
    }

    private func toggleSupplement(_ name: String) {
        if let i = day.takenSupplements.firstIndex(of: name) {
            day.takenSupplements.remove(at: i)
        } else {
            day.takenSupplements.append(name)
        }
    }

    // MARK: - Photos import/save
    func handlePicked() async {
        for item in selectedItems {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                saveImage(image)
            }
        }
        selectedItems.removeAll()
    }

    func saveImage(_ image: UIImage) {
        let filename = "photo_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(8)).jpg"
        let url = photosDir().appendingPathComponent(filename)
        // No file, no entry: a photo that didn't save must not count as taken.
        guard let data = image.jpegData(compressionQuality: 0.9), (try? data.write(to: url)) != nil else { return }
        let entry = PhotoEntry(filename: filename)
        day.photos.append(entry)
    }
}

// MARK: - Camera wrapper (keeps photos local; no auto-save to Photos app)

/// The system camera, made safe to present anywhere.
///
/// `UIImagePickerController` with `.camera` throws (and takes the app down)
/// on a device with no usable camera — the simulator, a camera blocked by
/// Screen Time or MDM — so this falls back to the photo library instead.
/// A denied camera permission is handled by the picker itself, which shows
/// its own "allow access" screen rather than crashing.
struct CameraCaptureView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void

    static var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = Self.cameraAvailable ? .camera : .photoLibrary
        picker.mediaTypes = ["public.image"]
        picker.delegate = context.coordinator
        context.coordinator.dismiss = context.environment.dismiss
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
        context.coordinator.dismiss = context.environment.dismiss
    }
    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onCapture: (UIImage) -> Void
        /// Closes the sheet through SwiftUI, so the binding that presented it
        /// goes back to false. Dismissing the picker directly left it stuck
        /// at true, out of step with what's on screen.
        var dismiss: DismissAction?
        private var delivered = false
        init(onCapture: @escaping (UIImage) -> Void) { self.onCapture = onCapture }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            // Once only — a double tap on "Use Photo" shouldn't log twice.
            guard !delivered else { return }
            delivered = true
            if let img = (info[.editedImage] ?? info[.originalImage]) as? UIImage {
                onCapture(img)
            }
            close(picker)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { close(picker) }

        private func close(_ picker: UIImagePickerController) {
            if let dismiss { dismiss() } else { picker.dismiss(animated: true) }
        }
    }
}
