import SwiftUI
import SwiftData
import WidgetKit

// MARK: - Which cards, in what order

/// Every card a dashboard can show. The raw values are saved; don't rename.
enum DashCard: String, CaseIterable, Codable, Identifiable {
    case today, training, fuel, friends, weight, sleep, hydration, sessionFuel, cycle, health,
         movement, fasting, weekLoad, milestones, week, form, race, discover

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "Today"
        case .training: "Today's Training"
        case .fuel: "Fuel Today"
        case .friends: "Friends"
        case .weight: "Weight"
        case .sleep: "Sleep"
        case .hydration: "Hydration"
        case .sessionFuel: "Training Fuel"
        case .cycle: "Cycle"
        case .health: "General Health"
        case .movement: "Movement"
        case .fasting: "Fasting"
        case .weekLoad: "Week Ahead"
        case .milestones: "Milestones"
        case .week: "This Week"
        case .form: "Fitness & Form"
        case .race: "Race"
        case .discover: "Discover"
        }
    }

    var icon: String {
        switch self {
        case .today: "sun.max.fill"
        case .training: "figure.run"
        case .fuel, .sessionFuel: "fork.knife"
        case .friends: "person.2.fill"
        case .weight: "scalemass.fill"
        case .sleep: "bed.double.fill"
        case .hydration: "drop.fill"
        case .cycle: "circle.dotted"
        case .health: "heart.text.square.fill"
        case .movement: "figure.walk"
        case .fasting: "timer"
        case .weekLoad: "chart.bar.fill"
        case .milestones: "rosette"
        case .week: "calendar"
        case .form: "waveform.path.ecg.rectangle.fill"
        case .race: "flag.checkered"
        case .discover: "safari.fill"
        }
    }
}

/// Someone's own arrangement of a dashboard.
struct DashboardLayout: Codable, Equatable {
    var order: [DashCard] = []
    var hidden: Set<DashCard> = []

    /// `defaults` in this person's order. A card they've never seen (new in an
    /// update, or just switched on) slots in after its usual neighbour rather
    /// than landing at the bottom where nobody finds it.
    func arranged(_ defaults: [DashCard]) -> [DashCard] {
        var result = order.filter(defaults.contains)
        for (i, card) in defaults.enumerated() where !result.contains(card) {
            let before = defaults[..<i].last { result.contains($0) }
            let at = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(card, at: at)
        }
        return result
    }

    static func key(_ mode: AppMode) -> String { "dashboard.layout.\(mode.rawValue)" }

    static func load(_ mode: AppMode, from defaults: UserDefaults = .standard) -> DashboardLayout {
        defaults.data(forKey: key(mode)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? DashboardLayout()
    }

    func save(_ mode: AppMode, to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key(mode))
    }
}

// MARK: - The dashboard around the cards

/// What the three dashboards share: the header over the sky, quick logging,
/// the toolbar, the person's own card order, and the day rolling over.
struct DashboardShell<Accessory: View, CardView: View>: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    let plan: Plan
    let profile: UserProfile
    /// Cards on offer right now, in their default order.
    let cards: [DashCard]
    let line: (Date) -> String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var card: (DashCard, Date) -> CardView

    @State private var today = Calendar.current.startOfDay(for: Date())
    @State private var layout: DashboardLayout
    @Environment(\.showSettings) private var showSettings
    @State private var editing = false
    @State private var logging: QuickLogRow.Sheet?
    /// Scrolled past the greeting.
    @State private var slim = false

    init(plan: Plan, profile: UserProfile, cards: [DashCard], line: @escaping (Date) -> String,
         @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder card: @escaping (DashCard, Date) -> CardView) {
        self.plan = plan
        self.profile = profile
        self.cards = cards
        self.line = line
        self.accessory = accessory()
        self.card = card
        _layout = State(initialValue: .load(profile.mode))
    }

    var body: some View {
        let targets = TargetBook(profile: profile, plan: plan)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                        .visualEffect { view, proxy in
                            let y = min(0, proxy.frame(in: .scrollView).minY)
                            return view.opacity(1 + y / 90).scaleEffect(max(0.85, 1 + y / 500), anchor: .topLeading)
                        }
                    FinishSetupCard(plan: plan, profile: profile)
                    NewBudgetNote()
                    NewYearCard(plan: plan, profile: profile)
                    QuickLogRow(plan: plan, date: today, sheet: $logging)
                    UpNextRow(plan: plan, profile: profile, date: today)
                    ForEach(layout.arranged(cards).filter { !layout.hidden.contains($0) }) { id in
                        card(id, today)
                    }
                    Button { editing = true } label: {
                        Label("Arrange cards", systemImage: "slider.horizontal.3")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("dashboard.arrange")
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 84 } action: { _, past in
                withAnimation(.easeInOut(duration: 0.2)) { slim = past }
            }
            .refreshesAllData(plan: plan, profile: profile)
            .brandBackground(horizon: plan.startHistory.event?.countdown(from: today) == nil ? 216 : 240, visitors: true)
            .navigationDestination(for: Date.self) { d in
                DayDetailView(plan: plan, profile: profile, date: d)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: today) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.pencil")
                            Text("Today")
                        }
                        .font(.headline)
                    }
                    .accessibilityIdentifier("dashboard.today")
                }
                ToolbarItem(placement: .principal) {
                    if slim, plan.tracks(.calories) {
                        CaloriesLeftPill(eaten: plan.dayLog(on: today)?.totalCalories ?? 0, budget: targets.targets(on: today).calories)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        StreakPill(stats: CalorieEngine.streakStats(plan: plan, targets: targets))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $editing) {
                ArrangeCardsView(mode: profile.mode, cards: cards, layout: $layout).themedRoot()
            }
            .modifier(QuickLogSheet(plan: plan, date: today, sheet: $logging))
            .modifier(BadgeWatch(plan: plan, profile: profile))
            // An app left open overnight used to keep showing, and logging to,
            // yesterday.
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                rollOver()
            }
            .onChange(of: scenePhase) { _, phase in if phase == .active { rollOver() } }
        }
    }

    private func rollOver() {
        let now = Calendar.current.startOfDay(for: Date())
        guard now != today else { return }
        today = now
        // A new start may be set for today.
        PlanCopies.update(plan: plan, profile: profile)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.greeting)
                    .font(.title.weight(.semibold))
                Text("Day \(max(0, plan.startDate.days(to: today)) + 1) · \(today.formatted(.dateTime.weekday(.wide).month().day()))")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textDim)
                if let countdown = plan.startHistory.event?.countdown(from: today) {
                    Label(countdown, systemImage: "flag.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("dashboard.event")
                }
                Text(line(today))
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(2, reservesSpace: true)
                    .padding(.top, 3)
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private static var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Up late"
        }
    }
}

