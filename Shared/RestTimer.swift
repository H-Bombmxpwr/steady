import ActivityKit
import AppIntents
import Foundation
import Observation
import UserNotifications

/// The countdown between sets on the Lock Screen and in the Dynamic Island.
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        /// "Bench Press · set 3".
        var next: String
    }
}

/// Rest between sets. It's an end time rather than a count, so it's right
/// whether or not the app was running.
@MainActor @Observable
final class RestTimer {
    static let shared = RestTimer()

    nonisolated static let autoKey = "lift.rest.auto"
    nonisolated static let secondsKey = "lift.rest.seconds"
    nonisolated static let notificationID = "rest.over"
    nonisolated static let choices = [30, 45, 60, 90, 120, 150, 180, 240, 300]

    static var startsItself: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    static var usualSeconds: Int { (UserDefaults.standard.object(forKey: secondsKey) as? Int).map { max(5, $0) } ?? 90 }

    struct Rest: Codable, Equatable {
        var startedAt: Date
        var endsAt: Date
        var next: String
        var total: TimeInterval { max(1, endsAt.timeIntervalSince(startedAt)) }
        func left(at now: Date) -> TimeInterval { max(0, endsAt.timeIntervalSince(now)) }
    }

    private(set) var current: Rest?
    @ObservationIgnored private var ending: Task<Void, Never>?
    /// Lock Screen updates, one after another: a Skip right after a start
    /// mustn't be overtaken by it.
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let announces: Bool
    private static let key = "lift.rest.now"

    init(defaults: UserDefaults = .standard, announces: Bool = true) {
        self.defaults = defaults
        self.announces = announces
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode(Rest.self, from: data), saved.endsAt > Date() {
            current = saved
            waitForEnd()
        }
    }

    func start(seconds: Int, next: String, now: Date = Date()) {
        set(Rest(startedAt: now, endsAt: now.addingTimeInterval(TimeInterval(seconds)), next: next), now: now)
    }

    func add(_ seconds: Int, now: Date = Date()) {
        guard var rest = current else { return }
        rest.endsAt = max(rest.endsAt, now).addingTimeInterval(TimeInterval(seconds))
        if rest.endsAt <= now { return stop() }
        set(rest, now: now)
    }

    func stop() {
        ending?.cancel()
        current = nil
        defaults.removeObject(forKey: Self.key)
        guard announces else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        queue { await Self.endActivities() }
    }

    private func set(_ rest: Rest, now: Date) {
        current = rest
        defaults.set(try? JSONEncoder().encode(rest), forKey: Self.key)
        waitForEnd()
        guard announces else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = rest.next.isEmpty ? "Ready when you are." : "Next: \(rest.next)"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, rest.left(at: now)), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
        queue { await Self.show(rest) }
    }

    /// Clears itself a moment after it runs out, so the bar can say so first.
    private func waitForEnd() {
        ending?.cancel()
        guard let rest = current else { return }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(rest.left(at: Date()) + 4))
            guard !Task.isCancelled, self?.current == rest else { return }
            self?.stop()
        }
    }

    // MARK: Lock Screen

    private func queue(_ work: @escaping @MainActor () async -> Void) {
        let before = showing
        showing = Task { await before?.value; await work() }
    }

    /// For the Lock Screen's buttons: iOS may stop the app as soon as they
    /// return.
    func settled() async { await showing?.value }

    private static func show(_ rest: Rest) async {
        // Stale at the end, which is when the Lock Screen changes to "over".
        let content = ActivityContent(state: RestAttributes.ContentState(startedAt: rest.startedAt, endsAt: rest.endsAt, next: rest.next), staleDate: rest.endsAt)
        // One that's been ended or swiped away is still listed for a while.
        if let running = Activity<RestAttributes>.activities.first(where: { $0.activityState == .active || $0.activityState == .stale }) {
            await running.update(content)
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            _ = try? Activity.request(attributes: RestAttributes(), content: content)
        }
    }

    private static func endActivities() async {
        for activity in Activity<RestAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}

struct AddRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add 15 seconds of rest"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        RestTimer.shared.add(15)
        await RestTimer.shared.settled()
        return .result()
    }
}

struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        RestTimer.shared.stop()
        await RestTimer.shared.settled()
        return .result()
    }
}
