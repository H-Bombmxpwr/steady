import SwiftData
import SwiftUI

/// Intervals.icu, on its own page: its calendar link, which anyone can use,
/// or the full connection; then what goes back to it.
struct IntervalsView: View {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile

    @AppStorage(Intervals.connectedKey) private var stored = false
    @AppStorage(Intervals.sendPlanKey) private var sendPlan = false
    @AppStorage(Intervals.sendImportedKey) private var sendImported = false
    @AppStorage(Intervals.sendDayKey) private var sendDay = false
    @State private var busy = false
    @State private var message: String?
    @State private var link = ""
    @State private var signIn = IntervalsSignIn()

    private var intervals: Intervals { .shared }
    private var connected: Bool { stored || Intervals.isDemo }

    /// Its calendar, whatever it was named when it was added.
    private var feed: TrainingFeed? { plan.trainingFeeds.first(where: \.isIntervals) }

    var body: some View {
        PanelForm {
            if let note = message ?? (connected ? intervals.problem : nil) {
                Text(note).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("intervals.message")
            }
            if connected {
                Section { on } footer: {
                    Text("Its fitness and fatigue replace Steady's own estimate while it's connected. A workout that Apple Health has too is counted once, and sleep and recovery only fill days Health missed.")
                }
            } else {
                calendar
                if Intervals.canConnect {
                    Section { off } header: {
                        Text("Full connection")
                    } footer: {
                        Text("Adds finished workouts and their maps, fitness and fatigue, sleep and recovery, and lets you send workouts to a Garmin. It takes the place of the calendar link. Connecting only reads. You choose whether to send anything there.")
                    }
                }
            }
            Section {
                NavigationLink { ConnectionSteps.intervalsPlan } label: { Label("Get Your Training Plan In", systemImage: "calendar.badge.plus") }
                if connected {
                    NavigationLink { ConnectionSteps.intervalsGarmin } label: { Label("Put Workouts on a Garmin", icon: "applewatch.side.right") }
                }
            } footer: {
                Text("Intervals.icu is a free training site that connects to Garmin, Wahoo, Polar and more.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle(Intervals.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Calendar link

    @ViewBuilder private var calendar: some View {
        Section {
            if let feed {
                HStack {
                    Label("Calendar connected", icon: "checkmark.circle.fill")
                    Spacer()
                    if busy { ProgressView().controlSize(.small) } else {
                        Text(feed.lastSync.map { $0.formatted(.relative(presentation: .named)) } ?? "Not synced yet")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button("Disconnect and remove its upcoming sessions", role: .destructive) {
                            plan.disconnectCalendar(source: feed.source)
                            finish("Disconnected.")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Options for the Intervals.icu calendar")
                }
                Button { Task { await syncCalendar() } } label: { Label("Sync Now", systemImage: "arrow.clockwise") }
                    .disabled(busy)
            } else {
                TextField("https://intervals.icu/api/cal/….ics", text: $link)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .accessibilityIdentifier("intervals.link")
                Button { addCalendar() } label: { row("Connect Calendar", "calendar.badge.plus") }
                    .disabled(busy || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("intervals.connectCalendar")
            }
        } header: {
            Text("Calendar link")
        } footer: {
            Text("Brings in your planned workouts and keeps them up to date. Copy the calendar's iCal link on the intervals.icu website. Anyone with that link can see your calendar, so keep it to yourself. It only covers the calendar: it isn't an API key, and can't be used as one.")
        }
    }

    private func addCalendar() {
        guard let url = TrainingPeaksSync.normalize(link), TrainingFeed.isIntervals(url.absoluteString) else {
            message = "That isn't an Intervals.icu calendar link. It starts with https://intervals.icu/api/cal/ and ends in .ics."
            return
        }
        // Someone may have called another calendar Intervals.icu.
        var name = Intervals.name, n = 2
        while plan.trainingFeeds.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { name = "\(Intervals.name) \(n)"; n += 1 }
        let added = TrainingFeed(name: name, url: url.absoluteString)
        Task {
            busy = true
            defer { busy = false }
            do {
                // Read first, so a wrong link is never kept.
                let events = try await TrainingPeaksSync.events(from: added.url, name: Intervals.name)
                let result = TrainingPeaksSync.apply(events, to: plan, source: added.source)
                var kept = added
                kept.lastSync = Date()
                plan.trainingFeeds.append(kept)
                link = ""
                Haptics.success()
                finish(result.isEmpty ? "Connected. There's nothing planned on it yet." : "Connected. \(result.summary)")
            } catch { message = error.localizedDescription }
        }
    }

    private func syncCalendar() async {
        busy = true
        defer { busy = false }
        do { finish(try await TrainingPeaksSync.sync(plan: plan).summary) } catch { finish(error.localizedDescription) }
    }

    private func finish(_ text: String) {
        message = text
        plan.buildImportedWorkouts()
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
    }

    // MARK: Full connection

    @ViewBuilder private var off: some View {
        if IntervalsSignIn.isAvailable {
            Button {
                Task {
                    do { if let credential = try await signIn.signIn() { message = await connect(credential) } } catch { message = error.localizedDescription }
                }
            } label: { row("Sign in to Intervals.icu", "person.badge.key") }
                .disabled(busy)
                .accessibilityIdentifier("intervals.signIn")
        }
        #if DEBUG
        // Pushed, not a sheet: one attached to a row of a form closes as soon
        // as it opens.
        NavigationLink { IntervalsKeyView { await connect($0) } } label: { Label("Connect with Your Own Key", systemImage: "key") }
            .accessibilityIdentifier("intervals.key")
        #endif
    }

    @ViewBuilder private var on: some View {
        HStack {
            Label("Connected", icon: intervals.problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Spacer()
            if busy { ProgressView().controlSize(.small) } else {
                Text(intervals.lastSync.map { $0.formatted(.relative(presentation: .named)) } ?? "Not synced yet")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                Button("Disconnect and remove upcoming sessions", role: .destructive) { disconnect() }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Options for Intervals.icu")
        }
        Toggle("Send my workouts", isOn: $sendPlan)
            .onChange(of: sendPlan) { _, _ in PlanCopies.updateSoon(plan: plan, profile: profile) }
            .accessibilityIdentifier("intervals.sendPlan")
        if sendPlan, plan.trainingPeaksConnected || !plan.trainingFeeds.isEmpty {
            Toggle("Include my other training calendars", isOn: $sendImported)
                .onChange(of: sendImported) { _, _ in PlanCopies.updateSoon(plan: plan, profile: profile) }
        }
        Toggle("Send food, water and weight", isOn: $sendDay)
            .onChange(of: sendDay) { _, _ in PlanCopies.updateSoon(plan: plan, profile: profile) }
            .accessibilityIdentifier("intervals.sendDay")
    }

    private func row(_ title: String, _ icon: String) -> some View {
        HStack {
            Label(title, icon: icon)
            if busy { Spacer(); ProgressView().controlSize(.small) }
        }
    }

    /// Nil when it worked.
    private func connect(_ credential: IntervalsAPI.Credential) async -> String? {
        busy = true
        defer { busy = false }
        do {
            try await intervals.connect(credential)
            // Its calendar link would now repeat what the connection brings,
            // and hand back what Steady sends.
            for feed in plan.trainingFeeds where feed.isIntervals { plan.disconnectCalendar(source: feed.source) }
            let result = try await intervals.sync(plan: plan)
            message = result.summary
            Haptics.success()
        } catch {
            if !Intervals.isConnected { return error.localizedDescription }
            message = error.localizedDescription
        }
        plan.buildImportedWorkouts()
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
        return nil
    }

    private func disconnect() {
        busy = true
        Task {
            await intervals.disconnect(plan: plan)
            plan.buildImportedWorkouts()
            try? context.save()
            PlanCopies.updateSoon(plan: plan, profile: profile)
            message = "Disconnected."
            busy = false
        }
    }
}

#if DEBUG
/// Testing with your own account, before Steady's sign-in is approved.
private struct IntervalsKeyView: View {
    @Environment(\.dismiss) private var dismiss
    let onConnect: (IntervalsAPI.Credential) async -> String?
    @State private var key = ""
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        PanelForm {
            Section {
                SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("intervals.keyField")
                Button {
                    busy = true
                    problem = nil
                    Task {
                        problem = await onConnect(.key(key.trimmingCharacters(in: .whitespacesAndNewlines)))
                        busy = false
                        if problem == nil { dismiss() }
                    }
                } label: {
                    HStack {
                        Text("Connect")
                        if busy { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("intervals.connectKey")
                if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.warn) }
            } footer: {
                Text("On the intervals.icu website, open Settings and scroll to Developer Settings at the bottom. Under API Key, tap view, then Generate if there isn't one yet, and paste it here. This is a different code from the one in your calendar link. The key is kept in this phone's Keychain. This option isn't in the App Store version.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Your Own Key")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

extension ConnectionSteps {
    static let intervalsPlan = ConnectionSteps(
        title: "Your Training Plan",
        steps: ["Make a free account at intervals.icu and connect your watch's account in its settings, so past training counts toward your fitness.",
                "Open the calendar there. Add a plan from its library, build workouts of your own, or drop in workout files your coach sent.",
                "Give each workout a sport and a length. Its load is what makes the advice here useful.",
                "Come back to Steady and pull down to refresh. The next six weeks land on your Day Plan."],
        note: "Already have a plan in another app? Connect it here as a training calendar, then turn on Include my other training calendars to copy the week ahead to Intervals.icu.")
    static let intervalsGarmin = ConnectionSteps(
        title: "Workouts on a Garmin",
        steps: ["On intervals.icu, open Settings and connect Garmin.",
                "Turn on Upload planned workouts and let Garmin Connect accept them.",
                "In Steady, turn on Send my workouts. The next seven days go across and follow any change you make.",
                "Sync the watch with Garmin Connect. Workouts show up on its training calendar."],
        note: "Runs and rides arrive as steps with heart-rate zones. Strength workouts arrive as timed blocks; the exercises, sets and weights are in the notes. Sessions that came from Intervals.icu are never sent back.")
}
