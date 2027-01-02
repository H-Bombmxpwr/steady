import SwiftUI
import SwiftData

/// "Plan meals": one meal, a few work lunches, or a whole week — the scope
/// is whatever you pick, and anything not picked stays open.
///
/// Two ways through, and neither needs the other:
/// - **Choose recipes myself** places saved recipes on meals directly. No AI,
///   works offline.
/// - **Plan with AI** drafts recipes for each picked meal against that meal's
///   own Steady target, which you review before anything is saved.
struct MealPlanningSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile
    var startDate: Date = Date()

    @State private var dates: Set<Date> = []
    @State private var meals: Set<Meal> = [.lunch, .dinner]
    @State private var cookTimes: [Meal: Int] = [:]
    @State private var household: Double = 0
    @State private var prepDate = Date()
    @State private var note = ""
    @State private var useSaved = true
    @State private var keepChosen = true
    @State private var phase: Phase = .setup
    @State private var draft: DraftPlan?
    @State private var request: PlanRequest?
    @State private var error: String?
    @State private var runID = UUID()
    /// The run itself, so leaving or cancelling stops the request too.
    @State private var run: Task<Void, Never>?
    @State private var showManual = false
    @State private var progress = PlanningProgress.newRun()
    @State private var confirmDelete: MealPlanWindow?
    @Query(sort: \MealPlanWindow.createdAt, order: .reverse) private var windows: [MealPlanWindow]

    enum Phase: Equatable { case setup, working, review }

    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private var candidateDates: [Date] {
        (0..<14).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }
    private var scheduled: [Meal] { FoodPlanningContextBuilder.scheduledMeals(plan: plan) }
    private var prefs: FoodPlanningPreferences { plan.foodPlanning }
    private var sortedDates: [Date] { dates.sorted() }

    /// What a running request was built from. A change while it runs means
    /// the reply is stale and gets dropped instead of applied.
    private var fingerprint: String {
        sortedDates.map { String(Int($0.timeIntervalSince1970)) }.joined(separator: ",") + "|"
            + meals.map(\.rawValue).sorted().joined(separator: ",") + "|" + note
    }

    var body: some View {
        Group {
            switch phase {
            case .setup: setup
            case .working: working
            case .review:
                if let draft, let request {
                    MealPlanReviewView(plan: plan, draft: draft, request: request, prepDate: prepDate, note: note) {
                        dismiss()
                    } onBack: {
                        phase = .setup
                    }
                }
            }
        }
        .onAppear(perform: seed)
        .onDisappear { if !showManual { stop() } }
        .navigationDestination(isPresented: $showManual) {
            ManualPlanView(plan: plan, profile: profile, dates: sortedDates, meals: meals)
        }
    }

    // MARK: Setup

    private var setup: some View {
        PanelForm {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(candidateDates, id: \.self) { date in
                            let on = dates.contains(date)
                            Button {
                                Haptics.selection()
                                if on { dates.remove(date) } else { dates.insert(date) }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2.bold())
                                    Text(date.formatted(.dateTime.day())).font(.headline)
                                    if prefs.isWorkDay(date) {
                                        Image(icon: "briefcase.fill").font(.system(size: 8))
                                    } else { Color.clear.frame(height: 8) }
                                }
                                .frame(width: 44, height: 60)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface2)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month().day()))\(on ? ", selected" : "")")
                        }
                    }
                    .padding(.vertical, 4)
                }
                HStack {
                    preset("Tomorrow") { dates = [cal.date(byAdding: .day, value: 1, to: today)!] }
                    preset("Work days") {
                        dates = Set(candidateDates.prefix(7).filter { prefs.isWorkDay($0) })
                        meals = [.lunch]
                    }
                    preset("Next 7 days") { dates = Set(candidateDates.prefix(7)) }
                }
            } header: {
                SectionHeader(icon: "calendar", title: "Which days", tint: Theme.accent)
            }

            Section {
                ForEach(scheduled) { meal in
                    Toggle(isOn: Binding(get: { meals.contains(meal) },
                                         set: { if $0 { meals.insert(meal) } else { meals.remove(meal) } })) {
                        Label(plan.mealSlot(for: meal)?.label ?? meal.label, icon: meal.icon)
                    }
                    .tint(meal.color)
                }
            } header: {
                SectionHeader(icon: "fork.knife", title: "Which meals", tint: Theme.foodTint)
            } footer: {
                Text("\(slotCount) meal\(slotCount == 1 ? "" : "s") to plan. Each uses that meal's own target from your day plan.")
            }

            if !meals.isEmpty {
                Section {
                    ForEach(scheduled.filter(meals.contains)) { meal in
                        Stepper(value: Binding(get: { cookTimes[meal] ?? prefs.timesToCook(meal) },
                                               set: { cookTimes[meal] = $0 }),
                                in: 0...CookSplit.maxTimes) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(meal.label)
                                Text(cookDetail(meal)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Stepper(value: $household, in: 0...6, step: 1) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(household == 0 ? "Just me" : "Me + \(Int(household)) more")
                            Text("Shopping and cooking scale; your own portion and log don't.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    DatePicker("Shop and cook on", selection: $prepDate, in: today..., displayedComponents: .date)
                } header: {
                    SectionHeader(icon: "frying.pan.fill", title: "Cooking", tint: Theme.foodTint)
                }
            }

            Section {
                TextField("In the mood for anything? Optional", text: $note, axis: .vertical)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SeedRequest.suggestions(for: meals.count == 1 ? meals.first : nil), id: \.self) { s in
                            Button(s) { toggleSeed(s) }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .tint(note.localizedCaseInsensitiveContains(s) ? Theme.accent : Theme.textDim)
                        }
                    }
                }
                Toggle("Use recipes I've saved", isOn: $useSaved)
                Toggle("Keep meals I've already chosen", isOn: $keepChosen)
            } header: {
                SectionHeader(icon: "sparkles", title: "Preferences", tint: Theme.accent)
            } footer: {
                Text(preferenceFooter)
            }

            if let last = windows.first(where: { $0.statusRaw != "archived" }) {
                Section {
                    Button {
                        repeatPlan(last)
                    } label: {
                        Label("Repeat it from \(sortedDates.first?.formatted(.dateTime.weekday(.wide)) ?? "the first day")",
                              systemImage: "arrow.clockwise")
                    }
                    .disabled(dates.isEmpty)
                    Button(role: .destructive) { confirmDelete = last } label: {
                        Label("Remove this plan", systemImage: "trash")
                    }
                } header: {
                    SectionHeader(icon: "clock.arrow.circlepath", title: "Your last plan", tint: Theme.accent)
                } footer: {
                    Text("\(last.startDate.formatted(.dateTime.month().day())) – \(last.endDate.formatted(.dateTime.month().day())). Repeating makes fresh meals and tasks on new dates — nothing eaten, cooked or bought is copied. Removing it keeps anything you ate, cooked, bought or saved.")
                }
            }

            if let error { Section { RetryRow(message: error) { generate() } } }

            Section {
                Button(action: generate) {
                    Label("Plan with AI", systemImage: "sparkles")
                }
                .buttonStyle(.primaryAction)
                .disabled(slotCount == 0)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .accessibilityIdentifier("planning.generate")

                Button { showManual = true } label: {
                    Label("Choose recipes myself", systemImage: "hand.tap")
                        .frame(maxWidth: .infinity)
                }
                .disabled(slotCount == 0)
                .listRowBackground(Color.clear)
            } footer: {
                Text("Nothing is saved until you review it.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Plan meals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .confirmationDialog("Remove this plan?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Remove plan", role: .destructive) {
                if let window = confirmDelete {
                    do { try FoodPlanningStore(context: context, plan: plan).deleteWindow(window) }
                    catch { self.error = error.localizedDescription }
                }
            }
        } message: {
            Text("Its open meals and cooking go. Anything you ate, cooked, bought or saved stays.")
        }
    }

    private func repeatPlan(_ window: MealPlanWindow) {
        guard let start = sortedDates.first else { return }
        do {
            try FoodPlanningStore(context: context, plan: plan).repeatWindow(window, startingOn: start, profile: profile)
            Haptics.success()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func preset(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title) { Haptics.tap(); action() }
            .font(.caption.bold())
            .buttonStyle(.bordered)
            .tint(Theme.accent)
    }

    private var slotCount: Int {
        dates.count * meals.count - (prefs.lunchOnWorkDaysOnly && meals.contains(.lunch) ? dates.filter { !prefs.isWorkDay($0) }.count : 0)
    }

    private var preferenceFooter: String {
        var parts: [String] = []
        let r = FoodRestrictions(plan: plan)
        if !r.isEmpty { parts.append(r.promptText) }
        if !plan.preferredStores.isEmpty { parts.append("Shopping at \(plan.preferredStores.joined(separator: ", ")).") }
        parts.append("Change these in Settings → Food → Food Preferences.")
        return parts.joined(separator: " ")
    }

    private func cookDetail(_ meal: Meal) -> String {
        let times = cookTimes[meal] ?? prefs.timesToCook(meal)
        switch times {
        case 0: return "No cooking — no-cook or ready to eat"
        case 1: return "Cook once for all of them"
        default: return "\(CookSplit.label(times)): \(times) different dishes"
        }
    }

    private func toggleSeed(_ s: String) {
        if note.localizedCaseInsensitiveContains(s) {
            note = note.replacingOccurrences(of: s, with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ", ,", with: ",")
                .trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        } else {
            note = note.isEmpty ? s : "\(note), \(s)"
        }
    }

    private func seed() {
        guard dates.isEmpty else { return }
        let start = max(cal.startOfDay(for: startDate), today)
        let first = start == today ? (cal.date(byAdding: .day, value: 1, to: today) ?? today) : start
        dates = Set((0..<5).compactMap { cal.date(byAdding: .day, value: $0, to: first) })
        meals = Set([Meal.lunch, .dinner].filter(scheduled.contains))
        if meals.isEmpty, let any = scheduled.first { meals = [any] }
        household = prefs.householdPortions
        prepDate = max(today, cal.date(byAdding: .day, value: -1, to: first) ?? today)
    }

    // MARK: Generating

    /// Each step as it happens, with what it found, and the time so far.
    private var working: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Card(title: "Planning your meals", icon: "sparkles", tint: Theme.accent) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let seconds = Int(progress.elapsed(now: context.date))
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(progress.activeTitle ?? "Finishing up")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(seconds) s")
                                    .font(.system(.subheadline).bold())
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.accent)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("planning.elapsed")
                            if progress.isSlow(now: context.date) {
                                Text("This is taking longer than usual. It stops by itself at \(Int(MealPlannerAI.planSeconds)) seconds, or you can go another way now.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button {
                                    stop()
                                    phase = .setup
                                    showManual = true
                                } label: {
                                    Label("Choose recipes myself", systemImage: "hand.tap").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("planning.slow.manual")
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(progress.steps) { step in
                        HStack(alignment: .top, spacing: 12) {
                            Group {
                                switch step.state {
                                case .active: ProgressView().tint(Theme.accent)
                                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                                case .skipped: Image(systemName: "minus.circle").foregroundStyle(Theme.textDim)
                                case .waiting: Image(systemName: "circle").foregroundStyle(Theme.textDim)
                                }
                            }
                            .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.state == .skipped ? "\(step.title) — not needed" : step.title)
                                    .font(.subheadline.weight(step.state == .active ? .semibold : .regular))
                                    .foregroundStyle(step.state == .waiting || step.state == .skipped ? .secondary : .primary)
                                if let detail = step.detail {
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .animation(.easeInOut(duration: 0.2), value: step.detail)
                        .animation(.easeInOut(duration: 0.2), value: step.state)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))

                Text("Usually 10 to 30 seconds. Nothing is saved until you review it.")
                    .font(.caption2).foregroundStyle(Theme.textDim)

                Button("Cancel") {
                    stop()
                    phase = .setup
                }
                .accessibilityIdentifier("planning.cancel")
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
            }
            .padding()
        }
        .brandBackground()
        .navigationTitle("Planning")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
    }

    /// Ends the run, and makes sure anything it still sends back is ignored.
    private func stop() {
        run?.cancel()
        run = nil
        runID = UUID()
    }

    private func generate() {
        guard phase != .working else { return }
        Keyboard.dismiss()
        stop()
        error = nil
        // Remember the cooking choices as the new defaults.
        plan.updateFoodPlanning { p in
            for (meal, times) in cookTimes { p.setTimesToCook(times, for: meal) }
            p.householdPortions = household
        }
        try? context.save()

        progress = PlanningProgress.newRun()
        progress.start("targets")
        phase = .working
        let store = FoodPlanningStore(context: context, plan: plan)
        var slots = FoodPlanningContextBuilder.slots(for: sortedDates, meals: meals, plan: plan, profile: profile,
                                                     prefs: plan.foodPlanning)
            .filter { !$0.isPast }
        if keepChosen {
            slots = slots.filter { slot in
                !store.assignments(on: slot.date).contains { $0.occurrenceKey == slot.occurrenceKey && $0.status != .ateElse }
            }
        }
        guard !slots.isEmpty else {
            phase = .setup
            error = "Every meal you picked already has food chosen. Turn off “Keep meals I've already chosen” to replan them."
            return
        }
        progress.note("\(slots.count) meal\(slots.count == 1 ? "" : "s") across \(Set(slots.map(\.date)).count) day\(Set(slots.map(\.date)).count == 1 ? "" : "s")", on: "targets")
        progress.start("taste")
        let taste = TasteProfile(ratings: prefs.ratings, rejectedIdeas: prefs.rejectedIdeas)
        progress.note(taste.summary ?? "Nothing rated yet. Ratings are used in your next plan.", on: "taste")
        let restrictions = FoodRestrictions(plan: plan)
        let library = ((try? context.fetch(FetchDescriptor<SavedMeal>())) ?? [])
            .filter { $0.inLibrary && $0.hasRecipeDetails && !taste.rejects($0.name, uid: $0.uidRaw) }
        let catalog = RecipeCatalog.current()?.usable(taste: taste, restrictions: restrictions) ?? []
        let recent = store.allAssignments().filter { $0.date >= cal.date(byAdding: .day, value: -14, to: today)! }.map(\.title)
        let req = PlanRequest(
            slots: slots,
            cookTimes: Dictionary(uniqueKeysWithValues: meals.map { ($0, cookTimes[$0] ?? prefs.timesToCook($0)) }),
            restrictions: restrictions, prefs: plan.foodPlanning, stores: plan.preferredStores, mode: profile.mode,
            saved: useSaved ? library.prefix(12).map {
                PlanRequest.SavedSummary(uid: $0.ensureUID(), name: $0.name, calories: $0.caloriesPerServing,
                                         protein: $0.proteinPerServing, packable: $0.packsWell, freezes: $0.keepsFrozen)
            } : [],
            ideas: SeedRequest(text: note).ranked(catalog),
            taste: taste, note: note, previousNames: Array(Set(recent)).prefix(12).map { $0 },
            household: household)
        let id = UUID()
        runID = id
        let print = fingerprint
        run = Task {
            progress.start("plan")
            if !note.isEmpty { progress.note("You asked for: \(note)", on: "plan") }
            do {
                let result = try await MealPlannerAI().makePlan(req) { step, detail in
                    Task { @MainActor in
                        guard runID == id else { return }
                        if step == "plan" {
                            if let detail { progress.note(detail, on: "plan") }
                        } else {
                            progress.start(step)
                            if let detail { progress.note(detail, on: step) }
                        }
                    }
                }
                // Stale: cancelled, or replaced by a newer run.
                guard runID == id, !Task.isCancelled else { return }
                guard print == fingerprint else { phase = .setup; return }
                progress.finish()
                draft = result
                request = req
                phase = .review
            } catch {
                guard runID == id else { return }
                phase = .setup
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Review

/// Everything the draft would do, before any of it is saved: the meals and
/// portions, the cooking, the shopping, and anything it couldn't satisfy.
struct MealPlanReviewView: View {
    @Environment(\.modelContext) private var context
    let plan: Plan
    @State var draft: DraftPlan
    let request: PlanRequest
    let prepDate: Date
    let note: String
    let onDone: () -> Void
    let onBack: () -> Void

    @State private var servings: [String: Double] = [:]
    @State private var swapping: PlannedMealSlot?
    @State private var error: String?
    @State private var saving = false

    private var slots: [PlannedMealSlot] { request.slots }
    private var recipes: [String: DraftRecipe] { Dictionary(uniqueKeysWithValues: draft.recipes.map { ($0.key, $0) }) }
    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    private func savedRecipe(_ key: String) -> SavedMeal? { draft.savedKeys[key].flatMap { store.recipe($0) } }

    private func info(for key: String) -> (name: String, per: ServingNutrition, active: Int, elapsed: Int)? {
        if let r = recipes[key] { return (r.name, r.perPortion, r.activeMinutes, r.totalMinutes ?? r.activeMinutes) }
        if let s = savedRecipe(key) { return (s.name, s.servingNutrition, s.activeMinutesValue, s.elapsedMinutes) }
        return nil
    }

    private func portion(_ slot: PlannedMealSlot, _ per: ServingNutrition) -> Double {
        servings[slot.id] ?? PortionFit.servings(for: slot.calories, perServing: per.calories)
    }

    var body: some View {
        PanelForm {
            summarySection
            issuesSection
            ForEach(Dictionary(grouping: slots, by: \.date).keys.sorted(), id: \.self) { date in
                Section {
                    ForEach(slots.filter { $0.date == date }) { slot in slotRow(slot) }
                } header: {
                    Text(date.formatted(.dateTime.weekday(.wide).month().day()))
                }
            }
            Section {
                ForEach(draft.recipes) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.name).font(.subheadline.weight(.semibold))
                        if !r.summary.isEmpty { Text(r.summary).font(.caption).foregroundStyle(.secondary) }
                        Text(r.sourceName.map { "Adapted from \($0)" } ?? "Created by Steady's AI")
                            .font(.caption2).foregroundStyle(Theme.accent)
                    }
                }
            } header: {
                SectionHeader(icon: "book.closed.fill", title: "Recipes in this plan", tint: Theme.foodTint)
            }
        }
        .themedForm()
        .navigationTitle("Review plan")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Back", action: onBack) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save plan", action: accept).bold().disabled(draft.placements.isEmpty || saving)
                    .accessibilityIdentifier("planning.accept")
            }
        }
        .sheet(item: $swapping) { slot in
            NavigationStack {
                ReviewSwapSheet(plan: plan, slot: slot, draft: $draft, request: request)
            }
            .themedRoot()
        }
    }

    private var summarySection: some View {
        let used = Set(draft.placements.map(\.recipeKey))
        let cooked = used.compactMap { key -> (Int, Int)? in
            guard let i = info(for: key) else { return nil }
            if let r = recipes[key], r.makeFresh { return nil }
            return (i.active, i.elapsed)
        }
        let active = cooked.map(\.0).reduce(0, +)
        let longest = cooked.map(\.1).max() ?? 0
        let demand = Set(draft.recipes.flatMap { $0.ingredients.map { GroceryPlanner.normalize($0.name) } })
        let covered = demand.filter { plan.foodPlanning.staples.contains($0) || plan.foodPlanning.pantry[$0]?.quantity == nil && plan.foodPlanning.pantry[$0] != nil }
        let unresolved = draft.recipes.flatMap(\.ingredients).filter { !$0.isResolved }.count
        let freezer = draft.recipes.filter(\.freezes).count
        return Section {
            LabeledContent("Meals", value: "\(draft.placements.count) of \(slots.count)")
            LabeledContent("Cooking", value: cooked.isEmpty ? "None" : "\(cooked.count) session\(cooked.count == 1 ? "" : "s") · \(active) min hands-on")
            if longest > active + 15 {
                LabeledContent("Longest wait", value: FoodPlanningStore.duration(longest))
            }
            LabeledContent("Shop and cook", value: prepDate.formatted(.dateTime.weekday(.wide)))
            LabeledContent("Groceries", value: "\(demand.count - covered.count) to buy\(covered.isEmpty ? "" : " · \(covered.count) already have")")
            if unresolved > 0 {
                Label("\(unresolved) ingredient amount\(unresolved == 1 ? "" : "s") to check on the list", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if freezer > 0 {
                Label("Some portions go in the freezer and get a thaw reminder", icon: "snowflake")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Prices aren't estimated here — get them from Groceries if you want them.")
                .font(.caption2).foregroundStyle(Theme.textDim)
        } header: {
            SectionHeader(icon: "list.bullet.clipboard.fill", title: "This plan", tint: Theme.accent)
        }
    }

    @ViewBuilder
    private var issuesSection: some View {
        let blocking = draft.issues.filter { $0.severity == .blocking }
        let review = draft.issues.filter { $0.severity == .reviewable }
        if !draft.unfilled.isEmpty || !blocking.isEmpty {
            Section {
                ForEach(blocking) { Label($0.message, systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(Theme.danger) }
                if !draft.unfilled.isEmpty {
                    Text("\(draft.unfilled.count) meal\(draft.unfilled.count == 1 ? " is" : "s are") left open — tap one to choose something.")
                        .font(.footnote)
                }
            } header: {
                SectionHeader(icon: "exclamationmark.octagon.fill", title: "Couldn't fill safely", tint: Theme.danger)
            }
        }
        if !review.isEmpty {
            Section {
                ForEach(review) { Text($0.message).font(.footnote) }
            } header: {
                SectionHeader(icon: "exclamationmark.triangle.fill", title: "Worth a look", tint: Theme.warn)
            }
        }
    }

    private func slotRow(_ slot: PlannedMealSlot) -> some View {
        let placement = draft.placements.first { $0.slotID == slot.id }
        let i = placement.flatMap { info(for: $0.recipeKey) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(slot.label, icon: slot.meal.icon).font(.caption.bold()).foregroundStyle(slot.meal.color)
                Spacer()
                Text("aim ~\(slot.calories) cal").font(.caption2).foregroundStyle(Theme.textDim)
            }
            if let i {
                let s = portion(slot, i.per)
                let n = i.per.scaled(by: s)
                Text(i.name).font(.subheadline.weight(.semibold))
                Stepper(value: Binding(get: { s }, set: { servings[slot.id] = $0 }), in: 0.25...4, step: 0.25) {
                    Text("\(QuantityFormatter.servings(s)) portion · \(n.calories) cal · \(n.protein) g protein")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let fit = PortionFit.describe(PortionFit.fit(calories: n.calories, protein: n.protein,
                                                                targetCalories: slot.calories, targetProtein: slot.proteinGrams)) {
                    Text(fit).font(.caption2).foregroundStyle(Theme.warn)
                }
            } else {
                Text("Open").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Button(i == nil ? "Choose" : "Swap") { swapping = slot }.font(.caption.bold())
                if i != nil {
                    Button("Leave open", role: .destructive) {
                        draft.placements.removeAll { $0.slotID == slot.id }
                        draft.unfilled.append(slot.id)
                    }
                    .font(.caption)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private func accept() {
        saving = true
        do {
            try store.install(draft, request: request, prepDate: prepDate, note: note, servings: servings)
            Haptics.success()
            onDone()
        } catch {
            saving = false
            self.error = error.localizedDescription
        }
    }
}

/// Swap one meal in a draft: the plan's own alternatives, your saved
/// recipes, or a fresh idea.
struct ReviewSwapSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let slot: PlannedMealSlot
    @Binding var draft: DraftPlan
    let request: PlanRequest

    @State private var allUses = false
    @State private var working: String?
    @State private var error: String?
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]

    private var currentKey: String? { draft.placements.first { $0.slotID == slot.id }?.recipeKey }
    private var uses: Int { currentKey.map { key in draft.placements.filter { $0.recipeKey == key }.count } ?? 0 }
    private var alternatives: [RecipeIdea] { currentKey.flatMap { draft.alternatives[$0] } ?? [] }

    var body: some View {
        PanelForm {
            if uses > 1 {
                Section("Change") {
                    ChoiceRows(selection: $allUses, options: [
                        .init(value: false, label: "Just this meal"),
                        .init(value: true, label: "All \(uses) meals with this dish")
                    ])
                }
            }
            if let error { Section { Text(error).font(.footnote).foregroundStyle(Theme.danger) } }
            if !alternatives.isEmpty {
                Section("Other dishes that fit") {
                    ForEach(alternatives) { idea in
                        Button { Task { await useIdea(idea) } } label: { ideaRow(idea) }
                            .disabled(working != nil)
                    }
                }
            }
            let library = saved.filter { $0.inLibrary && $0.hasRecipeDetails }
            if !library.isEmpty {
                Section("Your recipes") {
                    ForEach(library) { recipe in
                        Button { useSaved(recipe) } label: {
                            HStack {
                                FoodImage(url: recipe.imageURL).frame(width: 40, height: 40)
                                VStack(alignment: .leading) {
                                    Text(recipe.name).foregroundStyle(.primary)
                                    Text(recipe.servingSummary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Button { Task { await surprise() } } label: {
                    HStack {
                        Label("Something new", systemImage: "sparkles")
                        Spacer()
                        if working == "new" { ProgressView() }
                    }
                }
                .disabled(working != nil)
            }
        }
        .themedForm()
        .navigationTitle(slot.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func ideaRow(_ idea: RecipeIdea) -> some View {
        HStack(spacing: 10) {
            FoodImage(url: idea.imageURL).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.title).foregroundStyle(.primary)
                Text(idea.reason()).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(idea.sourceName ?? "AI idea").font(.caption2).foregroundStyle(Theme.textDim)
            }
            Spacer()
            if working == idea.id.uuidString { ProgressView() }
        }
    }

    private func replace(with key: String) {
        let old = currentKey
        draft.placements = draft.placements.map { p in
            (p.slotID == slot.id || (allUses && p.recipeKey == old)) ? .init(slotID: p.slotID, recipeKey: key) : p
        }
        if !draft.placements.contains(where: { $0.slotID == slot.id }) {
            draft.placements.append(.init(slotID: slot.id, recipeKey: key))
        }
        draft.unfilled.removeAll { $0 == slot.id }
        let used = Set(draft.placements.map(\.recipeKey))
        draft.recipes.removeAll { !used.contains($0.key) }
        draft.issues.removeAll { $0.slotID == slot.id }
        Haptics.success()
        dismiss()
    }

    private func useSaved(_ recipe: SavedMeal) {
        let key = "s-\(recipe.ensureUID())"
        draft.savedKeys[key] = recipe.ensureUID()
        replace(with: key)
    }

    private func add(_ recipe: DraftRecipe) {
        var recipe = recipe
        recipe.key = "x-\(UUID().uuidString.prefix(6))"
        draft.recipes.append(recipe)
        replace(with: recipe.key)
    }

    private func useIdea(_ idea: RecipeIdea) async {
        if let uid = idea.recipeUID, let saved = saved.first(where: { $0.uidRaw == uid }) { useSaved(saved); return }
        working = idea.id.uuidString
        defer { working = nil }
        do {
            let portions = max(1, allUses ? uses : 1)
            add(try await MealPlannerAI().recipe(from: idea, for: slot, servings: portions, restrictions: request.restrictions))
        } catch { self.error = error.localizedDescription }
    }

    private func surprise() async {
        working = "new"
        defer { working = nil }
        do {
            let avoid = draft.recipes.map(\.name)
            if let r = try await MealPlannerAI().cookIdeas(for: slot, count: 1, maxMinutes: nil,
                                                           noMicrowave: slot.isWorkDay && !request.prefs.workHasMicrowave,
                                                           restrictions: request.restrictions, stores: request.stores,
                                                           avoid: avoid, taste: request.taste).first {
                add(r)
            }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Manual

/// Plan without AI: put saved recipes on the meals you picked.
struct ManualPlanView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    let profile: UserProfile
    let dates: [Date]
    let meals: Set<Meal>

    @State private var picking: PlannedMealSlot?
    @State private var slots: [PlannedMealSlot] = []
    @Query private var assignments: [MealAssignment]

    var body: some View {
        PanelForm {
            if slots.isEmpty {
                Text("No meals to plan on those days.").foregroundStyle(.secondary)
            }
            ForEach(Dictionary(grouping: slots, by: \.date).keys.sorted(), id: \.self) { date in
                Section(date.formatted(.dateTime.weekday(.wide).month().day())) {
                    ForEach(slots.filter { $0.date == date }) { slot in
                        let chosen = assignments.first {
                            Calendar.current.isDate($0.date, inSameDayAs: slot.date) && $0.occurrenceKey == slot.occurrenceKey && $0.status == .planned
                        }
                        Button { picking = slot } label: {
                            HStack {
                                Label(slot.label, icon: slot.meal.icon).foregroundStyle(slot.meal.color)
                                Spacer()
                                Text(chosen?.title ?? "Choose").foregroundStyle(chosen == nil ? Theme.accent : .secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            Section {
                Text("Groceries and prep update as you go. Recipes with ingredients add to your list; saved quick meals just log.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .themedForm()
        .navigationTitle("Choose recipes")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            slots = FoodPlanningContextBuilder.slots(for: dates, meals: meals, plan: plan, profile: profile, prefs: plan.foodPlanning)
        }
        .sheet(item: $picking) { slot in
            NavigationStack { RecipePickerView(plan: plan, target: MealPickTarget(slot: slot)) }.themedRoot()
        }
    }
}

/// Pick a saved meal or recipe for one meal.
struct RecipePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let target: MealPickTarget
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]
    @State private var search = ""
    @State private var error: String?

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    var body: some View {
        let library = saved.filter { $0.inLibrary && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        PanelList {
            if let error { Text(error).foregroundStyle(Theme.danger) }
            if library.isEmpty {
                Text("Nothing saved yet. Save recipes from meal ideas, or add one from a link in Saved meals & recipes.")
                    .foregroundStyle(.secondary)
            }
            ForEach(library) { recipe in
                Button { pick(recipe) } label: {
                    HStack(spacing: 10) {
                        FoodImage(url: recipe.imageURL).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recipe.name).foregroundStyle(.primary)
                            let s = PortionFit.servings(for: target.calories, perServing: recipe.caloriesPerServing)
                            Text(recipe.isReference ? recipe.servingSummary : "\(QuantityFormatter.servings(s)) portion · \(Int((Double(recipe.caloriesPerServing) * s).rounded())) cal\(recipe.hasRecipeDetails ? " · cook" : " · log as is")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .scrollContentBackground(.hidden)
        .brandBackground()
        .navigationTitle("\(target.label), \(target.dayName)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func pick(_ recipe: SavedMeal) {
        var choice = store.choice(for: recipe)
        if target.calories > 0 { choice.servings = PortionFit.servings(for: target.calories, perServing: recipe.caloriesPerServing) }
        do {
            try store.assign(choice, date: target.date, meal: target.meal, occurrenceKey: target.occurrenceKey,
                             label: target.label, targetCalories: target.calories, targetProtein: target.protein)
            Haptics.success()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
