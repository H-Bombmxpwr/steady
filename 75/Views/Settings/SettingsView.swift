import SwiftUI
import WidgetKit
import SwiftData
import UserNotifications

/// The rows of the Settings menu.
enum SettingsPage: String {
    case goals, food, devices, connections, training, appearance, notifications, data

    var title: String {
        switch self {
        case .goals: "Goals & Targets"
        case .food: "Food"
        case .devices: "Devices"
        case .connections: "Connections"
        case .training: "Training & Health"
        case .appearance: "Appearance"
        case .notifications: "Notifications"
        case .data: "Privacy & Data"
        }
    }

    var icon: String {
        switch self {
        case .goals: "target"
        case .food: "fork.knife"
        case .devices: "applewatch"
        case .connections: "link"
        case .training: "heart.fill"
        case .appearance: "paintpalette.fill"
        case .notifications: "bell.fill"
        case .data: "lock.fill"
        }
    }

    var tint: Color {
        switch self {
        case .goals: Theme.accent
        case .food: Theme.foodTint
        case .devices: Theme.sleepTint
        case .connections: Theme.supplementTint
        case .training: Theme.workoutTint
        case .appearance: Theme.weightTint
        case .notifications: Theme.warn
        case .data: Theme.waterTint
        }
    }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var plan: Plan
    @Bindable var profile: UserProfile

    // Share sheet for the JSON backup
    @State private var exportURL: URL?
    @State private var presentShare = false
    @State private var showEraseConfirm = false

    // Notification settings
    @AppStorage(NotificationManager.Keys.weighInEnabled) private var weighInEnabled = true
    @AppStorage(NotificationManager.Keys.weighInHour) private var weighInHour = 8
    @AppStorage(NotificationManager.Keys.hydrationEnabled) private var hydrationEnabled = true
    @AppStorage(NotificationManager.Keys.hydrationTimes) private var hydrationTimes = "11:00,15:00,19:00"
    @AppStorage(NotificationManager.Keys.workoutEnabled) private var workoutEnabled = true
    @AppStorage(NotificationManager.Keys.workoutLeadMinutes) private var workoutLead = 30
    @AppStorage(NotificationManager.Keys.bedtimeEnabled) private var bedtimeEnabled = true
    @AppStorage(NotificationManager.Keys.bedtimeLeadMinutes) private var bedtimeLead = 30
    @AppStorage(NotificationManager.Keys.streakEnabled) private var streakEnabled = true
    @AppStorage(NotificationManager.Keys.streakHour) private var streakHour = 20
    @AppStorage(NotificationManager.Keys.streakMinute) private var streakMinute = 30

    // Appearance — bound to the observable store so the change applies live
    @Bindable private var theme = ThemeStore.shared

    @AppStorage(StarMovement.key) private var starMovement = StarMovement.full

    // Apple Health
    @AppStorage(HealthKitService.enabledKey) private var healthEnabled = false

    // Live Activity (Lock Screen / Dynamic Island)
    @AppStorage(LiveActivityManager.enabledKey) private var liveActivity = false

