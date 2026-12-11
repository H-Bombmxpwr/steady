import SwiftUI
import SwiftData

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

    private static func refresh(plan: Plan, profile: UserProfile, context: ModelContext) async -> String {
        var notes: [String] = []
        var problem: String?

        // The plan first, so a workout arriving from the watch finds the
        // session it answers.
        if plan.trainingPeaksConnected {
            do {
                let result = try await TrainingPeaksSync.sync(plan: plan)
                if !result.isEmpty { notes.append("TrainingPeaks: \(result.summary)") }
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
        NotificationManager.rescheduleAll(plan: plan)
        let today = plan.dayLog(on: Date())
        WidgetSnapshot.build(plan: plan, profile: profile, today: today).save()
        NotificationCenter.default.post(name: .dataRefreshed, object: nil)

        // Neither is waited on: a location fix or iCloud can take a while, and
        // both update the screen themselves when they land.
        Task { await WeatherService.shared.refreshIfNeeded() }
        Task {
            await SocialService.shared.publish(plan: plan, profile: profile)
            await SocialService.shared.refresh()
        }

        if let problem { notes.append(problem) }
        if !health.isEnabled, plan.trainingPeaksConnected {
            notes.append("Turn on Apple Health in Settings to bring in recorded workouts")
        }
        return notes.isEmpty ? "Up to date" : notes.joined(separator: " · ")
    }
}

extension Notification.Name {
    /// A pull-to-refresh finished; anything read straight from Health is stale.
    static let dataRefreshed = Notification.Name("dataRefreshed")
}

private struct PullToRefresh: ViewModifier {
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile
    let onDone: () -> Void

    @State private var note: String?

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
                    Text(note)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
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
