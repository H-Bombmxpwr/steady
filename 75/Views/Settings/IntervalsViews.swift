import SwiftData
import SwiftUI

/// Intervals.icu in Connections: what comes in, what goes out, and how to
/// get a training plan and a Garmin on either end of it.
struct IntervalsSection: View {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile
    /// Just connected: the calendars that would now repeat it can go.
    let onConnect: () -> Void

    @AppStorage(Intervals.connectedKey) private var stored = false
    @AppStorage(Intervals.sendPlanKey) private var sendPlan = false
    @AppStorage(Intervals.sendImportedKey) private var sendImported = false
    @AppStorage(Intervals.sendDayKey) private var sendDay = false
    @State private var busy = false
    @State private var message: String?
    @State private var enteringKey = false
    @State private var signIn = IntervalsSignIn()

    private var intervals: Intervals { .shared }
    private var connected: Bool { stored || Intervals.isDemo }

    var body: some View {
        Section {
            if connected { on } else { off }
            if let note = message ?? (connected ? intervals.problem : nil) {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(Intervals.name)
        } footer: {
            Text(connected
                 ? "Its fitness and fatigue replace Steady's own estimate while it's connected. A workout that Apple Health has too is counted once, and sleep and recovery only fill days Health missed."
                 : "Optional. A free training site that connects to Garmin, Wahoo, Polar and more. It can add planned workouts, workout maps, and more exact fitness numbers. Connecting only reads. You choose whether to send anything there.")
        }
        .sheet(isPresented: $enteringKey) {
            IntervalsKeyView { await connect($0) }.themedRoot()
        }
    }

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
        Button { enteringKey = true } label: { row("Connect with Your Own Key", "key") }
            .accessibilityIdentifier("intervals.key")
        #endif
        NavigationLink { ConnectionSteps.intervalsPlan } label: { Label("Get Your Training Plan In", systemImage: "calendar.badge.plus") }
    }

    @ViewBuilder private var on: some View {
        HStack {
            Label("Connected", systemImage: intervals.problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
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
        NavigationLink { ConnectionSteps.intervalsPlan } label: { Label("Get Your Training Plan In", systemImage: "calendar.badge.plus") }
        NavigationLink { ConnectionSteps.intervalsGarmin } label: { Label("Put Workouts on a Garmin", systemImage: "applewatch.side.right") }
    }

    private func row(_ title: String, _ icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            if busy { Spacer(); ProgressView().controlSize(.small) }
        }
    }

    /// Nil when it worked.
    private func connect(_ credential: IntervalsAPI.Credential) async -> String? {
        busy = true
        defer { busy = false }
        do {
            try await intervals.connect(credential)
            onConnect()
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
        NavigationStack {
            PanelForm {
                Section {
                    SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("intervals.keyField")
                    if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.warn) }
                } footer: {
                    Text("On intervals.icu, open Settings and find Developer Settings near the bottom. The key is kept in this phone's Keychain. This option isn't in the App Store version.")
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Your Own Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        busy = true
                        Task {
                            problem = await onConnect(.key(key.trimmingCharacters(in: .whitespacesAndNewlines)))
                            busy = false
                            if problem == nil { dismiss() }
                        }
                    }
                    .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
#else
private struct IntervalsKeyView: View {
    let onConnect: (IntervalsAPI.Credential) async -> String?
    var body: some View { EmptyView() }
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
