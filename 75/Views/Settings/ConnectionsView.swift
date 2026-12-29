import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Everything that feeds the day plan, and everywhere the plan is copied to.
struct ConnectionsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Bindable var plan: Plan
    var profile: UserProfile

    @AppStorage(HealthKitService.enabledKey) private var healthEnabled = false
    @AppStorage(CalendarSync.enabledKey) private var calendarOn = false
    @AppStorage(CalendarSync.mealsKey) private var calendarMeals = false

    @State private var healthMessage: String?
    @State private var feedMessage: String?
    @State private var calendarMessage: String?
    @State private var syncing = false
    @AppStorage(TrainingPeaksSync.lockedKey) private var needsPremium = false
    @State private var adding = false
    @State private var replacing = false
    @State private var importing = false
    @State private var recent: [HealthKitService.Seen] = []

    var body: some View {
        PanelForm {
            health
            if healthEnabled { apps }
            if !recent.isEmpty { arrivals }
            intervals
            trainingCalendars
            phoneCalendar
        }
        .themedForm(horizon: 138)   // behind the first row, not through the words under it
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: healthEnabled) { recent = await HealthKitService.shared.recentWorkouts(days: 14, plan: plan) }
        .sheet(isPresented: $adding) { AddFeedView(plan: plan) { sync() }.themedRoot() }
        .sheet(isPresented: $replacing) { AddFeedView(plan: plan, replacing: true) { sync() }.themedRoot() }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "ics") ?? .data, .data]) { result in
            do {
                let outcome = try TrainingPeaksSync.importFile(at: result.get(), into: plan)
                plan.buildImportedWorkouts()
                try? context.save()
                PlanCopies.updateSoon(plan: plan, profile: profile)
                feedMessage = outcome.summary
            } catch { feedMessage = error.localizedDescription }
        }
    }

    // MARK: Health

    private var health: some View {
        Section {
            Toggle("Sync with Apple Health", isOn: $healthEnabled)
                .onChange(of: healthEnabled) { _, on in
                    guard on else { return }
                    Task {
                        let ok = await HealthKitService.shared.requestAuthorization()
                        if ok { await importHealth() } else {
                            healthEnabled = false
                            healthMessage = "Health isn't available. Check iOS Settings → Health → Data Access."
                        }
                    }
                }
            if healthEnabled {
                Button { Task { await importHealth() } } label: {
                    Label("Check for New Data", systemImage: "arrow.down.heart")
                }
                if let watch = Watch.toSync, let app = watch.app {
                    Button { watch.openApp(openURL) } label: {
                        Label("Open \(app.name) to Sync", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            if let healthMessage { Text(healthMessage).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Brings in workouts, sleep, weigh-ins, steps, resting heart rate and heart rate variability. What you log here goes back to Health. New workouts and weigh-ins come in as soon as Health has them.")
        }
    }

    private var apps: some View {
        Section {
            NavigationLink { ConnectionSteps.strava } label: { Label("Strava", icon: "figure.outdoor.cycle") }
            NavigationLink { DevicesView(plan: plan, profile: profile) } label: { Label("Your Watch", icon: "applewatch") }
        } header: {
            Text("Workout Apps and Devices")
        } footer: {
            Text("These reach Steady through Apple Health. If two of them record the same workout, it's counted once.")
        }
    }

    private var arrivals: some View {
        Section {
            ForEach(recent.prefix(12)) { w in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(w.name).lineLimit(1)
                        Spacer()
                        Text(w.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("\(w.minutes) min · \(w.source) · \(w.state.label)")
                        .font(.caption)
                        .foregroundStyle(w.state == .counted ? Color.secondary : Theme.warn)
                }
            }
        } header: {
            Text("Arrived in the Last Two Weeks")
        }
    }

    private func importHealth() async {
        let service = HealthKitService.shared
        let workouts = await service.importExternalWorkouts(into: plan)
        let weights = await service.importExternalWeights(into: plan)
        _ = await service.nightlySleepHours(days: 2)
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
        recent = await service.recentWorkouts(days: 14, plan: plan)
        healthMessage = workouts + weights == 0 ? "Up to date."
            : "Imported \(workouts) workout\(workouts == 1 ? "" : "s") and \(weights) weigh-in\(weights == 1 ? "" : "s")."
    }

    // MARK: Intervals.icu

    private var intervals: some View {
        let on = Intervals.isConnected ? "Connected" : plan.trainingFeeds.contains(where: \.isIntervals) ? "Calendar connected" : nil
        return Section {
            NavigationLink { IntervalsView(plan: plan, profile: profile) } label: {
                HStack {
                    Label(Intervals.name, icon: on == nil ? "calendar" : "checkmark.circle.fill")
                    Spacer()
                    if let on { Text(on).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .accessibilityIdentifier("connections.intervals")
        } header: {
            Text(Intervals.name)
        } footer: {
            Text("Bring in the workouts planned on your Intervals.icu calendar.")
        }
    }

    // MARK: Training calendars

    private var trainingCalendars: some View {
        Section {
            if plan.trainingPeaksConnected {
                feedRow("TrainingPeaks", plan.trainingPeaksLastSync, warn: needsPremium, onReplace: { replacing = true }) {
                    remove(source: "trainingpeaks")
                }
                if needsPremium, feedMessage != TrainingPeaksSync.premiumNote {
                    Text(TrainingPeaksSync.premiumNote).font(.footnote).foregroundStyle(Theme.warn)
                }
            }
            ForEach(plan.trainingFeeds.filter { !$0.isIntervals }) { feed in
                feedRow(feed.name, feed.lastSync) { remove(source: feed.source) }
            }
            if plan.trainingPeaksConnected || !plan.trainingFeeds.isEmpty || Intervals.isConnected {
                Button { sync() } label: {
                    HStack {
                        Label("Sync Now", systemImage: "arrow.clockwise")
                        if syncing { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(syncing)
            }
            Button { adding = true } label: { Label("Add a Training Calendar", systemImage: "plus") }
                .accessibilityIdentifier("connections.addCalendar")
            Button { importing = true } label: { Label("Import a .ics File", systemImage: "square.and.arrow.down") }
            if let feedMessage { Text(feedMessage).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Training Calendars")
        } footer: {
            Text("For a plan in another app that gives you a calendar link. TrainingPeaks works too, if you have Premium there. Planned sessions land on the day plan and replace your weekly schedule on the days they cover. Steady only reads these. If two calendars list the same session, it shows once.")
        }
    }

    private func feedRow(_ name: String, _ last: Date?, warn: Bool = false,
                         onReplace: (() -> Void)? = nil, onRemove: @escaping () -> Void) -> some View {
        HStack {
            Label(name, icon: warn ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            Spacer()
            Text(last.map { $0.formatted(.relative(presentation: .named)) } ?? "Not synced yet")
                .font(.caption).foregroundStyle(.secondary)
            Menu {
                if let onReplace { Button("Replace the link", action: onReplace) }
                Button("Disconnect and remove its upcoming sessions", role: .destructive, action: onRemove)
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Options for \(name)")
        }
    }

    private func sync() {
        guard !syncing else { return }
        syncing = true
        Task {
            defer { syncing = false }
            do {
                feedMessage = try await TrainingPeaksSync.sync(plan: plan).summary
                Haptics.success()
            } catch { feedMessage = error.localizedDescription }
            plan.buildImportedWorkouts()
            try? context.save()
            PlanCopies.updateSoon(plan: plan, profile: profile)
        }
    }

    private func remove(source: String) {
        if source == "trainingpeaks" { needsPremium = false }
        plan.disconnectCalendar(source: source)
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
        feedMessage = "Disconnected."
    }

    // MARK: iPhone calendar

    private var phoneCalendar: some View {
        Section {
            Toggle("Show my plan in Calendar", isOn: Binding(
                get: { calendarOn },
                set: { on in
                    if on {
                        Task {
                            do {
                                let n = try await CalendarSync.enable(plan: plan, profile: profile)
                                try? context.save()
                                calendarMessage = "\(n) event\(n == 1 ? "" : "s") in the Steady calendar."
                            } catch { calendarMessage = error.localizedDescription }
                        }
                    } else {
                        CalendarSync.disable()
                        calendarMessage = "The Steady calendar was removed."
                    }
                }))
                .accessibilityIdentifier("connections.calendar")
            if calendarOn {
                Toggle("Include meals", isOn: $calendarMeals)
                    .onChange(of: calendarMeals) { _, _ in CalendarSync.refresh(plan: plan, profile: profile) }
            }
            if let calendarMessage { Text(calendarMessage).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("iPhone Calendar")
        } footer: {
            Text("Keeps the next three weeks of workouts, and a week of meals if you like, in a calendar called Steady. It follows the day plan, so moved and skipped sessions move and disappear there too. Turning this off removes that calendar.")
        }
    }
}

/// Paste a calendar link and name it.
private struct AddFeedView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let replacing: Bool
    let onAdd: () -> Void

    @State private var isTrainingPeaks: Bool
    @State private var name = ""
    @State private var link = ""

    init(plan: Plan, replacing: Bool = false, onAdd: @escaping () -> Void) {
        self.plan = plan
        self.replacing = replacing
        self.onAdd = onAdd
        _isTrainingPeaks = State(initialValue: replacing)
    }

    private var cleanName: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !typed.isEmpty ? typed : TrainingFeed.isIntervals(link) ? Intervals.name : "Training Calendar"
    }

    private var problem: String? {
        guard !link.isEmpty else { return nil }
        if TrainingPeaksSync.normalize(link) == nil { return "That isn't a calendar link. It should start with https:// or webcal://." }
        if TrainingFeed.isIntervals(link) {
            if Intervals.isConnected { return "Intervals.icu is already connected, so its link isn't needed." }
            if plan.trainingFeeds.contains(where: \.isIntervals) { return "Your Intervals.icu calendar is already connected." }
        }
        if !isTrainingPeaks, plan.trainingFeeds.contains(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
            return "You already have a calendar called \(cleanName)."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                if !plan.trainingPeaksConnected, !replacing {
                    Section("From") {
                        ChoiceRows(selection: $isTrainingPeaks, options: [.init(value: false, label: "Any app"), .init(value: true, label: "TrainingPeaks")])
                    }
                }
                Section {
                    if !isTrainingPeaks { TextField("Name, like Runna or Coach", text: $name) }
                    TextField("Calendar link", text: $link)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.warn) }
                    if isTrainingPeaks {
                        NavigationLink("Where to find your link") { TrainingPeaksGuideView() }
                    }
                } footer: {
                    if isTrainingPeaks {
                        Text("Planned workouts only come through for TrainingPeaks Premium accounts, which cost money." + " Intervals.icu is free.")
                    } else {
                        Text("Look for “calendar sync”, “iCal”, “subscribe” or “export calendar” in the other app's settings, usually on its website.")
                    }
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(replacing ? "Replace the Link" : "Add a Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") { save() }.disabled(link.isEmpty || problem != nil)
                }
            }
        }
    }

    private func save() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if isTrainingPeaks {
            plan.trainingPeaksFeedURL = url
        } else {
            plan.trainingFeeds.append(TrainingFeed(name: cleanName, url: url))
        }
        try? context.save()
        dismiss()
        onAdd()
    }
}

/// How to get another app's workouts into Apple Health.
struct ConnectionSteps: View {
    let title: String
    let steps: [String]
    let note: String

    var body: some View {
        PanelForm {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(i + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Theme.gradient))
                        Text(step).font(.subheadline)
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text(note)
            }
        }
        .themedForm()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    static let strava = ConnectionSteps(
        title: "Strava",
        steps: ["Open the Strava app on this iPhone and go to Settings.",
                "Open the Apple Health settings and turn on sending activities to Health.",
                "Allow it to write workouts when iOS asks.",
                "Come back here and tap Check for New Data."],
        note: "Strava only sends activities recorded in Strava itself. A ride that reached Strava from a Garmin or Zwift has to come from that app instead, so connect it to Health directly.")
    static let garmin = ConnectionSteps(
        title: "Garmin",
        steps: ["Open Garmin Connect on this iPhone and go to its settings.",
                "Find Apple Health under connected apps.",
                "Allow workouts, sleep, heart rate and weight.",
                "Sync your watch, then come back here and tap Check for New Data."],
        note: "Garmin decides what it shares with Health and when. It may leave out the route map, and it sends new data when Garmin Connect runs, so open it if a workout is late.")
    static let samsung = ConnectionSteps(
        title: "Samsung Galaxy Watch",
        steps: ["Set the watch up on this iPhone with the Samsung Galaxy Watch app, and install Samsung Health.",
                "Open the Health app, tap your picture, then Apps, and choose Samsung Health.",
                "Turn on everything it offers to write.",
                "Open Samsung Health to sync, then come back here and refresh."],
        note: "Samsung supports the iPhone only for older watches, up to Galaxy Watch3 and Active2. Newer ones need an Android phone. Samsung Health may send little more than steps, so you may need to log workouts yourself.")
    static let otherWatch = ConnectionSteps(
        title: "Another Watch",
        steps: ["Open your watch's own app and look for Apple Health in its settings, often under connected apps.",
                "Allow workouts, sleep, heart rate and weight.",
                "Sync the watch, then come back here and refresh."],
        note: "If its app doesn't offer Apple Health, Steady can't read it. You can still log workouts yourself.")
    static let watch = ConnectionSteps(
        title: "Apple Watch",
        steps: ["Record workouts with the Workout app, or any watch app that saves to Health.",
                "Wear it to bed with Sleep turned on to get sleep, resting heart rate and heart rate variability.",
                "Open Steady. Anything new is brought in each time."],
        note: "There's nothing to set up beyond Apple Health.")
}