extension EnvironmentValues {
    /// Settings belongs to the tab view. Shown by a dashboard, it closed
    /// whenever a change of mode replaced that dashboard.
    @Entry var showSettings: () -> Void = {}
}

/// Why the budget is lower than it was. Once, for people it changed for.
private struct NewBudgetNote: View {
    @AppStorage(TargetHistory.noteKey) private var isShown = false

    var body: some View {
        if isShown {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your calorie budget changed").font(.headline)
                Text("Exercise was being counted twice: once in your everyday budget, and again for each workout. Now rest days are lower and each workout adds what it burns. Past days and your streak haven't changed.")
                    .font(.subheadline).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Got it") { withAnimation { isShown = false } }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("budgetNote.close")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .panel(tint: Theme.accent)
        }
    }
}

/// Drag to reorder, switch off what you don't use.
private struct ArrangeCardsView: View {
    @Environment(\.dismiss) private var dismiss
    let mode: AppMode
    let cards: [DashCard]
    @Binding var layout: DashboardLayout

    var body: some View {
        NavigationStack {
            PanelList {
                Section {
                    ForEach(layout.arranged(cards)) { card in
                        Toggle(isOn: Binding(
                            get: { !layout.hidden.contains(card) },
                            set: { on in
                                if on { layout.hidden.remove(card) } else { layout.hidden.insert(card) }
                            })) {
                            Label(card.label, icon: card.icon)
                        }
                    }
                    .onMove { from, to in
                        var order = layout.arranged(cards)
                        order.move(fromOffsets: from, toOffset: to)
                        // Cards not on offer right now keep their saved place at the end.
                        layout.order = order + layout.order.filter { !order.contains($0) }
                    }
                } footer: {
                    Text("Drag to reorder. Switched-off cards are only hidden; what you log still counts.")
                }
                Section {
                    Button("Reset to default") { withAnimation { layout = DashboardLayout() } }
                        .disabled(layout == DashboardLayout())
                }
            }
            .environment(\.editMode, .constant(.active))
            .themedForm()
            .navigationTitle("Arrange Cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onChange(of: layout) { _, new in new.save(mode) }
        }
    }
}

// MARK: - Quick log

/// Water, food, weight, workout: one tap from the top of the dashboard.
struct QuickLogRow: View {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let date: Date
    @Binding var sheet: Sheet?
    @State private var splash = 0

    enum Sheet: String, Identifiable { case food, weight, workout; var id: String { rawValue } }

