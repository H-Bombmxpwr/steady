import SwiftUI
import SwiftData
import WidgetKit

/// Pull-to-refresh: everything the app can bring in, and everything built
/// from it.
@MainActor
enum DataRefresh {
    private static var running: Task<String, Never>?

    /// One line on how it went. A second pull while one is running joins it.
    ///
    /// The work runs in its own task because SwiftUI cancels a refresh action
    /// when the view it's on redraws, which importing a workout makes it do.
    static func run(plan: Plan, profile: UserProfile, context: ModelContext) async -> String {
        if let running { return await running.value }
        let task = Task { await refresh(plan: plan, profile: profile, context: context) }
        running = task
        defer { running = nil }
        return await task.value
    }

    /// Workouts and weigh-ins land as they arrive, not at the next refresh.
    /// Called at launch too: Health can start the app in the background, with
    /// no screen to do it from.
    static func watchHealth() {
        HealthKitService.shared.watchForArrivals {
            let context = PersistenceController.shared.container.mainContext
            guard let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first,
                  let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first
            else { return }
            let workouts = await HealthKitService.shared.importExternalWorkouts(into: plan)
            let weights = await HealthKitService.shared.importExternalWeights(into: plan)
            guard workouts + weights > 0 else { return }
            try? context.save()
            PlanCopies.update(plan: plan, profile: profile)
        }
    }

    /// Read the training calendars if it's been an hour. A coach editing the
    /// week isn't a per-second event, and it's somebody else's server.
    static func syncCalendarsIfStale(plan: Plan) async -> Bool {
        guard plan.hasTrainingFeed else { return false }
        if let last = plan.oldestFeedSync, Date().timeIntervalSince(last) < 3600 { return false }
        guard let result = try? await TrainingPeaksSync.sync(plan: plan) else { return false }
        plan.buildImportedWorkouts()
        // Intervals.icu brings finished workouts and weigh-ins as well.
        return !result.isEmpty || Intervals.isConnected
    }

    private static func refresh(plan: Plan, profile: UserProfile, context: ModelContext) async -> String {
        var notes: [String] = []
        var problem: String?

        // The plan first, so a workout arriving from the watch finds the
        // session it answers.
        if plan.hasTrainingFeed {
            do {
                let result = try await TrainingPeaksSync.sync(plan: plan)
                if !result.isEmpty { notes.append("Training plan: \(result.summary)") }
            } catch {
                problem = error.localizedDescription
            }
        }
        plan.buildImportedWorkouts()

        let health = HealthKitService.shared
        let workouts = await health.importExternalWorkouts(into: plan)
        if workouts > 0 { notes.append("\(workouts) workout\(workouts == 1 ? "" : "s") imported") }
        let weights = await health.importExternalWeights(into: plan)
        if weights > 0 { notes.append("\(weights) weigh-in\(weights == 1 ? "" : "s") imported") }
        try? context.save()

        let food = FoodPlanningStore(context: context, plan: plan)
        ShoppingPublisher.applyWidgetCommands(store: food)
        FoodSideEffects.publish(store: food)
        PlanCopies.update(plan: plan, profile: profile)
        NotificationCenter.default.post(name: .dataRefreshed, object: nil)

        // Neither is waited on: a location fix or iCloud can take a while, and
        // both update the screen themselves when they land.
        Task { await WeatherService.shared.refreshIfNeeded() }
        Task {
            await SocialService.shared.publish(plan: plan, profile: profile)
            await SocialService.shared.refresh()
        }

        if let problem { notes.append(problem) }
        if !health.isEnabled, plan.hasTrainingFeed, !Intervals.isConnected {
            notes.append("Turn on Apple Health in Settings to bring in recorded workouts")
        }
        return notes.isEmpty ? "Up to date" : notes.joined(separator: " · ")
    }
}

extension Notification.Name {
    /// A pull-to-refresh finished; anything read straight from Health is stale.
    static let dataRefreshed = Notification.Name("dataRefreshed")
}

enum GarminConnect {
    @MainActor
    static func open(_ openURL: OpenURLAction) {
        guard let app = URL(string: "gcm-ciq://"), let store = URL(string: "https://apps.apple.com/app/id583446403") else { return }
        openURL(app) { opened in if !opened { openURL(store) } }
    }
}

private struct PullToRefresh: ViewModifier {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile
    let onDone: () -> Void

    @State private var note: String?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .refreshable {
                let result = await DataRefresh.run(plan: plan, profile: profile, context: context)
                onDone()
                Haptics.success()
                note = result
            }
            .overlay(alignment: .top) {
                if let note {
                    VStack(spacing: 8) {
                        Text(note)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                        // Garmin only hands data to Health when its own app
                        // runs. Opening it is the one nudge there is; coming
                        // back here reads whatever it sent.
                        if HealthKitService.usesGarmin {
                            Button("Missing something? Sync Garmin") { GarminConnect.open(openURL) }
                                .font(.caption.weight(.semibold))
                                .accessibilityIdentifier("refresh.garmin")
                        }
                    }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(HealthKitService.usesGarmin)
                        .accessibilityIdentifier("refresh.note")
                }
            }
            .animation(.easeInOut(duration: 0.25), value: note)
            .task(id: note) {
                guard note != nil else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { note = nil }
            }
    }
}

extension View {
    /// Pull down to bring in everything: TrainingPeaks, Health, weather.
    func refreshesAllData(plan: Plan, profile: UserProfile, onDone: @escaping () -> Void = {}) -> some View {
        modifier(PullToRefresh(plan: plan, profile: profile, onDone: onDone))
    }
}
