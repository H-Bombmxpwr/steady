import SwiftUI
import SwiftData

/// What to make, what's made, and where it is.
///
/// Cooking is recorded when it actually happens ("Finished cooking", with
/// the real yield), and prepared food is never counted as eaten: nothing on
/// this screen changes intake, HealthKit, rings or goals.
struct PrepAgendaView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile

    @Query(sort: \PrepSession.plannedDate) private var sessions: [PrepSession]
    @Query(sort: \PreparedBatch.preparedAt, order: .reverse) private var batches: [PreparedBatch]
    @Query private var assignments: [MealAssignment]
    @State private var cooking: PrepSession?
    @State private var adjusting: PreparedBatch?
    @State private var addingLeftovers = false
    @State private var error: String?
    @State private var showHistory = false

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }
    private var open: [PrepSession] { sessions.filter(\.isOpen) }
    private var active: [PreparedBatch] { batches.filter { $0.finishedAt == nil && !$0.isEmpty } }

    var body: some View {
        let agenda = store.agenda()
        PanelForm {
            if !agenda.isEmpty {
                Section {
                    ForEach(agenda) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.icon).foregroundStyle(item.kind == .attention ? Theme.danger : Theme.foodTint)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline.weight(.semibold))
                                Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            agendaAction(item)
                        }
                    }
                } header: {
                    SectionHeader(icon: "checklist", title: "Next up", tint: Theme.foodTint)
                }
            }

            Section {
                if open.isEmpty {
                    Text("Nothing to cook. Plan meals with recipes and their cooking shows up here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(open) { session in sessionRow(session) }
            } header: {
                SectionHeader(icon: "frying.pan.fill", title: "Cooking", tint: Theme.foodTint)
            } footer: {
                if !open.isEmpty {
                    Text("Hands-on time and when it's actually ready are shown separately — a slow cooker can be ten minutes of work and six hours away.")
                }
            }

            Section {
                if active.isEmpty {
                    Text("No leftovers recorded.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(active) { batch in batchRow(batch) }
                Button { addingLeftovers = true } label: { Label("Add food I made", systemImage: "plus") }
            } header: {
                SectionHeader(icon: "refrigerator.fill", title: "Prepared food", tint: Theme.supplementTint)
            } footer: {
                Text("Leftovers are best within 3–4 days in the fridge, or frozen for longer (USDA guidance). Treat these as reminders, not a safety guarantee — if in doubt, throw it out.")
            }

            let finished = batches.filter { $0.finishedAt != nil || $0.isEmpty }.prefix(10)
            if !finished.isEmpty {
                Section {
                    DisclosureGroup("Recently finished", isExpanded: $showHistory) {
                        ForEach(Array(finished)) { batch in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(batch.title)
                                Text("Made \(batch.preparedAt.formatted(.dateTime.weekday().month().day())) · \(QuantityFormatter.servings(batch.portionsMade)) portions")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
        }
        .themedForm()
        .navigationTitle("Prep & leftovers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(item: $cooking) { FinishCookingSheet(session: $0, plan: plan).themedRoot() }
        .sheet(item: $adjusting) { BatchAdjustSheet(batch: $0, plan: plan).themedRoot() }
        .sheet(isPresented: $addingLeftovers) { AddLeftoversSheet(plan: plan).themedRoot() }
    }

    @ViewBuilder
    private func agendaAction(_ item: PrepAgendaItem) -> some View {
        switch item.kind {
        case .cook:
            Button("Cooked") { cooking = sessions.first { $0.uid == item.targetID } }.buttonStyle(.bordered).font(.caption.bold())
        case .thaw:
            Button("Done") { run { if let a = assignments.first(where: { $0.uid == item.targetID }) { try store.thaw(a) } } }
                .buttonStyle(.bordered).font(.caption.bold())
        case .pack:
            Button("Packed") { run { if let a = assignments.first(where: { $0.uid == item.targetID }) { try store.pack(a) } } }
                .buttonStyle(.bordered).font(.caption.bold())
        case .attention:
            Button("Check") { adjusting = batches.first { $0.uid == item.targetID } }.buttonStyle(.bordered).font(.caption.bold())
        case .shop:
            NavigationLink("List") { GroceryListView(plan: plan) }.font(.caption.bold())
        }
    }

    private func sessionRow(_ session: PrepSession) -> some View {
        let recipe = store.recipe(session.recipeUID)
        let today = Calendar.current.startOfDay(for: Date())
        let late = session.plannedDate < today
        return Button { cooking = session } label: {
            HStack(spacing: 10) {
                FoodImage(url: recipe?.imageURL).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).foregroundStyle(.primary)
                    Text("\(late ? "Was planned " : "")\(ReadinessExplainer.dayWord(PrepPlanner.days(from: today, to: session.plannedDate))) · \(QuantityFormatter.servings(session.portions)) portions")
                        .font(.caption).foregroundStyle(late ? Theme.warn : .secondary)
                    if let recipe {
                        Text("\(recipe.activeMinutesValue) min hands-on\(recipe.elapsedMinutes > recipe.activeMinutesValue + 15 ? " · ready in \(FoodPlanningStore.duration(recipe.elapsedMinutes))" : "")")
                            .font(.caption2).foregroundStyle(Theme.textDim)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func batchRow(_ batch: PreparedBatch) -> some View {
        let reserved = store.reserved(in: batch)
        let age = batch.daysOld()
        return Button { adjusting = batch } label: {
            HStack(spacing: 10) {
                FoodImage(url: batch.imageURL, tint: Theme.supplementTint).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(batch.title).foregroundStyle(.primary)
                    HStack(spacing: 10) {
                        if batch.fridgePortions > 0.01 {
                            Label(QuantityFormatter.servings(batch.fridgePortions), systemImage: "refrigerator")
                        }
                        if batch.freezerPortions > 0.01 {
                            Label(QuantityFormatter.servings(batch.freezerPortions), systemImage: "snowflake")
                        }
                        Text(reserved > 0 ? "\(QuantityFormatter.servings(reserved)) planned" : "none planned")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    Text("Made \(ReadinessExplainer.dayWord(-age))")
                        .font(.caption2)
                        .foregroundStyle(age > PrepPlanner.maxFridgeDays + 1 && batch.fridgePortions > 0 ? Theme.danger : Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func run(_ change: () throws -> Void) {
        do { try change(); Haptics.success() } catch { self.error = error.localizedDescription }
    }
}

/// "Finished cooking": how much did it actually make, and when? Checking
/// off steps along the way doesn't count as cooking — only this does.
struct FinishCookingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let session: PrepSession
    let plan: Plan

    @State private var portions: Double
    @State private var cookedAt = Date()
    @State private var moveDate = Date()
    @State private var error: String?
    @State private var confirmDrop = false

    init(session: PrepSession, plan: Plan) {
        self.session = session
        self.plan = plan
        _portions = State(initialValue: session.portions)
    }

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    var body: some View {
        let recipe = store.recipe(session.recipeUID)
        NavigationStack {
            PanelForm {
                Section {
                    Text(session.title).font(.headline)
                    Stepper(value: $portions, in: 0.5...48, step: 0.5) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Made \(QuantityFormatter.servings(portions)) portions")
                            if abs(portions - session.portions) > 0.01 {
                                Text("Planned \(QuantityFormatter.servings(session.portions)). Meals that don't get a portion will say so.")
                                    .font(.caption).foregroundStyle(Theme.warn)
                            }
                        }
                    }
                    DatePicker("Finished", selection: $cookedAt, in: ...Date())
                } header: {
                    SectionHeader(icon: "checkmark.seal.fill", title: "What you made", tint: Theme.supplementTint)
                } footer: {
                    Text(recipe?.keepsFrozen == true
                         ? "Portions for meals more than 3 days out go in the freezer, with a reminder to thaw the night before."
                         : "Everything goes in the fridge.")
                }

                if let recipe, !recipe.steps.isEmpty {
                    Section {
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                            let done = session.stepsDone.contains(index)
                            Button {
                                try? store.toggleStep(index, in: session)
                            } label: {
                                HStack(alignment: .top) {
                                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(done ? Theme.accent : Theme.textDim)
                                    Text("\(index + 1). \(step)")
                                        .foregroundStyle(done ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        SectionHeader(icon: "list.number", title: "Method", tint: Theme.foodTint)
                    }
                    let factor = session.portions / max(0.25, recipe.servings)
                    Section {
                        ForEach(recipe.ingredients) { item in
                            HStack {
                                Text(item.name)
                                Spacer()
                                Text(item.quantity.map { QuantityFormatter.string($0 * factor, item.unit, in: plan.foodPlanning.unitSystem) } ?? "to taste")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("For \(QuantityFormatter.servings(session.portions)) portions")
                    }
                }

                Section {
                    DatePicker("Cook another day", selection: $moveDate, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    Button("Move it") {
                        do { try store.reschedule(session, to: moveDate); dismiss() } catch { self.error = error.localizedDescription }
                    }
                    Button("Not making it", role: .destructive) { confirmDrop = true }
                } header: {
                    Text("Missed it?")
                } footer: {
                    Text("The food doesn't exist until it's cooked, so meals planned on it stay unready until then.")
                }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            }
            .themedForm()
            .navigationTitle("Finished cooking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try store.completeSession(session, actualPortions: portions, cookedAt: cookedAt)
                            Haptics.success()
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .bold()
                }
            }
            .confirmationDialog("Not making \(session.title)?", isPresented: $confirmDrop, titleVisibility: .visible) {
                Button("Open those meals back up", role: .destructive) {
                    for id in session.assignmentIDs {
                        if let a = store.allAssignments().first(where: { $0.uid == id && $0.status == .planned }) {
                            try? store.remove(a)
                        }
                    }
                    dismiss()
                }
            } message: {
                Text("The meals it was feeding become open again so you can choose something else. Anything you bought stays on record.")
            }
        }
        .onAppear { moveDate = max(session.plannedDate, Calendar.current.startOfDay(for: Date())) }
    }
}

/// Freeze, thaw, give away, or throw out portions of a batch.
struct BatchAdjustSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let batch: PreparedBatch
    let plan: Plan
    @State private var amount: Double = 1
    @State private var error: String?

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    LabeledContent("In the fridge", value: QuantityFormatter.servings(batch.fridgePortions))
                    LabeledContent("In the freezer", value: QuantityFormatter.servings(batch.freezerPortions))
                    LabeledContent("Planned for meals", value: QuantityFormatter.servings(store.reserved(in: batch)))
                    LabeledContent("Made", value: batch.preparedAt.formatted(.dateTime.weekday().month().day().hour().minute()))
                    if !batch.freezes {
                        Label("This recipe isn't marked as freezing well.", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text(batch.title) }

                Section {
                    Stepper("Portions: \(QuantityFormatter.servings(amount))", value: $amount, in: 0.5...max(0.5, batch.remaining), step: 0.5)
                    Button { act { try store.freeze(amount, of: batch) } } label: { Label("Move to the freezer", systemImage: "snowflake") }
                        .disabled(batch.fridgePortions < 0.01)
                    Button { act { try store.thaw(amount, of: batch) } } label: { Label("Move to the fridge to thaw", systemImage: "drop") }
                        .disabled(batch.freezerPortions < 0.01)
                    Button { act { try store.remove(amount, from: batch, kind: .givenAway) } } label: { Label("Someone else ate it", systemImage: "person.2") }
                    Button(role: .destructive) { act { try store.remove(amount, from: batch, kind: .discarded) } } label: {
                        Label("Threw it out", systemImage: "trash")
                    }
                } footer: {
                    Text("None of these change what you've eaten. To log a portion as yours, add it to a meal or log it from Add Food.")
                }

                Section("History") {
                    ForEach(batch.events.reversed()) { event in
                        HStack {
                            Text(event.kind.rawValue.capitalized)
                            Spacer()
                            Text("\(QuantityFormatter.servings(event.portions)) · \(event.date.formatted(.dateTime.month().day().hour().minute()))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            }
            .themedForm()
            .navigationTitle("Leftovers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func act(_ change: () throws -> Void) {
        do { try change(); Haptics.success() } catch { self.error = error.localizedDescription }
    }
}

/// Record food you made without a plan: "I cooked a pot of chili."
struct AddLeftoversSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]
    @State private var recipe: SavedMeal?
    @State private var portions: Double = 4
    @State private var frozen: Double = 0
    @State private var cookedAt = Date()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            PanelForm {
                Picker("What", selection: $recipe) {
                    Text("Choose…").tag(SavedMeal?.none)
                    ForEach(saved.filter(\.inLibrary)) { Text($0.name).tag(Optional($0)) }
                }
                Stepper("Portions: \(QuantityFormatter.servings(portions))", value: $portions, in: 0.5...48, step: 0.5)
                Stepper("Frozen: \(QuantityFormatter.servings(frozen))", value: $frozen, in: 0...portions, step: 0.5)
                DatePicker("Made", selection: $cookedAt, in: ...Date())
                if let error { Text(error).foregroundStyle(Theme.danger) }
            }
            .themedForm()
            .navigationTitle("Add food I made")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let recipe else { return }
                        do {
                            try FoodPlanningStore(context: context, plan: plan)
                                .addBatch(from: recipe, portions: portions, frozen: frozen, cookedAt: cookedAt)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(recipe == nil)
                }
            }
        }
    }
}

/// One planned meal in full.
struct PlannedMealDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let assignment: MealAssignment
    let plan: Plan
    let profile: UserProfile
    @State private var logging = false
    @State private var error: String?

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    var body: some View {
        let recipe = store.recipe(assignment.recipeUID)
        PanelForm {
            Section {
                if assignment.imageURL != nil {
                    FoodImage(url: assignment.imageURL, cornerRadius: 12).frame(height: 170)
                        .listRowInsets(EdgeInsets())
                }
                HStack {
                    Text(assignment.title).font(.headline)
                    Spacer()
                    PlanStatusChip(status: assignment.status)
                }
                Text("\(assignment.label), \(assignment.date.formatted(.dateTime.weekday(.wide).month().day()))")
                    .font(.caption).foregroundStyle(.secondary)
                ReadinessLabel(readiness: store.readiness(assignment))
                SourceBadge(source: assignment.source)
            }
            if assignment.status == .planned {
                Section {
                    PortionStepper(title: "Your portion", servings: Binding(
                        get: { assignment.servings },
                        set: { try? store.setServings($0, for: assignment) }),
                                   perServingCalories: assignment.perServing.calories)
                    if assignment.householdPortions > 0 {
                        Text("Plus \(QuantityFormatter.servings(assignment.householdPortions)) for others — cooked and shopped for, not counted as yours.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Keep this when replanning", isOn: Binding(get: { assignment.pinned },
                                                                      set: { _ in try? store.togglePin(assignment) }))
                } footer: {
                    let n = assignment.portionNutrition
                    Text("\(n.calories) cal · \(n.protein) g protein\(assignment.targetCalories > 0 ? " · aim was ~\(assignment.targetCalories) cal" : "")\(n.partial ? ". Only macros are known." : "")")
                }
            }
            if let restaurant = assignment.restaurant {
                Section("Eating out") {
                    Text(restaurant)
                    if let order = assignment.orderNote { Text(order).font(.footnote).foregroundStyle(.secondary) }
                    if let link = assignment.sourceURL.flatMap(URL.init(string:)) { Link("Menu", destination: link) }
                    Text("Saved from a lookup — check the menu and ask about allergens when you order.")
                        .font(.caption2).foregroundStyle(Theme.textDim)
                }
            }
            if let notes = assignment.notes { Section { Text(notes).font(.footnote) } }
            if let recipe {
                Section {
                    NavigationLink { RecipeDetailView(recipe: recipe, plan: plan, profile: profile) } label: {
                        Label("Recipe", systemImage: "book.closed")
                    }
                }
            }
            Section {
                switch assignment.status {
                case .planned:
                    Button { logging = true } label: { Label("Log meal", systemImage: "checkmark.circle") }
                    Button(role: .destructive) { act { try store.remove(assignment); dismiss() } } label: {
                        Label("Remove from plan", systemImage: "trash")
                    }
                case .logged:
                    if !store.logStillExists(assignment) {
                        Text("The log entry for this was removed from the day. The portion stays used; undo to put it back.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button { act { try store.undoLog(assignment) } } label: { Label("Undo log", systemImage: "arrow.uturn.backward") }
                case .ateElse, .skipped:
                    Button { act { try store.reopen(assignment) } } label: { Label("Plan it again", systemImage: "arrow.uturn.backward") }
                }
            }
            if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
        }
        .themedForm()
        .navigationTitle(assignment.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $logging) { LogPlannedMealSheet(assignment: assignment, plan: plan).themedRoot() }
    }

    private func act(_ change: () throws -> Void) {
        do { try change(); Haptics.success() } catch { self.error = error.localizedDescription }
    }
}