    var body: some View {
        let step = plan.waterStep
        HStack(spacing: 8) {
            // Tap logs your usual glass; hold for another size, or to undo.
            Menu {
                ForEach(Self.sizes.filter { abs($0 - step) > 0.1 }, id: \.self) { oz in
                    Button("Add \(Units.water(oz))") { water(oz) }
                }
                Button("Take back \(Units.water(step))", systemImage: "arrow.uturn.backward", role: .destructive) { water(-step) }
            } label: {
                tile("+\(Units.water(step))", "drop.fill", Theme.waterTint)
                    .symbolEffect(.bounce, value: splash)
            } primaryAction: {
                water(step)
            }
            .accessibilityLabel("Log \(Units.waterAmount(step)) \(Units.waterName) of water")
            .accessibilityIdentifier("quick.water")

            button(.food, "Food", "fork.knife", Theme.foodTint)
            button(.weight, "Weight", "scalemass.fill", Theme.weightTint)
            button(.workout, "Workout", "figure.run", Theme.workoutTint)
        }
    }

    private static var sizes: [Double] {
        Units.isMetricWater ? [200, 250, 330, 500, 750, 1000].map(Units.storedWater(ml:)) : [8, 12, 16, 20, 32]
    }

    private func water(_ ounces: Double) {
        let day = ensureDay(plan: plan, date: date)
        day.addWater(ounces)
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        splash += 1
        Haptics.soft()
        guard ounces > 0 else { UndoCenter.shared.clear(); return }
        UndoCenter.shared.add(.water, amount: ounces) { [context] in
            day.addWater(-ounces)
            try? context.save()
            WidgetSnapshot.refreshTotals(from: day)
        }
    }

    private func button(_ which: Sheet, _ title: String, _ icon: String, _ tint: Color) -> some View {
        Button { sheet = which } label: { tile(title, icon, tint) }
            .buttonStyle(.pressable)
            .accessibilityLabel("Log \(title.lowercased())")
            .accessibilityIdentifier("quick.\(which.rawValue)")
    }

    private func tile(_ title: String, _ icon: String, _ tint: Color) -> some View {
        VStack(spacing: 5) {
            Image(icon: icon).font(.body.weight(.semibold)).foregroundStyle(tint)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .panel(radius: 14)
        .contentShape(Rectangle())
    }
}

/// A dial-like weight entry: starts at your last weigh-in, nudged by tenths.
struct WeightQuickSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let day: DayLog
    @State private var text = ""
    @FocusState private var focused: Bool

    private var value: Double? { Double(text).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        VStack(spacing: 18) {
            Text(day.weight == nil ? "Today's weight" : "Update today's weight")
                .font(.headline)
            HStack(spacing: 18) {
                nudge("minus", -0.1)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    TextField("0", text: $text)
                        .keyboardType(.decimalPad)
                        .font(Theme.readout(54))
                        .multilineTextAlignment(.center)
                        .fixedSize()
                        .frame(minWidth: 90)
                        .focused($focused)
                        .onChange(of: text) { _, new in
                            let clean = DayPage.sanitizeWeight(new)
                            if clean != new { text = clean }
                        }
                        .accessibilityLabel("Weight in \(Units.weightName)")
                    Text(Units.weightUnit).foregroundStyle(Theme.textDim)
                }
                nudge("plus", 0.1)
            }
            Button("Save") {
                day.weight = value.map(Units.storedWeight)
                try? context.save()
                Haptics.success()
                dismiss()
            }
            .buttonStyle(.primaryAction)
            .disabled(value == nil)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .keyboardDoneButton()
        .onAppear {
            let last = day.weight ?? plan.days.filter { $0.weight != nil }.max { $0.date < $1.date }?.weight ?? plan.startingWeight
            text = Self.format(Units.shownWeight(last))
        }
    }

    private static func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US")))
    }

    private func nudge(_ icon: String, _ by: Double) -> some View {
        Button {
            text = Self.format(max(1, (value ?? 0) + by))
            Haptics.selection()
        } label: {
            Image(icon: icon)
                .font(.title3.weight(.semibold))
                .frame(width: 48, height: 48)
                .panel(radius: 14)
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(by > 0 ? "Up a tenth" : "Down a tenth")
    }
}

/// What the quick row opens. It goes on the scroll view, not in it: iOS 27
/// rebuilds a sheet opened from inside one when you leave the app and come
/// back, which emptied a half-typed meal.
private struct QuickLogSheet: ViewModifier {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let date: Date
    @Binding var sheet: QuickLogRow.Sheet?

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet) { which in
                let day = ensureDay(plan: plan, date: date)
                Group {
                    switch which {
                    case .food:
                        NavigationStack {
                            FoodSearchView(day: day, meal: plan.suggestedMeal(for: day))
                                .toolbar { closeButton }
                        }
                    case .workout:
                        NavigationStack {
                            WorkoutFormView(day: day, plan: plan)
                                .toolbar { closeButton }
                        }
                    case .weight:
                        WeightQuickSheet(plan: plan, day: day).presentationDetents([.height(300)])
                    }
                }
                .themedRoot()
                .onDisappear {
                    try? context.save()
                    WidgetSnapshot.refreshTotals(from: day)
                    Task { await HealthKitService.shared.syncDay(day) }
                }
            }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { sheet = nil } }
    }
}
