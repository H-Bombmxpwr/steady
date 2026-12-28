import SwiftUI
import SwiftData

/// Multi-step plan setup.
///
/// The first question is which app this is going to be — losing weight,
/// training for something, or just keeping an eye on your health — because
/// almost every later question depends on the answer. An athlete gets asked
/// about their training plan and their sweat rate; someone in a deficit gets
/// asked about a goal weight and a pace; someone tracking general health gets
/// asked neither. Nobody has to wade through the others' questions.
struct OnboardingView: View {
    @Environment(\.modelContext) private var context

    /// The steps that apply to the chosen mode, in order. Rebuilt whenever the
    /// mode changes, so the flow has no dead branches in it.
    private enum Step: Hashable {
        case mode, health, profile, goal, budget, baseline, training

        var title: String {
            switch self {
            case .mode: return "How You'll Use It"
            case .health: return "Watch & Health"
            case .profile: return "About You"
            case .goal: return "Your Goal"
            case .budget: return "Your Budget"
            case .baseline: return "Where You're At"
            case .training: return "Your Training"
            }
        }

        var icon: String {
            switch self {
            case .mode: "sparkles"
            case .health: "heart.fill"
            case .profile: "person.fill"
            case .goal: "flag.fill"
            case .budget: "gauge.with.dots.needle.50percent"
            case .baseline: "scalemass.fill"
            case .training: "figure.run"
            }
        }

        var line: String {
            switch self {
            case .mode: "Pick what matters most"
            case .health: "Fills in the next steps for you"
            case .profile: "For your calorie estimate"
            case .goal: "Where you're headed"
            case .budget: "Worked out from your answers"
            case .baseline: "Your starting point"
            case .training: "How you eat around it"
            }
        }
    }

    @State private var stepIndex = 0

    // Mode
    @State private var mode: AppMode = .weightLoss
    @State private var generalHealth = false

    // Profile
    @State private var birthDate = Calendar.current.date(byAdding: .year, value: -30, to: Date())!
    @State private var sex: BiologicalSex = .male
    @State private var totalHeightInches = 70.0
    @State private var activity: ActivityLevel = .moderate

    // Goals
    @State private var currentWeightText = ""
    @State private var goalWeightText = ""
    @State private var pace = 1.0
    /// Athlete mode: eat at maintenance rather than in a deficit.
    @State private var eatAtMaintenance = true

    // No workout schedule here: a new account starts with an empty week.
    // Workouts are built and scheduled on the Workouts tab, so everything
    // on the Day Plan is something the person actually set up there.

    // Apple Health
    @AppStorage(HealthKitService.enabledKey) private var healthEnabled = false
    @State private var askingHealth = false
    @State private var watch: Watch?
    /// What it filled in, said back.
    @State private var healthFound: String?

    @FocusState private var weightFocused: Bool

    private let paces: [Double] = [0.5, 1.0, 1.5, 2.0]

    private var currentWeight: Double? { NumberBoxText.parse(currentWeightText).map(Units.storedWeight) }
    private var goalWeight: Double? { NumberBoxText.parse(goalWeightText).map(Units.storedWeight) }

    private var steps: [Step] {
        let start: [Step] = HealthKitService.isAvailable ? [.mode, .health, .profile] : [.mode, .profile]
        switch mode {
        case .weightLoss: return start + [.goal, .budget]
        case .athlete: return start + [.training]
        case .generalHealth: return start + [.baseline]
        }
    }

    private var step: Step { steps[min(stepIndex, steps.count - 1)] }

    /// The deficit the plan starts with. Weight loss always has one; an
    /// athlete only during a body-composition block; general health never.
    private var plannedPace: Double {
        switch mode {
        case .weightLoss: return pace
        case .athlete: return eatAtMaintenance ? 0 : pace
        case .generalHealth: return 0
        }
    }

