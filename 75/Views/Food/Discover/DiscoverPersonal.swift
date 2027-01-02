import SwiftData
import SwiftUI

/// Everything Discover's screens ask about the person goes through here: blood
/// work's yes, no and off, and the context the ranker reads. Nothing in this
/// file leaves the phone.
@MainActor
struct DiscoverPersonal {
    let plan: Plan
    let profile: UserProfile

    /// The switch in Settings. Off there means not asked and not used here.
    private var labsAllowed: Bool {
        #if DEBUG
        if DiscoverSample.isOn { return true }
        #endif
        return LabCoaching.isOn
    }

    /// What the results would call for, whether or not it's allowed yet.
    private var possibleGoals: BloodWorkGoals? {
        guard labsAllowed else { return nil }
        #if DEBUG
        if DiscoverSample.isOn { return DiscoverSample.goals }
        #endif
        return BloodWorkGoals(plan: plan, sex: profile.sex)
    }

    /// Goals to ask about: there's something to use, and they haven't
    /// answered since those results came in.
    var goalsToAskAbout: BloodWorkGoals? {
        guard let goals = possibleGoals else { return nil }
        return plan.foodPlanning.discover.shouldAsk(panelDate: goals.panelDate, labsEnabled: labsAllowed) ? goals : nil
    }

    /// Goals in use. Nil the moment it's turned off.
    var goalsInUse: BloodWorkGoals? { plan.foodPlanning.discover.usesBloodWork(labsEnabled: labsAllowed) ? possibleGoals : nil }

    func useBloodWork() { answer { $0.accept($1) } }
    func declineBloodWork() { answer { $0.decline($1) } }
    func turnOffBloodWork() {
        plan.updateFoodPlanning { $0.discover.turnOff() }
        try? plan.modelContext?.save()
    }

    private func answer(_ change: (inout DiscoverPreferences, Date) -> Void) {
        guard let goals = possibleGoals else { return }
        plan.updateFoodPlanning { change(&$0.discover, goals.panelDate) }
        try? plan.modelContext?.save()
    }

    func context(target: MealPickTarget?, seen: [String: Date], now: Date = Date()) -> DiscoverContext {
        let chosen = plan.modelContext.map { FoodPlanningStore(context: $0, plan: plan).allAssignments() } ?? []
        var context = DiscoverContext.make(plan: plan, profile: profile, slot: target?.slot, assignments: chosen, seen: seen, labsEnabled: labsAllowed, now: now)
        #if DEBUG
        if DiscoverSample.isOn {
            context.bloodWork = goalsInUse
            context.restaurants.append(Restaurant(name: "Chipotle"))
        }
        #endif
        return context
    }
}