    // Alternate app icon — stores the alternate icon's asset name, or "" for
    // the primary icon (which follows the system light/dark appearance).
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppIconOption.storageKey) private var appIconChoice = ""
    @State private var iconMessage: String?

    // Lab-aware coaching
    @AppStorage("labs.enabled") private var labsEnabled = false
    @State private var labEntry: LabEntry?

    // Fasting window
    @AppStorage(Fasting.enabledKey) private var fastingEnabled = false
    @AppStorage(Fasting.targetHoursKey) private var fastingTarget = 16

    // Weather (athlete mode)
    @AppStorage(WeatherService.useAutomaticKey) private var automaticWeather = true
    @State private var manualTemp = ""
    @State private var manualHumidity = ""

    // Cycle tracking
    @State private var showCycleEraseConfirm = false

    // Weight behind Face ID
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false

    // Backup PIN for the photo lock
    @State private var pinIsSet = PinStore.isSet
    @State private var pinCurrent = ""
    @State private var pinNew = ""
    @State private var pinNewConfirm = ""
    @State private var pinMessage: String?

    // New supplement
    @State private var supplementName = ""
    @State private var supplementTime = Calendar.current.date(from: DateComponents(hour: 8, minute: 0))!
    @State private var supplementFrequency: Supplement.Frequency = .daily
    @State private var supplementWeekday = 2

    @FocusState private var fieldFocused: Bool

    private let paces: [Double] = [0.5, 1.0, 1.5, 2.0]

    /// nil is the menu; a page is one row of it. Same view, same state, so a
    /// setting works the same wherever it's shown.
    var page: SettingsPage?

    var body: some View {
        if page == .connections {
            ConnectionsView(plan: plan, profile: profile)
        } else if page == .devices {
            DevicesView(plan: plan, profile: profile)
        } else if let page {
            form.navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
        } else {
            NavigationStack { form.navigationTitle("Settings") }
                .themedRoot()
        }
    }

    private var form: some View {
        PanelForm {
            switch page {
            case nil: menu
            case .goals: goalsPage
            case .food: foodPage
            case .devices, .connections: EmptyView()   // their own views, above
            case .training: trainingPage
            case .appearance: appearancePage
            case .notifications: notificationsPage
            case .data: dataPage
            }
        }
        .themedForm()
        // On the form, not in it (see `QuickLogSheet`).
        .sheet(item: $labEntry) { LabEntrySheet(plan: plan, editing: $0.panel).themedRoot() }
        .sheet(isPresented: $presentShare) {
            if let url = exportURL { ActivityView(activityItems: [url]) }
        }
        .toolbar {
            if page == nil {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .keyboardDoneButton()
        .onAppear(perform: loadAthleteFields)
        .onDisappear {
            try? context.save()
            // Targets, goals and the water step all show on widgets.
            guard page == .goals || page == .food else { return }
            let day = plan.dayLog(on: Date())
            WidgetSnapshot.build(plan: plan, profile: profile, today: day).save()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    @ViewBuilder
    private var menu: some View {
        // --- Mode
        Section {
            Picker("Mode", selection: Binding(get: { profile.mode },
                                              set: { setMode($0) })) {
                ForEach(AppMode.allCases) { m in
                    Label(m.label, icon: m.icon).tag(m)
                }
            }
            .id(theme.palette)
            .accessibilityIdentifier("mode.picker")
            Text(profile.mode.pitch)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let budget = plan.calorieBudgetOverride {
                Text("Using your own budget of \(budget) cal. Change it in Goals & Targets.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Nothing to toggle in general-health mode — the metrics
            // are the mode.
            if profile.mode.includesGeneralHealth {
                HStack {
                    Text("Track general health")
                    Spacer()
                    Text("Always on").foregroundStyle(.secondary)
                }
            } else {
                Toggle("Track general health", isOn: $profile.generalHealth)
            }
        } header: {
            Text("Mode")
        } footer: {
            Text("Switching modes changes your dashboard and how your targets are worked out from today. Finished days keep the targets they had, and each mode remembers its own pace and budget. General health adds fiber, sodium, and added sugar to your day, alongside blood work.")
        }

        Section {
            row(.goals)
            row(.food)
            row(.devices)
            row(.connections)
            row(.training)
            NavigationLink {
                if SocialService.shared.enabled {
                    SocialSettingsView(plan: plan, profile: profile, showsDone: false)
                } else {
                    FriendsSetupView(plan: plan, profile: profile)
                        .navigationTitle("Friends")
                        .navigationBarTitleDisplayMode(.inline)
                }
            } label: {
                menuLabel("Friends", SocialService.shared.enabled ? "Profile, sharing, and notifications" : "Off",
                          "person.2.fill", Theme.accent)
            }
        }
        Section {
            row(.appearance)
            row(.notifications)
            row(.data)
        }
    }

    private func row(_ page: SettingsPage) -> some View {
        NavigationLink {
            SettingsView(plan: plan, profile: profile, page: page)
        } label: {
            menuLabel(page.title, summary(page), page.icon, page.tint)
        }
        .accessibilityIdentifier("settings.\(page.rawValue)")
    }

    private func menuLabel(_ title: String, _ detail: String, _ icon: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            SectionIcon(systemImage: icon, size: 32, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    /// What's set now, so you can often check without opening the page.
    private func summary(_ page: SettingsPage) -> String {
        switch page {
        case .goals:
            let n = plan.enabledGoals.count
            return "\(CalorieEngine.targets(profile: profile, plan: plan, on: Date()).calories) cal · \(CalorieEngine.targets(profile: profile, plan: plan, on: Date()).proteinGrams) g protein · \(n) goal\(n == 1 ? "" : "s")"
        case .food: return "Meals, preferences, supplements, estimates"
        case .devices: return (Watch.chosen ?? .garmin).label
        case .connections:
            let on = [healthEnabled ? "Apple Health" : nil, Intervals.isConnected || plan.trainingFeeds.contains(where: \.isIntervals) ? Intervals.name : nil,
                      plan.trainingPeaksConnected || plan.trainingFeeds.contains { !$0.isIntervals } ? "training calendar" : nil,
                      CalendarSync.isEnabled ? "iPhone calendar" : nil].compactMap { $0 }
            return on.isEmpty ? "Health, Intervals.icu, Strava" : on.joined(separator: ", ")
        case .training: return profile.mode == .athlete ? "Sweat rate, weather, blood work" : "Blood work"
        case .appearance: return "\(theme.palette.label) · \(theme.mode.label)"
        case .notifications:
            let on = [weighInEnabled, hydrationEnabled, workoutEnabled, bedtimeEnabled, streakEnabled].filter { $0 }.count
            return on == 0 ? "All reminders off" : "\(on) of 5 reminders on"
        case .data: return "Face ID, import, backup, erase"
        }
    }

    @ViewBuilder
    private var goalsPage: some View {
        // --- Goal
        Section(profile.mode.includesGeneralHealth ? "Baseline" : "Goal") {
            NavigationLink { FreshStartView(plan: plan, profile: profile) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start date")
                        if let next = plan.startHistory.next {
                            Text("New start on \(next.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Theme.accent)
                        }
                    }
                    Spacer()
                    Text(plan.startDate, style: .date).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("settings.startDate")
            if !profile.mode.includesGeneralHealth {
                HStack {
                    Text("Goal weight")
                    Spacer()
                    TextField(Units.weightUnit, value: Binding(get: { (Units.shownWeight(plan.goalWeight) * 10).rounded() / 10 },
                                                               set: { plan.goalWeight = Units.storedWeight($0) }), format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .focused($fieldFocused)
                    Text(Units.weightUnit).foregroundStyle(.secondary)
                }
            }
            if profile.mode.includesGeneralHealth {
                Text("No deficit in this mode — your calorie target sits at maintenance, with training-day fuel added on top.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if profile.mode == .athlete {
                Toggle("Eat at maintenance", isOn: $plan.eatAtMaintenance)
                    .onChange(of: plan.eatAtMaintenance) { _, on in
                        if !on, ![0.5, 1.0].contains(plan.paceLbsPerWeek) { plan.paceLbsPerWeek = 0.5 }
                    }
                if !plan.eatAtMaintenance {
                    Picker("Pace", selection: $plan.paceLbsPerWeek) {
                        ForEach([0.5, 1.0], id: \.self) { p in
                            Text(Units.pace(p)).tag(p)
                        }
                    }
                    Text("Capped at \(Units.weight(1)) a week in athlete mode to protect performance and muscle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("Pace", selection: $plan.paceLbsPerWeek) {
                    ForEach(paces, id: \.self) { p in
                        Text(Units.pace(p)).tag(p)
                    }
                }
            }
            Picker("Streak counts when", selection: Binding(
                get: { plan.streakMode },
                set: { plan.streakMode = $0 }
            )) {
                ForEach(StreakMode.allCases) { Text($0.label).tag($0) }
            }
        }

        // --- Which goals a day is scored on
        Section {
            ForEach(DailyGoal.allCases) { goal in
                Toggle(isOn: Binding(
                    get: { plan.tracks(goal) },
                    set: {
                        plan.setTracking(goal, $0)
                        if goal == .sleep, $0 { Task { await HealthKitService.shared.bringInSleep(for: plan) } }
                        // Widgets that follow the goals follow this too.
                        let day = plan.days.first { Calendar.current.isDateInToday($0.date) }
                        WidgetSnapshot.build(plan: plan, profile: profile, today: day).save()
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                )) {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(goal.label)
                            Text(goal.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(icon: goal.icon)
                    }
                }
                // The last goal standing stays on.
                .disabled(plan.tracks(goal) && plan.enabledGoals.count == 1)
                .accessibilityIdentifier("goal.\(goal.rawValue)")
            }
        } header: {
            Text("Daily Goals")
        } footer: {
            Text("Your daily score, streak, and what friends see count only the goals that are on.")
        }

        // --- Daily targets
        Section {
            let targets = CalorieEngine.targets(profile: profile, plan: plan)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Calorie budget")
                    if profile.mode != .athlete, plan.fuelTrainingDays {
                        Text("On a rest day. Workouts add to it.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(targets.calories) cal").foregroundStyle(.secondary)
            }
            Toggle("Adaptive budget", isOn: $plan.adaptiveBudget)
            if plan.adaptiveBudget {
                if let adaptive = CalorieEngine.adaptiveTDEE(profile: profile, plan: plan) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Learned burn rate: \(Int(adaptive.blended.rounded())) cal/day")
                        Text("From \(adaptive.loggedDays) logged days and \(adaptive.spanDays) days of weigh-ins (formula says \(Int(adaptive.formula.rounded())))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                } else {
                    Text("Learning. Needs about two weeks of food logs and weigh-ins.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle("Override budget", isOn: Binding(
                get: { plan.calorieBudgetOverride != nil },
                set: { on in
                    // Athlete targets are today's, with today's own shift in
                    // them; that gets added again on top of an override.
                    let shift = profile.mode == .athlete
                        ? plan.macroGoals.day(Calendar.current.component(.weekday, from: Date())).calorieShift ?? 0 : 0
                    plan.calorieBudgetOverride = on ? targets.calories - shift : nil
                }
            ))
            if plan.calorieBudgetOverride != nil {
                HStack {
                    Text("Custom budget")
                    Spacer()
                    TextField("cal", value: Binding(
                        get: { plan.calorieBudgetOverride ?? 0 },
                        set: { plan.calorieBudgetOverride = max(800, $0) }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .focused($fieldFocused)
                }
            }
            Stepper("Protein target: \(plan.proteinTargetGrams) g",
                    value: $plan.proteinTargetGrams, in: 40...400, step: 5)
            NavigationLink { MacroGoalsView(plan: plan, profile: profile) } label: {
                Text("Carbs, fat & goals by day")
            }
            .accessibilityIdentifier("settings.macros")
            if Units.isMetricWater {
                Stepper("Water goal: \(Units.waterGoal(plan.waterGoalOunces))",
                        value: Binding(get: { Units.goalML(plan.waterGoalOunces) }, set: { plan.waterGoalOunces = Units.goalOunces(ml: $0) }),
                        in: 1000...7500, step: 250)
            } else {
                Stepper("Water goal: \(plan.waterGoalOunces) oz",
                        value: $plan.waterGoalOunces, in: 32...256, step: 8)
            }
            Stepper("Sleep goal: \(SleepCard.hoursText(plan.sleepGoalHours)) a night",
                    value: $plan.sleepGoalHours, in: 5...11, step: 0.5)
            Stepper(value: Binding(
                get: { Units.isMetricWater ? (Units.shownWater(plan.waterStep) * 1000).rounded() : plan.waterStep },
                set: { plan.waterStep = Units.isMetricWater ? Units.storedWater(ml: $0) : $0.rounded() }
            ), in: Units.isMetricWater ? 50...2000 : 1...256, step: Units.isMetricWater ? 10 : 1) {
                HStack {
                    Text("Water log step")
                    Spacer()
                    Text(Units.water(plan.waterStep)).foregroundStyle(.secondary)
                }
            }
            Toggle("Fuel training days", isOn: $plan.fuelTrainingDays)
        } header: {
            Text("Daily Targets")
        } footer: {
            Text("Adaptive budget compares what you logged with how your weight trend moved, and corrects the formula. Fuel training days adds what each workout burns to that day's budget. Off, your usual exercise is averaged into every day instead.")
        }

        // --- Profile
        Section("Profile") {
            DatePicker("Birth date", selection: $profile.birthDate, in: ...Date(), displayedComponents: .date)
            Picker("Sex", selection: Binding(get: { profile.sex }, set: { profile.sex = $0 })) {
                ForEach(BiologicalSex.allCases) { Text($0.label).tag($0) }
            }
            HeightPicker(inches: $profile.heightInches)
            Picker("Activity", selection: Binding(get: { profile.activityLevel }, set: { profile.activityLevel = $0 })) {
                ForEach(ActivityLevel.allCases) { Text($0.label).tag($0) }
            }
        }

        UnitsSection(plan: plan)
    }

    @ViewBuilder
    private var foodPage: some View {
        // --- Meals: the shape of the day, and what to suggest in it
        Section {
            NavigationLink {
                MealScheduleView(plan: plan)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Meal Schedule")
                        Text(mealScheduleSummary)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "clock")
                }
            }
            NavigationLink {
                FoodPreferencesView(plan: plan)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Food Preferences")
                        Text(FoodPreferences(plan: plan).summary)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(icon: "cart.fill")
                }
            }
            Picker("Finish eating before training", selection: Binding(
                get: { plan.preSessionLeadMinutes },
                set: { plan.preSessionLeadMinutes = $0; try? context.save() }
            )) {
                Text("45 min").tag(45)
                Text("1 hour").tag(60)
                Text("1½ hours").tag(90)
                Text("2 hours").tag(120)
                Text("3 hours").tag(180)
            }
            if profile.mode == .athlete {
                Toggle("Protein at 1 g per pound", isOn: Binding(
                    get: { plan.proteinPerPoundTarget },
                    set: { plan.proteinPerPoundTarget = $0; try? context.save() }
                ))
            }
        } header: {
            Text("Meals & Food")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("The meal schedule splits each day's targets across meals in the Day Plan. Food preferences limit what meal ideas suggest.")
                Text("How long before training you want to be done eating. Two hours is the usual advice. Meals inside that window get moved, and snacks need less time.")
                Text("The plan always puts food in the first 30–60 minutes after a session.")
                if profile.mode == .athlete {
                    Text("1 g of protein per pound is a common convention for athletes. Off uses 1.6–2.0 g/kg by training load, which leaves more room for carbs on big days.")
                }
            }
        }

        // --- Supplements
        Section {
            ForEach(plan.supplements) { s in
                HStack {
                    Text(s.name)
                    Spacer()
                    Text(s.timeString).foregroundStyle(.secondary)
                    Toggle("", isOn: Binding(get: { s.remind }, set: { s.remind = $0; reschedule() }))
                        .labelsHidden()
                }
            }
            .onDelete { idx in
                idx.map { plan.supplements[$0] }.forEach { context.delete($0) }
                try? context.save()
                reschedule()
            }
            TextField("Add (e.g., Creatine)", text: $supplementName)
            Picker("Frequency", selection: $supplementFrequency) {
                ForEach(Supplement.Frequency.allCases) { Text($0.label).tag($0) }
            }
            if supplementFrequency == .weekly {
                Picker("Day", selection: $supplementWeekday) {
                    ForEach(1...7, id: \.self) { d in
                        Text(Calendar.current.weekdaySymbols[d - 1]).tag(d)
                    }
                }
            }
            DatePicker("Reminder time", selection: $supplementTime, displayedComponents: .hourAndMinute)
            Button {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: supplementTime)
                plan.supplements.append(Supplement(
                    name: supplementName.trimmingCharacters(in: .whitespacesAndNewlines),
                    hour: comps.hour ?? 8,
                    minute: comps.minute ?? 0,
                    frequency: supplementFrequency,
                    weekday: supplementWeekday))
                try? context.save()
                supplementName = ""
                reschedule()
            } label: {
                Label("Add Supplement", systemImage: "plus.circle.fill")
            }
            .disabled(supplementName.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Supplements")
        } footer: {
            Text("Daily or weekly — each gets a reminder and a check-off in the day view on its due days.")
        }

        // --- Fasting (opt-in eating-window tracking)
        Section {
            Toggle("Fasting timer", isOn: $fastingEnabled)
            if fastingEnabled {
                Stepper("Target fast: \(fastingTarget) h",
                        value: $fastingTarget, in: 12...23)
            }
        } header: {
            Text("Fasting")
        } footer: {
            Text("No extra logging — your last logged food starts the clock, the first food of the day ends it. A fasting card appears on the dashboard and eating windows chart under Stats → Food. 16 h ≈ the classic 16:8.")
        }

        // --- AI & estimates (details live on their own screen)
        Section {
            NavigationLink {
                AISettingsView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI & Estimates")
                        Text("Your key, accuracy, and prompts")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "sparkles")
                }
            }
        } header: {
            Text("About Estimates")
        } footer: {
            Text("Optional.")
        }
    }

    @ViewBuilder
    private var trainingPage: some View {
        LiftingSection()

        // Wherever fluid numbers are shown, the test behind them can be taken.
        if plan.showsFueling(profile) {
            athleteSections
        }

        // --- Cycle tracking (opt-in, locked, device-only)
        if profile.cycleTrackingRelevant || profile.cycleTracking {
            cycleSection
        }

        // --- Blood work (opt-in lab-aware coaching)
        Section {
            Toggle("Lab-aware coaching", isOn: $labsEnabled)
                .onChange(of: labsEnabled) { _, isOn in
                    plan.updateFoodPlanning { $0.discover.labAwareChanged(to: isOn) }
                }
            // Listed with the switch off too, so results can always be removed.
            ForEach(plan.labs.sorted { $0.date > $1.date }) { labs in
                Button { labEntry = LabEntry(panel: labs) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(labs === plan.latestLabs ? "Latest panel — " : "")\(labs.date.formatted(.dateTime.month(.abbreviated).day().year()))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(labs.isEmpty ? "No results" : labSummaryText(labs))
                                .font(.subheadline)
                                .foregroundStyle(Color.primary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Theme.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .padding(.vertical, 2)
                .accessibilityHint("Edit or delete these results")
            }
            if labsEnabled {
                Button { labEntry = LabEntry() } label: {
                    Label(plan.latestLabs == nil ? "Log Lab Results" : "Log a New Panel",
                          icon: "testtube.2")
                }
            }
        } header: {
            Text("Blood Work")
        } footer: {
            Text("Not medical advice. Numbers from a recent panel adjust your nutrition targets and AI reviews. While this is on, the values, without your name or age, are sent with AI reviews and restaurant searches.")
        }
    }

    @ViewBuilder
    private var appearancePage: some View {
        // --- Appearance
        Section {
            Picker("Accent", selection: $theme.palette) {
                ForEach(ThemePalette.allCases) { p in
                    HStack {
                        Circle().fill(p.accents.0).frame(width: 14, height: 14)
                        Text(p.label)
                    }.tag(p)
                }
            }
            // A menu keeps the tint it was made with, so a new accent makes a
            // new one.
            .id(theme.palette)
            Picker("Mode", selection: $theme.mode) {
                ForEach(ThemeMode.allCases) { m in Text(m.label).tag(m) }
            }
            .id(theme.palette)
            Picker("Star movement", selection: $starMovement) {
                ForEach(StarMovement.allCases) { m in Text(m.label).tag(m) }
            }
            .accessibilityIdentifier("settings.stars")
            .id(theme.palette)
            .onChange(of: starMovement) { _ in NotificationCenter.default.post(name: StarMovement.changed, object: nil) }
            appIconPicker
            Text("If notifications still show the old icon, restart your iPhone. iOS keeps a copy of it.")
                .font(.footnote).foregroundStyle(.secondary)
            if let iconMessage {
                Text(iconMessage).font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("Live Activity", isOn: $liveActivity)
                .onChange(of: liveActivity) { on in
                    if on {
                        LiveActivityManager.sync(plan: plan, profile: profile)
                    } else {
                        LiveActivityManager.endAll()
                    }
                }
        } header: {
            Text("Appearance")
        } footer: {
            Text("Star movement is how far the stars shift when you tilt your phone. Live Activity keeps today's remaining calories, protein, and water on the Lock Screen and Dynamic Island. It refreshes when the app runs.")
        }

        // --- What the home-screen widgets show
        Section {
            NavigationLink {
                WidgetLayoutSettingsView(plan: plan, profile: profile)
            } label: {
                Label("Widgets", systemImage: "square.grid.2x2")
            }
        } footer: {
            Text("Choose what the small, medium, and large widgets show.")
        }
    }

    @ViewBuilder
    private var notificationsPage: some View {
        // --- Notifications
        Section {
            Toggle("Morning weigh-in", isOn: $weighInEnabled)
            if weighInEnabled {
                Picker("Weigh-in time", selection: $weighInHour) {
                    ForEach(5...12, id: \.self) { h in
                        Text("\(h):00").tag(h)
                    }
                }
            }
            Toggle("Hydration nudges", isOn: $hydrationEnabled)
            if hydrationEnabled {
                ForEach(0..<3, id: \.self) { i in
                    DatePicker("Nudge \(i + 1)",
                               selection: hydrationTimeBinding(i),
                               displayedComponents: .hourAndMinute)
                }
            }
            Toggle("Workout reminders", isOn: $workoutEnabled)
            if workoutEnabled {
                Picker("Remind me", selection: $workoutLead) {
                    Text("15 min before").tag(15)
                    Text("30 min before").tag(30)
                    Text("1 hour before").tag(60)
                }
            }
            Toggle("Bedtime", isOn: $bedtimeEnabled)
                .accessibilityIdentifier("settings.bedtime")
            if bedtimeEnabled {
                Picker("Remind me", selection: $bedtimeLead) {
                    Text("At bedtime").tag(0)
                    Text("15 min before").tag(15)
                    Text("30 min before").tag(30)
                    Text("1 hour before").tag(60)
                }
            }
            Toggle("Streak guard", isOn: $streakEnabled)
            if streakEnabled {
                DatePicker("Check-in time",
                           selection: streakTimeBinding,
                           displayedComponents: .hourAndMinute)
            }
        } footer: {
            Text("Bedtime counts back your sleep goal, \(SleepNote.text(plan.sleepGoalHours)), from the first thing on tomorrow's plan, or from when Apple Health says you usually get up. After a short week it's up to \(Bedtime.mostEarlier) minutes earlier.")
        }
        .onChange(of: bedtimeEnabled) { _ in reschedule() }
        .onChange(of: bedtimeLead) { _ in reschedule() }
        .onChange(of: weighInEnabled) { _ in reschedule() }
        .onChange(of: weighInHour) { _ in reschedule() }
        .onChange(of: hydrationEnabled) { _ in reschedule() }
        .onChange(of: hydrationTimes) { _ in reschedule() }
        .onChange(of: workoutEnabled) { _ in reschedule() }
        .onChange(of: workoutLead) { _ in reschedule() }
        .onChange(of: streakEnabled) { _ in reschedule() }
    }

    @ViewBuilder
    private var dataPage: some View {
        Section {
            NavigationLink { OtherAppImportView(plan: plan) } label: {
                Label("Import from Another App", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("settings.import")
        } footer: {
            Text("Export files from Strong, Hevy and MyFitnessPal.")
        }

        // --- Security
        Section {
            Label(profile.cycleTracking
                  ? "Face ID protects your progress photos and cycle log"
                  : "Face ID protects your progress photos",
                  systemImage: "faceid")
                .foregroundStyle(.secondary)
            Toggle(isOn: $hideWeight) {
                Label("Hide weight behind Face ID", icon: "scalemass")
            }
            if pinIsSet {
                SecureField("Current PIN", text: $pinCurrent)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                SecureField("New PIN — leave blank to remove", text: $pinNew)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                if !pinNew.isEmpty {
                    SecureField("Confirm new PIN", text: $pinNewConfirm)
                        .keyboardType(.numberPad)
                        .focused($fieldFocused)
                }
                Button(pinNew.isEmpty ? "Remove Backup PIN" : "Change Backup PIN") {
                    updatePin()
                }
                .disabled(pinCurrent.count < 4)
            } else {
                SecureField("New PIN (4+ digits)", text: $pinNew)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                SecureField("Confirm PIN", text: $pinNewConfirm)
                    .keyboardType(.numberPad)
                    .focused($fieldFocused)
                Button("Set Backup PIN") { setPin() }
                    .disabled(pinNew.count < 4 || pinNew != pinNewConfirm)
            }
            if let msg = pinMessage {
                Text(msg).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Security")
        } footer: {
            Text("Hiding your weight takes it off the dashboard in every mode — tap “Show weight” at the bottom of the dashboard and unlock with Face ID to see it. The backup PIN unlocks photos and weight when Face ID fails, or if you'd rather not use Face ID.")
        }

        // --- What AI is asked, in full
        Section {
            NavigationLink { AISettingsView() } label: { Label("AI settings and prompts", systemImage: "text.quote") }
                .accessibilityIdentifier("settings.prompts")
            Link(destination: AIDocs.prompts) { Label("AI prompts, on the web", systemImage: "arrow.up.right.square") }
            Link(destination: AIDocs.features) { Label("How AI is used", systemImage: "arrow.up.right.square") }
            Link(destination: AIDocs.privacy) { Label("Your data and privacy", systemImage: "arrow.up.right.square") }
        } header: {
            Text("AI and your data")
        } footer: {
            Text("Every request Steady can send, word for word, and when it's sent. The first page is also where you turn AI off.")
        }

        // --- Backup
        Section("Backup") {
            NavigationLink { BackupView() } label: { Label("Backup and Restore", systemImage: "externaldrive") }
                .accessibilityIdentifier("settings.backup")
            Button("Export as JSON…") {
                do {
                    exportURL = try BackupService.exportJSON(profile: profile, plan: plan)
                    presentShare = (exportURL != nil)
                } catch {
                    exportURL = nil
                }
            }
        }

        // --- Reset
        Section("Reset") {
            Button(role: .destructive) { showEraseConfirm = true } label: {
                Text("Erase All Data")
            }
            .confirmationDialog("Erase all local data? This cannot be undone.",
                                isPresented: $showEraseConfirm,
                                titleVisibility: .visible) {
                Button("Erase All", role: .destructive) { eraseAll() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    /// Seed the editable athlete fields from what's stored, so the form opens
    /// showing the current state rather than empty boxes.
    private func loadAthleteFields() {
        if let manual = WeatherService.manual {
            if manualTemp.isEmpty { manualTemp = String(Int(Units.shownTemperature(manual.tempF).rounded())) }
            if manualHumidity.isEmpty {
                manualHumidity = String(Int(manual.humidityPercent.rounded()))
            }
        }
    }

    /// "Breakfast, lunch, dinner · dinner is biggest"
    private var mealScheduleSummary: String {
        let slots = plan.orderedMealSlots.filter(\.enabled)
        guard !slots.isEmpty else { return "Not set up yet" }
        let names = slots.map { $0.label }.joined(separator: ", ")
        guard let biggest = slots.max(by: { $0.share < $1.share }),
              slots.count > 1, biggest.share > slots.map(\.share).reduce(0, +) / Double(slots.count) else {
            return names
        }
        return "\(names) · \(biggest.label.lowercased()) is biggest"
    }

    // MARK: Athlete sections

    /// Sweat rate and weather — only meaningful in athlete
    /// mode, so they don't clutter the weight-loss settings at all.
    @ViewBuilder
    private var athleteSections: some View {
        Section {
            NavigationLink {
                SweatTestView(plan: plan)
            } label: {
                HStack {
                    Label("Sweat Rate", icon: "drop.fill")
                    Spacer()
                    if let sweat = plan.sweatProfile() {
                        Text(Units.perHour(sweat.ouncesPerHour))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not measured").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Toggle("Weather-aware fueling", isOn: $plan.weatherAwareFueling)
            if plan.weatherAwareFueling {
                Toggle("Use my location", isOn: $automaticWeather)
                    .onChange(of: automaticWeather) { on in
                        if on { Task { await WeatherService.shared.refresh() } }
                    }
                if !automaticWeather {
                    manualWeatherFields
                } else if let error = WeatherService.shared.lastError {
                    Text(error).font(.caption).foregroundStyle(Theme.warn)
                } else if let current = WeatherService.shared.effective {
                    HStack {
                        Text("Right now")
                        Spacer()
                        Text("\(Units.temperature(current.tempF)) · \(Int(current.humidityPercent.rounded()))% RH")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Sweat & Weather")
        } footer: {
            Text("Scales your fluid and sodium targets with heat and humidity. Your location is used for Apple's WeatherKit lookup and isn't stored.")
        }
    }

    private var manualWeatherFields: some View {
        Group {
            HStack {
                Text("Temperature")
                Spacer()
                TextField(Units.temperatureUnit, text: $manualTemp)
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .focused($fieldFocused)
                Text(Units.temperatureUnit).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Humidity")
                Spacer()
                TextField("%", text: $manualHumidity)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .focused($fieldFocused)
                Text("%").font(.caption).foregroundStyle(.secondary)
            }
            Button("Save Conditions") {
                if let t = Double(manualTemp) {
                    WeatherService.setManual(tempF: Units.storedTemperature(t),
                                             humidityPercent: Double(manualHumidity) ?? 50)
                    Haptics.success()
                }
            }
            .disabled(Double(manualTemp) == nil)
        }
    }

    // MARK: Cycle tracking

    @ViewBuilder
    private var cycleSection: some View {
        Section {
            Toggle("Cycle tracking", isOn: Binding(
                get: { profile.cycleTracking },
                set: { on in
                    profile.cycleTracking = on
                    profile.cycleTrackingOffered = true
                    try? context.save()
                }
            ))
            if profile.cycleTracking {
                NavigationLink {
                    CycleLogView(plan: plan)
                } label: {
                    Label("Open Cycle Log", icon: "drop.fill")
                }
                if !plan.cycles.isEmpty {
                    Button(role: .destructive) { showCycleEraseConfirm = true } label: {
                        Label("Erase Cycle Data", systemImage: "trash")
                    }
                    .confirmationDialog(
                        "Erase all \(plan.cycles.count) logged cycle\(plan.cycles.count == 1 ? "" : "s")? This can't be undone.",
                        isPresented: $showCycleEraseConfirm,
                        titleVisibility: .visible) {
                        Button("Erase Cycle Data", role: .destructive) { eraseCycleData() }
                        Button("Cancel", role: .cancel) {}
                    }
                }
            }
        } header: {
            Text("Cycle Tracking")
        } footer: {
            Text("Logs your period and shows which phase you're in. It's locked behind Face ID, and isn't sent to Apple Health, AI, or friends. A backup you make includes it. Switching it off hides it; erasing deletes it.")
        }
    }

    // MARK: Athlete actions

    private func setMode(_ new: AppMode) {
        guard new != profile.mode else { return }
        plan.switchMode(of: profile, to: new)
        try? context.save()
        // Widgets, reminders and the Lock Screen show targets too.
        PlanCopies.update(plan: plan, profile: profile)
        LiveActivityManager.sync(plan: plan, profile: profile)
        Haptics.success()
    }

    private func eraseCycleData() {
        plan.cycles.forEach { context.delete($0) }
        plan.cycles.removeAll()
        try? context.save()
        Haptics.success()
    }

    // MARK: App icon picker

    /// Every palette in both light and dark styles — all selectable at any time.
    private var appIconPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Color.clear.frame(width: 84, height: 1)
                Text("Light").frame(width: 44)
                Text("Dark").frame(width: 44)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            ForEach(ThemePalette.allCases) { p in
                HStack(spacing: 12) {
                    Text(p.label)
                        .font(.subheadline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 84, alignment: .leading)
                    ForEach([false, true], id: \.self) { dark in
                        let option = AppIconOption(palette: p, dark: dark)
                        Button { selectIcon(option) } label: {
                            IconSwatch(palette: p, dark: dark,
                                       selected: AppIconOption.named(appIconChoice) == option)
                        }
                        .accessibilityLabel("\(p.label), \(dark ? "dark" : "light")")
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func selectIcon(_ option: AppIconOption) {
        UIApplication.shared.setAlternateIconName(option.alternateName) { error in
            iconMessage = error == nil
                ? nil : "Couldn't switch the icon — \(error!.localizedDescription)"
        }
        appIconChoice = option.alternateName ?? ""
    }

    private func reschedule() {
        NotificationManager.rescheduleAll(plan: plan)
    }

    private func setPin() {
        guard pinNew.count >= 4, pinNew == pinNewConfirm, pinNew.allSatisfy(\.isNumber) else {
            pinMessage = "PIN needs 4+ digits and both fields must match."
            return
        }
        PinStore.set(pinNew)
        pinIsSet = true
        pinNew = ""; pinNewConfirm = ""
        pinMessage = "Backup PIN set."
    }

    private func updatePin() {
        guard PinStore.verify(pinCurrent) else {
            pinMessage = "Current PIN is incorrect."
            pinCurrent = ""
            return
        }
        if pinNew.isEmpty {
            PinStore.clear()
            pinIsSet = false
            pinMessage = "Backup PIN removed."
        } else if pinNew.count >= 4, pinNew == pinNewConfirm, pinNew.allSatisfy(\.isNumber) {
            PinStore.set(pinNew)
            pinMessage = "Backup PIN updated."
        } else {
            pinMessage = "New PIN needs 4+ digits and both fields must match."
            return
        }
        pinCurrent = ""; pinNew = ""; pinNewConfirm = ""
    }

    /// Binding for one of the three comma-separated hydration times.
    private func hydrationTimeBinding(_ index: Int) -> Binding<Date> {
        Binding(
            get: {
                let times = NotificationManager.hydrationTimes()
                let t = index < times.count ? times[index] : (11 + index * 4, 0)
                return Calendar.current.date(from: DateComponents(hour: t.0, minute: t.1)) ?? Date()
            },
            set: { date in
                var times = NotificationManager.hydrationTimes()
                while times.count < 3 { times.append((11 + times.count * 4, 0)) }
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                times[index] = (comps.hour ?? 11, comps.minute ?? 0)
                hydrationTimes = times.map { String(format: "%d:%02d", $0.hour, $0.minute) }
                    .joined(separator: ",")
            }
        )
    }

    private var streakTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(hour: streakHour, minute: streakMinute)) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                streakHour = comps.hour ?? 20
                streakMinute = comps.minute ?? 30
            }
        )
    }

    private func eraseAll() {
        if Intervals.isConnected { Task { await Intervals.shared.leave() } }
        PersistenceController.eraseEverything(context)
        RecipeInbox.shared.items().forEach { RecipeInbox.shared.remove($0.id) }
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        // Backups you've made stay where you put them. Making more, of nothing,
        // would in time push those out.
        Backups.shared.stopAutomatic()
        Backups.eraseOldCopies()
        WorkoutDraft.clear()
        RestTimer.shared.stop()
        DiscoverStore.shared.clear()

        // Delete photos directory
        try? FileManager.default.removeItem(at: photosDir())
    }
}

/// A rounded-square preview of an app-icon option — a diagonal descending
/// "line" over the background, matching the two real styles: light is a
/// color gradient background with a white line, dark is a near-black
/// background with the color-gradient line. Approximate, but enough to tell
/// the ten options apart at a glance.
private struct IconSwatch: View {
    let palette: ThemePalette
    let dark: Bool
    let selected: Bool

    var body: some View {
        Image(AppIconOption(palette: palette, dark: dark).preview)
            .resizable()
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.primary : Theme.hairline,
                              lineWidth: selected ? 2.5 : 1))
        .overlay(alignment: .bottomTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.white, Theme.accent)
                    .padding(2)
            }
        }
    }
}

// Simple share wrapper (unchanged)
struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Blood work entry

/// One-line recap of the latest panel for the settings row.
private func labSummaryText(_ labs: LabResult) -> String {
    var parts: [String] = []
    if let v = labs.ldl { parts.append("LDL \(Int(v))") }
    if let v = labs.hdl { parts.append("HDL \(Int(v))") }
    if let v = labs.triglycerides { parts.append("Trig \(Int(v))") }
    if let v = labs.fastingGlucose { parts.append("Glucose \(Int(v))") }
    if let v = labs.a1c { parts.append("A1C \(v.formatted(.number.precision(.fractionLength(1))))%") }
    if let v = labs.ferritin { parts.append("Ferritin \(Int(v))") }
    if let v = labs.hemoglobin { parts.append("Hgb \(v.formatted(.number.precision(.fractionLength(1))))") }
    return parts.joined(separator: " · ")
}

/// The panel being edited, or a new one.
private struct LabEntry: Identifiable {
    let id = UUID()
    var panel: LabResult?
}

/// Log a lab panel, or fix one — a few numbers off the report, all optional.
struct LabEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var plan: Plan
    var editing: LabResult?
    @State private var confirmDelete = false

    @State private var date = Date()
    @State private var ldl = ""
    @State private var hdl = ""
    @State private var triglycerides = ""
    @State private var glucose = ""
    @State private var a1c = ""
    @State private var ferritin = ""
    @State private var hemoglobin = ""
    @State private var transferrin = ""

    var body: some View {
        NavigationStack {
            PanelForm {
                DatePicker("Test date", selection: $date, in: ...Date(), displayedComponents: .date)
                Section {
                    field("LDL cholesterol", $ldl, unit: "mg/dL")
                    field("HDL cholesterol", $hdl, unit: "mg/dL")
                    field("Triglycerides", $triglycerides, unit: "mg/dL")
                    field("Fasting glucose", $glucose, unit: "mg/dL")
                    field("A1C", $a1c, unit: "%")
                } header: {
                    Text("From your lab report (leave blank to skip)")
                } footer: {
                    Text("Copy the numbers from the report.")
                }

                Section {
                    field("Ferritin", $ferritin, unit: "ng/mL")
                    field("Hemoglobin", $hemoglobin, unit: "g/dL")
                    field("Transferrin saturation", $transferrin, unit: "%")
                } header: {
                    Text("Iron")
                } footer: {
                    Text("Ferritin measures iron stores, which fall before a blood count does. If you enter it, the app steers meals toward iron. Talk to a doctor before taking a supplement.")
                }
                Button("Save") {
                    let labs = editing ?? LabResult(date: date)
                    labs.date = Calendar.current.startOfDay(for: date)
                    labs.ldl = number(ldl)
                    labs.hdl = number(hdl)
                    labs.triglycerides = number(triglycerides)
                    labs.fastingGlucose = number(glucose)
                    labs.a1c = number(a1c)
                    labs.ferritin = number(ferritin)
                    labs.hemoglobin = number(hemoglobin)
                    labs.transferrinSaturation = number(transferrin)
                    if editing == nil { plan.labs.append(labs) }
                    try? context.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled([ldl, hdl, triglycerides, glucose, a1c, ferritin, hemoglobin, transferrin].allSatisfy { number($0) == nil })

                if editing != nil {
                    Section {
                        Button("Delete these results", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("labs.delete")
                    }
                }
            }
            .onAppear(perform: fill)
            .confirmationDialog("Delete these results?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the whole panel from \(date.formatted(date: .abbreviated, time: .omitted)). It can't be undone.")
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(editing == nil ? "Lab Results" : "Edit Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Some keyboards type a comma for the decimal point.
    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private func fill() {
        guard let labs = editing else { return }
        func text(_ value: Double?) -> String { value.map { $0.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) } ?? "" }
        date = labs.date
        ldl = text(labs.ldl)
        hdl = text(labs.hdl)
        triglycerides = text(labs.triglycerides)
        glucose = text(labs.fastingGlucose)
        a1c = text(labs.a1c)
        ferritin = text(labs.ferritin)
        hemoglobin = text(labs.hemoglobin)
        transferrin = text(labs.transferrinSaturation)
    }

    private func delete() {
        guard let editing else { return }
        plan.labs.removeAll { $0 === editing }
        context.delete(editing)
        try? context.save()
        dismiss()
    }

    private func field(_ label: String, _ text: Binding<String>, unit: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("–", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 70)
            Text(unit).foregroundStyle(.secondary).font(.caption)
        }
    }
}

/// The published pages about AI and what leaves the phone.
enum AIDocs {
    private static let site = URL(string: "https://h-bombmxpwr.github.io/steady/")!
    static let prompts = site.appendingPathComponent("ai-prompts.html")
    static let features = site.appendingPathComponent("ai-features.html")
    static let privacy = site.appendingPathComponent("your-data.html")
}
