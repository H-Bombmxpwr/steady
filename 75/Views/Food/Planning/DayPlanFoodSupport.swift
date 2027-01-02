import SwiftUI
import SwiftData

/// The chosen dish under a meal on Day Plan: what it is, the portion, and
/// what it needs next — then Log meal / Change.
///
///   Chicken rice bowl          PLANNED
///   1 portion · 610 cal · 40 g protein
///   Ready in the fridge
///   [Log meal]  [Change]  ⋯
struct PlannedMealLine: View {
    let assignment: MealAssignment
    let readiness: Readiness
    var driftNote: String?
    let tint: Color
    /// Other food logged at this meal, when nobody's said how it relates.
    var eatenInstead: [String] = []
    var onNotYet: () -> Void = {}
    let onLog: () -> Void
    let onChange: () -> Void
    let onOpen: () -> Void
    let onUndo: () -> Void
    let onRelease: (AssignmentStatus, Bool) -> Void
    let onMoveTomorrow: () -> Void
    let onRemove: () -> Void
    let onThaw: () -> Void
    let onPack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 10) {
                    FoodImage(url: assignment.imageURL, cornerRadius: 8, tint: tint)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(assignment.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            PlanStatusChip(status: assignment.status)
                        }
                        if let restaurant = assignment.restaurant, !restaurant.isEmpty {
                            Text(restaurant).font(.caption).foregroundStyle(Theme.accent).lineLimit(1)
                        }
                        Text(assignment.portionLine).font(.caption).foregroundStyle(.secondary)
                        ReadinessLabel(readiness: readiness)
                        if let note = driftNote ?? assignment.notes {
                            Text(note).font(.caption2).foregroundStyle(Theme.textDim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the details")

            if !eatenInstead.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("You logged \(eatenInstead.formatted(.list(type: .and))). Instead of this?")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        smallButton("Instead", icon: nil, filled: true) { onRelease(.ateElse, false) }
                            .accessibilityIdentifier("plan.instead")
                        smallButton("Had both", icon: nil, filled: false, action: onLog)
                            .accessibilityIdentifier("plan.both")
                        smallButton("Not yet", icon: nil, filled: false, action: onNotYet)
                            .accessibilityIdentifier("plan.notYet")
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.1)))
            }

            if eatenInstead.isEmpty { HStack(spacing: 8) {
                switch assignment.status {
                case .planned:
                    if readiness.state == .thawPlanned, assignment.storage == .freezer {
                        smallButton("Thawing", icon: "drop.fill", filled: false, action: onThaw)
                    }
                    smallButton("Log meal", icon: "checkmark", filled: true, action: onLog)
                        .accessibilityIdentifier("plan.logMeal")
                    smallButton("Change", icon: "arrow.triangle.2.circlepath", filled: false, action: onChange)
                case .logged:
                    smallButton("Undo log", icon: "arrow.uturn.backward", filled: false, action: onUndo)
                case .ateElse, .skipped:
                    smallButton("Plan again", icon: "arrow.uturn.backward", filled: false) { onRelease(.planned, false) }
                }
                Menu {
                    if assignment.status == .planned {
                        if assignment.storage == .fridge || assignment.storage == .thawing {
                            Button { onPack() } label: { Label("Packed it", icon: "bag") }
                        }
                        Button { onMoveTomorrow() } label: { Label("Move to tomorrow", icon: "calendar") }
                        Button { onRelease(.ateElse, false) } label: { Label("Ate something else", icon: "fork.knife") }
                        if assignment.batchID != nil {
                            Button { onRelease(.ateElse, true) } label: { Label("Someone else ate this", icon: "person.2") }
                        }
                        Button { onRelease(.skipped, false) } label: { Label("Skipped the meal", systemImage: "xmark") }
                        Button(role: .destructive) { onRemove() } label: { Label("Remove from plan", systemImage: "trash") }
                    } else {
                        Button { onOpen() } label: { Label("Details", systemImage: "info.circle") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                        .frame(width: 34, height: 30)
                }
                .accessibilityLabel("More for \(assignment.title)")
            } }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.07)))
    }

    private func smallButton(_ title: String, icon: String?, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(icon: icon).font(.caption2.weight(.bold)) }
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .foregroundStyle(filled ? Color.white : tint)
            .background(Capsule().fill(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.15))))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }
}

