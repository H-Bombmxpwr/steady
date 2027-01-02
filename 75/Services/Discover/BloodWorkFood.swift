import Foundation

/// What someone's blood results mean for choosing food, by fixed rules, on the
/// phone. No AI sees them.
struct BloodWorkGoals: Equatable {
    enum Goal: String, CaseIterable { case cholesterol, bloodSugar, iron }

    /// One result that set a goal: "LDL 142".
    struct Reading: Equatable {
        let goal: Goal
        let text: String
        let date: Date
    }

    let readings: [Reading]
    var goals: Set<Goal> { Set(readings.map(\.goal)) }

    /// Nil when no result calls for anything, so nothing is asked or changed.
    init?(lipids: LabResult?, iron: LabResult?, sex: BiologicalSex, now: Date = Date()) { return nil }

    /// Whether a dish suits these goals. Nil when it doesn't, and when the
    /// numbers needed to say so aren't given.
    func match(_ item: DiscoverItem) -> BloodWorkMatch? { nil }
}

/// Why a dish was moved up because of blood results.
struct BloodWorkMatch: Hashable {
    /// "2 g saturated fat, 9 g fiber". About the food, never the person.
    let label: String
    /// The whole reason: the result, its date and the rule.
    let detail: String
}
