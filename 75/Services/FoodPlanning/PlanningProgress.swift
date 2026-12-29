import Foundation

/// A planning run as the progress screen shows it: which step it's really on,
/// and how long it's been.
///
/// There used to be a percentage. Nearly all of the time goes to one request
/// that reports no progress, so the number was a guess that crept toward 66%
/// and sat there. A clock can't be wrong.
struct PlanningProgress: Equatable {
    enum State: Equatable { case waiting, active, done, skipped }

    struct Step: Identifiable, Equatable {
        let id: String
        let title: String
        var detail: String?
        var state: State = .waiting
        var startedAt: Date?
    }

    var steps: [Step]
    var isFinished = false
    var startedAt = Date()

    /// After this, the screen offers other ways on.
    static let slowAfter: TimeInterval = 30

    static func newRun(now: Date = Date()) -> PlanningProgress {
        PlanningProgress(steps: [
            Step(id: "targets", title: "Reading each meal's target"),
            Step(id: "taste", title: "Applying what you've liked"),
            Step(id: "plan", title: "Planning your meals"),
            Step(id: "repair", title: "Replacing dishes that don't fit"),
            Step(id: "check", title: "Checking portions, restrictions and storage")
        ], startedAt: now)
    }

    var activeTitle: String? { steps.first { $0.state == .active }?.title }

    /// Starts a step; anything still active is done, and anything skipped
    /// over (the repair pass, when nothing needed fixing) is marked skipped.
    mutating func start(_ id: String, now: Date = Date()) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        for i in steps.indices where i < index {
            if steps[i].state == .active { steps[i].state = .done }
            if steps[i].state == .waiting { steps[i].state = .skipped }
        }
        steps[index].state = .active
        steps[index].startedAt = now
    }

    mutating func note(_ detail: String, on id: String) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].detail = detail
    }

    mutating func finish() {
        for i in steps.indices {
            if steps[i].state == .active { steps[i].state = .done }
            if steps[i].state == .waiting { steps[i].state = .skipped }
        }
        isFinished = true
    }

    func elapsed(now: Date = Date()) -> TimeInterval { max(0, now.timeIntervalSince(startedAt)) }
    func isSlow(now: Date = Date()) -> Bool { !isFinished && elapsed(now: now) >= Self.slowAfter }
}