/// The next preparation tasks, only when there's something to do. Helpful,
/// never a requirement: nothing here feeds a ring, a goal, or a streak.
struct FoodTasksCard: View {
    let items: [PrepAgendaItem]
    let onAct: (PrepAgendaItem) -> Void
    let onOpenPrep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Food prep", icon: "frying.pan.fill")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.textDim)
                Spacer()
                Button("View prep", action: onOpenPrep).font(.caption.bold())
            }
            ForEach(items.prefix(3)) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(icon: item.icon)
                        .font(.caption)
                        .foregroundStyle(item.kind == .attention ? Theme.danger : Theme.foodTint)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button(actionTitle(item)) { onAct(item) }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(Theme.foodTint)
                }
            }
            if items.count > 3 {
                Text("+ \(items.count - 3) more in Prep").font(.caption2).foregroundStyle(Theme.textDim)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.foodTint.opacity(0.22)))
        )
    }

    private func actionTitle(_ item: PrepAgendaItem) -> String {
        switch item.kind {
        case .shop: return "List"
        case .cook: return "Cooked"
        case .thaw: return "Done"
        case .pack: return "Packed"
        case .attention: return "Check"
        }
    }
}

/// Confirm what was actually eaten: portion, meal, and time. This is the
/// only step that turns a planned meal into intake.
struct LogPlannedMealSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let assignment: MealAssignment
    let plan: Plan
    var onLogged: () -> Void = {}

    @State private var servings: Double
    @State private var meal: Meal
    @State private var time: Date
    @State private var error: String?

    init(assignment: MealAssignment, plan: Plan, onLogged: @escaping () -> Void = {}) {
        self.assignment = assignment
        self.plan = plan
        self.onLogged = onLogged
        _servings = State(initialValue: assignment.servings)
        _meal = State(initialValue: assignment.meal)
        let cal = Calendar.current
        let isToday = cal.isDateInToday(assignment.date)
        let typical = assignment.meal.typicalMinutesOfDay
        _time = State(initialValue: isToday ? Date()
                      : cal.date(bySettingHour: typical / 60, minute: typical % 60, second: 0, of: assignment.date) ?? assignment.date)
    }

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    Text(assignment.title).font(.headline)
                    PortionStepper(title: "Portions you ate", servings: $servings,
                                   perServingCalories: assignment.perServing.calories)
                    Picker("Meal", selection: $meal) {
                        ForEach(Meal.allCases) { Text($0.label).tag($0) }
                    }
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                } footer: {
                    let n = assignment.perServing.scaled(by: servings)
                    Text(assignment.isReference ? "This is a reference, so it has no calories to log. Fill in its recipe first, or add what you ate with Add Food." : "Logs \(n.calories) cal and \(n.protein) g protein as normal, editable food.\(assignment.batchID != nil ? " The portion comes out of your leftovers." : "")\(n.partial ? " Only macros are known for this dish." : "")")
                }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            }
            .themedForm()
            .navigationTitle("Log meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log") {
                        do {
                            try store.log(assignment, servings: servings, meal: meal, at: time)
                            Haptics.success()
                            onLogged()
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .bold()
                    .disabled(assignment.isReference)
                    .accessibilityIdentifier("plan.confirmLog")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Where the food-planning screens hang off Day Plan.
enum FoodDestination: String, Identifiable {
    case plan, groceries, prep, library, discover
    var id: String { rawValue }
}

struct FoodDestinationView: View {
    let destination: FoodDestination
    let plan: Plan
    let profile: UserProfile
    var startDate: Date = Date()

    var body: some View {
        NavigationStack {
            switch destination {
            case .plan: MealPlanningSheet(plan: plan, profile: profile, startDate: startDate)
            case .groceries: GroceryListView(plan: plan)
            case .prep: PrepAgendaView(plan: plan, profile: profile)
            case .library: RecipeLibraryView(plan: plan, profile: profile)
            case .discover: DiscoverView(plan: plan, profile: profile)
            }
        }
        .themedRoot()
    }
}
