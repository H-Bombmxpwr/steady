import Foundation

/// A planning run as the progress screen shows it.
///
/// Most of the time goes to waiting on the AI, which reports no progress of
/// its own. So, as in EatRight, a step's share of the bar eases toward its end
/// based on how long that step usually takes, and only completes when the step
/// really does — the bar is an honest estimate, never past 99% until it's done.
struct PlanningProgress: Equatable {
    enum State: Equatable { case waiting, active, done, skipped }

    struct Step: Identifiable, Equatable {
        let id: String
        let title: String
        /// Rough share of the whole run.
        let weight: Double
        /// How long this step usually takes.
        let usualSeconds: Double
        var detail: String?
        var state: State = .waiting
        var startedAt: Date?
    }

    var steps: [Step]
    var isFinished = false

    static func newRun() -> PlanningProgress {
        PlanningProgress(steps: [
            Step(id: "targets", title: "Reading each meal's target", weight: 0.04, usualSeconds: 1),
            Step(id: "taste", title: "Applying what you've liked", weight: 0.03, usualSeconds: 1),
            Step(id: "plan", title: "Planning your meals", weight: 0.63, usualSeconds: 18),
            Step(id: "repair", title: "Fixing what it got wrong", weight: 0.22, usualSeconds: 14),
            Step(id: "check", title: "Checking portions, restrictions and storage", weight: 0.08, usualSeconds: 1)
        ])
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

    func fraction(now: Date = Date()) -> Double {
        if isFinished { return 1 }
        let total = steps.map(\.weight).reduce(0, +)
        var progress = 0.0
        for step in steps {
            switch step.state {
            case .done, .skipped: progress += step.weight
            case .active:
                let elapsed = now.timeIntervalSince(step.startedAt ?? now)
                // Never quite reaches the end of the step until it's truly done.
                progress += step.weight * 0.95 * (1 - exp(-elapsed / max(step.usualSeconds, 0.1)))
            case .waiting: break
            }
        }
        return min(progress / max(total, 0.0001), 0.99)
    }
}