    private var goalsValid: Bool {
        guard let c = currentWeight else { return false }
        guard c > 50 && c < 800 else { return false }
        // An athlete at maintenance never needs a goal weight, and general
        // health isn't aiming at one at all.
        if mode == .generalHealth { return true }
        if mode == .athlete && eatAtMaintenance { return true }
        guard let g = goalWeight else { return false }
        return g > 50 && g <= c
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .mode: modeStep
                case .health: healthStep
                case .profile: profileStep
                case .goal: goalsStep
                case .budget: budgetStep
                case .baseline: baselineStep
                case .training: trainingStep
                }
            }
            .environment(\.defaultMinListHeaderHeight, 0)
            .themedForm(horizon: 206)
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .id(step)
            .transition(.opacity)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // On every step, so the bar and what's under it never jump.
                ToolbarItem(placement: .principal) {
                    Text("Steady").font(.headline).foregroundStyle(Theme.gradient)
                }
                if stepIndex > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back", systemImage: "chevron.left") { move(-1) }
                            .accessibilityIdentifier("setup.back")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { weightFocused = false }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .themedRoot()
    }

    private func advance() { move(1) }

    /// Anything already typed changes with the units.
    private func switchUnits(metric: Bool) {
        let current = currentWeight, goal = goalWeight
        UnitSettings.shared.use(metric: metric)
        if let current { currentWeightText = Units.weightField(current) }
        if let goal { goalWeightText = Units.weightField(goal) }
    }

    private func move(_ by: Int) {
        weightFocused = false
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.22)) {
            stepIndex = max(0, min(stepIndex + by, steps.count - 1))
        }
    }

    // MARK: Around every step

    /// Over the sky, like the dashboard's greeting.
    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: step.icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 46, height: 46)
                .panel(radius: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(.title2.weight(.bold))
                Text(step.line).font(.subheadline).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    /// How far along, and the one way forward, always in the same place.
    private var footer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule()
                        .fill(i <= stepIndex ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.textDim.opacity(0.3)))
                        .frame(width: 3, height: i == stepIndex ? 14 : 8)
                }
            }
            .frame(height: 14)
            .accessibilityElement()
            .accessibilityLabel("Step \(stepIndex + 1) of \(steps.count)")
            Button(nextTitle, action: next)
                .buttonStyle(.primaryAction)
                .disabled(!canContinue)
                .accessibilityIdentifier("setup.next")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.background.opacity(0.94).ignoresSafeArea(edges: .bottom))
    }

    private var nextTitle: String {
        if step == steps.last { return "Start Tracking" }
        return step == .health && !healthEnabled ? "Not Now" : "Continue"
    }

    private var canContinue: Bool {
        switch step {
        case .goal, .baseline, .training: return goalsValid
        default: return true
        }
    }

    private func next() {
        if step == steps.last { createPlan() } else { advance() }
    }

    // MARK: Mode

    private var modeStep: some View {
        PanelForm {
            Section {
                ForEach(AppMode.allCases) { option in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { mode = option }
                        // An athlete at maintenance has no pace; someone in a
                        // deficit does. Keep the two consistent.
                        eatAtMaintenance = option != .weightLoss
                        Haptics.selection()
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: mode == option ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(mode == option ? Theme.accent : .secondary)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                Label(option.label, systemImage: option.icon)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(option.pitch)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("What are you here for?")
            } footer: {
                Text(mode.detail + "\n\nYou can switch modes later in Settings without losing anything you've logged.")
            }

            // The health metrics are the whole of general-health mode, so
            // there's nothing to opt into there — only the other two modes
            // get the add-on question.
            if !mode.includesGeneralHealth {
                Section {
                    Toggle("Also track general health", isOn: $generalHealth)
                } footer: {
                    Text("Adds fiber, sodium, and added sugar to your day, and turns on blood-work tracking. Useful if you care about more than the number on the scale or the stopwatch.")
                }
            }

            Section {
                RestoreButton()
            } footer: {
                Text("Used Steady before? A backup file brings everything back and skips setup.")
            }
        }
    }

    // MARK: Apple Health

    private var healthStep: some View {
        PanelForm {
            Section {
                WatchChoices(selected: watch) { picked in withAnimation(.easeOut(duration: 0.2)) { watch = picked } }
            } header: {
                Text("Do you wear a watch?")
            }
            Section {
                Label("Workouts from your watch or Strava", systemImage: "figure.run")
                Label("Sleep, steps and weigh-ins", systemImage: "bed.double.fill")
                Label("Your height, weight and birth date, so you don't type them", systemImage: "person.fill")
            } header: {
                Text("Apple Health brings in")
            } footer: {
                Text("What you log in Steady goes back to Health too. It all stays on this iPhone, and you can change any of this in Settings, under Devices and Connections.")
            }
            Section {
                if healthEnabled, !askingHealth {
                    Label(healthFound.map { "Connected. Filled in \($0)." } ?? "Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                } else {
                    Button { connectHealth() } label: {
                        Label("Connect Apple Health", systemImage: "heart.fill")
                    }
                    .disabled(askingHealth)
                    .accessibilityIdentifier("setup.health")
                }
            }
        }
    }

    private func connectHealth() {
        askingHealth = true
        Task { @MainActor in
            defer { askingHealth = false }
            guard await HealthKitService.shared.requestAuthorization(forSetup: true) else { return }
            healthEnabled = true
            let me = await HealthKitService.shared.aboutMe()
            var found: [String] = []
            if let height = me.heightInches, (36...95).contains(height) {
                totalHeightInches = height
                found.append("height")
            }
            if let weight = me.weightLbs, (51..<800).contains(weight) {
                currentWeightText = Units.weightField(weight)
                found.append("weight")
            }
            if let birth = me.birthDate { birthDate = birth; found.append("birth date") }
            if let known = me.sex { sex = known; found.append("sex") }
            healthFound = found.isEmpty ? nil : found.formatted(.list(type: .and))
        }
    }

    // MARK: Profile

    private var profileStep: some View {
        PanelForm {
            Section(footer: Text("Used only to estimate your daily calorie burn. Everything stays on this device.")) {
                DatePicker("Birth date", selection: $birthDate, in: ...Date(), displayedComponents: .date)
                Picker("Sex", selection: $sex) {
                    ForEach(BiologicalSex.allCases) { Text($0.label).tag($0) }
                }
                HeightPicker(inches: $totalHeightInches)
                Picker("Units", selection: Binding(get: { UnitSettings.shared.weight == .kg }, set: { switchUnits(metric: $0) })) {
                    Text("lb, ft, oz").tag(false)
                    Text("kg, cm, ml").tag(true)
                }
                .accessibilityIdentifier("setup.units")
            }
            Section {
                Picker("Activity", selection: $activity) {
                    ForEach(ActivityLevel.allCases) { level in
                        Text(level.label).tag(level)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Text(activity.detail).font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("Activity Level")
            } footer: {
                if mode == .athlete {
                    Text("Describe life outside training — your job and your daily moving around. Your sessions are counted separately, one at a time, so don't count them twice here.")
                }
            }
        }
    }

    // MARK: Goal (weight loss)

    private var goalsStep: some View {
        PanelForm {
            Section("Weight") {
                TextField("Current weight (\(Units.weightUnit))", text: $currentWeightText)
                    .keyboardType(.decimalPad)
                    .focused($weightFocused)
                TextField("Goal weight (\(Units.weightUnit))", text: $goalWeightText)
                    .keyboardType(.decimalPad)
                    .focused($weightFocused)
            }
            Section(footer: Text("\(Units.weightUnit == "kg" ? "0.5–1 kg" : "1–2 lb") per week is the widely recommended sustainable range.")) {
                Picker("Pace", selection: $pace) {
                    ForEach(paces, id: \.self) { p in
                        Text(Units.pace(p)).tag(p)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }

    // MARK: Budget preview (weight loss)

    private var budgetStep: some View {
        PanelForm {
            if let c = currentWeight, let g = goalWeight {
                let age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 30
                let tdee = CalorieEngine.tdee(sex: sex, weightLbs: c, heightInches: totalHeightInches,
                                              ageYears: age, activity: activity)
                let budget = CalorieEngine.dailyBudget(tdee: tdee, paceLbsPerWeek: pace, sex: sex)
                let protein = CalorieEngine.proteinTargetGrams(goalWeightLbs: g)
                let weeks = pace > 0 ? (c - g) / pace : 0
                let projected = Calendar.current.date(byAdding: .day, value: Int(weeks * 7), to: Date())

                Section("Daily Targets") {
                    row("Maintenance (TDEE)", "\(Int(tdee.rounded())) cal")
                    row("Calorie budget", "\(budget) cal")
                    row("Protein target", "\(protein) g")
                }
                Section(footer: Text("Your budget adjusts automatically as your weight changes. You can override it later in Settings.")) {
                    if let projected, g < c {
                        row("Est. goal date", projected.formatted(date: .abbreviated, time: .omitted))
                    }
                    row("Total to lose", Units.weight(c - g, 1...1))
                }
            }
        }
    }

    // MARK: Baseline (general health)

    private var baselineStep: some View {
        PanelForm {
            Section {
                TextField("Current weight (\(Units.weightUnit))", text: $currentWeightText)
                    .keyboardType(.decimalPad)
                    .focused($weightFocused)
            } header: {
                Text("Weight")
            } footer: {
                Text("Only used to work out what maintenance looks like for you. There's no goal weight in this mode and nothing counts down.")
            }

            if let c = currentWeight, c > 50, c < 800 {
                let age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 30
                let tdee = CalorieEngine.tdee(sex: sex, weightLbs: c, heightInches: totalHeightInches,
                                              ageYears: age, activity: activity)
                Section("Daily Targets") {
                    row("Maintenance (TDEE)", "\(Int(tdee.rounded())) cal")
                    row("Calorie target", "\(Int(tdee.rounded())) cal")
                    row("Protein target", "\(CalorieEngine.proteinTargetGrams(goalWeightLbs: c)) g")
                }
            }

        }
    }

    // MARK: Training (athlete)

    private var trainingStep: some View {
        PanelForm {
            Section("Weight") {
                TextField("Current weight (\(Units.weightUnit))", text: $currentWeightText)
                    .keyboardType(.decimalPad)
                    .focused($weightFocused)
            }

            Section {
                Toggle("Eat at maintenance", isOn: $eatAtMaintenance.animation())
                if !eatAtMaintenance {
                    TextField("Goal weight (\(Units.weightUnit))", text: $goalWeightText)
                        .keyboardType(.decimalPad)
                        .focused($weightFocused)
                    Picker("Pace", selection: $pace) {
                        ForEach([0.5, 1.0], id: \.self) { p in
                            Text(Units.pace(p)).tag(p)
                        }
                    }
                }
            } header: {
                Text("Body composition")
            } footer: {
                Text(eatAtMaintenance
                     ? "Your budget will be maintenance plus whatever the day's training costs. Under-fuelling is the most common way athletes lose a season, so this is the default."
                     : "A body-composition block. Steady caps the deficit at \(Units.weight(1)) a week no matter what — beyond that, performance and lean mass go before fat does.")
            }

        }
    }

    private func createPlan() {
        Haptics.success()
        guard let c = currentWeight else { return }
        // An athlete at maintenance — or anyone in general-health mode — has
        // no goal weight; the plan still needs a number, and their current
        // weight is the honest one.
        let g = goalWeight ?? c

        let profile = UserProfile(birthDate: birthDate,
                                  heightInches: totalHeightInches,
                                  sex: sex,
                                  activityLevel: activity,
                                  mode: mode,
                                  generalHealth: generalHealth)

        let plan = Plan(startDate: Date(),
                        startingWeight: c,
                        goalWeight: g,
                        paceLbsPerWeek: plannedPace,
                        proteinTargetGrams: CalorieEngine.proteinTargetGrams(goalWeightLbs: g))
        plan.eatAtMaintenance = eatAtMaintenance
        if profile.showsGeneralHealth { UserDefaults.standard.set(true, forKey: "labs.enabled") }
        UserDefaults.standard.set((watch ?? .none).rawValue, forKey: Watch.key)
        // Water, blood work, PIN and the rest wait on the dashboard.
        FinishSetupCard.offer()

        context.insert(profile)
        context.insert(plan)
        try? context.save()
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).foregroundStyle(.secondary).bold() }
    }
}

// MARK: - TrainingPeaks guide

struct TrainingPeaksGuideView: View {
    var body: some View {
        PanelForm {
            Section {
                step(1, "Open TrainingPeaks on the web", "The calendar link lives in the web app, not the phone app. app.trainingpeaks.com.")
                step(2, "Go to Account Settings", "Click your name, top right, then Settings.")
                step(3, "Find Calendar Sync", "It may be called “Calendar Sync” or “iCal Sync” depending on your account type.")
                step(4, "Copy the whole URL", "It starts with webcal:// or https:// and ends in .ics. Paste it into Steady.")
            } header: {
                SectionHeader(icon: "list.number", title: "Finding your link", tint: Theme.accent)
            } footer: {
                Text("This is a private link tied to your account. Anyone with it can read your training calendar, so treat it like a password — and if you ever want to cut Steady off, regenerate it in TrainingPeaks and the old one stops working.")
            }

            Section {
                Text("Steady reads your planned sessions: the name, the day, the duration, and the TSS when your plan includes it. From those it works out the type and intensity, and builds the fueling around them.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Nothing goes the other way. Steady never writes to TrainingPeaks and never uploads anything you log.")
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                SectionHeader(icon: "arrow.down.circle", title: "What comes across", tint: Theme.accent)
            }
        }
        .themedForm()
        .navigationTitle("TrainingPeaks")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(Theme.onAccent)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.gradient))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}
