import SwiftData
import SwiftUI

/// What the buttons do, for a card, a full-screen page and a dish's own page
/// alike.
@MainActor @Observable
final class DiscoverActions {
    enum Sheet: Identifiable {
        case book(SavedMeal, String?)
        case meal(SavedMeal)
        /// A video or post: its words have to be read before it's a recipe.
        case read(DiscoverItem, thenPlan: Bool)
        case order(DiscoverItem)
        case bloodWork(BloodWorkMatch)
        /// Something shared to Steady from another app, still to be checked.
        case shared(RecipeInbox.Item)

        var id: String {
            switch self {
            case .book(let m, _): "book-\(m.persistentModelID.hashValue)"
            case .meal(let m): "meal-\(m.persistentModelID.hashValue)"
            case .read(let i, _): "read-\(i.id)"
            case .order(let i): "order-\(i.id)"
            case .bloodWork: "blood"
            case .shared(let i): "shared-\(i.id)"
            }
        }
    }

    struct Toast: Identifiable {
        let id = UUID()
        let text: String
        var undo: (() -> Void)?
    }

    let plan: Plan
    let profile: UserProfile
    /// The meal Discover was opened from: "Add" goes straight to it.
    let target: MealPickTarget?
    @ObservationIgnored var context: ModelContext?

    var sheet: Sheet?
    /// Shown once the sheet in front has closed.
    @ObservationIgnored private var next: Sheet?
    var toast: Toast?
    var error: String?
    private(set) var working: Set<String> = []
    private(set) var hidden: Set<String> = []
    /// Bumped when blood work is switched, so the feed is made again.
    private(set) var bloodWorkChanges = 0
    /// The screens showing, front one last. Only it presents sheets.
    var screens: [UUID] = []

    init(plan: Plan, profile: UserProfile, target: MealPickTarget?) {
        self.plan = plan
        self.profile = profile
        self.target = target
    }

    var personal: DiscoverPersonal { DiscoverPersonal(plan: plan, profile: profile) }
    var addTitle: String { target.map { "Add to \($0.label.lowercased())" } ?? "Add to a meal" }

    // MARK: Save

    func save(_ item: DiscoverItem) {
        if let meal = savedMeal(for: item) { sheet = .book(meal, nil); return }
        switch item.kind {
        case .video, .post: sheet = .read(item, thenPlan: false)
        case .restaurant:
            attempt(item) { context in
                let meal = try self.saveOrder(item, context)
                self.sheet = .book(meal, "Restaurant orders")
            }
        case .recipe:
            attempt(item) { context in
                let meal = try await RecipeSaver().save(item, plan: self.plan, in: context)
                // Already in its book. Tapping Saved opens the choice.
                self.toast = Toast(text: "Saved\(meal.books.first.map { " to \($0)" } ?? "")") {
                    context.delete(meal)
                    try? context.save()
                }
            }
        }
    }

    func add(_ item: DiscoverItem) {
        if item.kind == .restaurant {
            if let target { orderFor(target, item) } else { sheet = .order(item) }
            return
        }
        if let meal = savedMeal(for: item) { plan(meal); return }
        switch item.kind {
        case .video, .post: sheet = .read(item, thenPlan: true)
        default:
            attempt(item) { context in
                self.plan(try await RecipeSaver().save(item, plan: self.plan, in: context))
            }
        }
    }

    /// Read from its video or post, and saved with its books already chosen.
    func wasRead(_ meal: SavedMeal, thenPlan: Bool) {
        if thenPlan { next = target == nil ? .meal(meal) : nil }
        if thenPlan, target != nil { plan(meal) } else if !thenPlan { toast = Toast(text: "Saved \(meal.name)") }
    }

    func sheetClosed() {
        if let next { self.next = nil; sheet = next }
    }

    private func plan(_ meal: SavedMeal) {
        guard let target, let context else { sheet = .meal(meal); return }
        let store = FoodPlanningStore(context: context, plan: plan)
        let choice = store.choice(for: meal, servings: PortionFit.servings(for: target.calories, perServing: meal.caloriesPerServing))
        assign(choice, to: target, store)
    }

    private func orderFor(_ target: MealPickTarget, _ item: DiscoverItem) {
        guard let context else { return }
        assign(Self.order(item), to: target, FoodPlanningStore(context: context, plan: plan))
    }

    private func assign(_ choice: FoodPlanningStore.Choice, to target: MealPickTarget, _ store: FoodPlanningStore) {
        do {
            let made = try store.assign(choice, date: target.date, meal: target.meal, occurrenceKey: target.occurrenceKey,
                                        label: target.label, targetCalories: target.calories, targetProtein: target.protein)
            Haptics.success()
            toast = Toast(text: "Added to \(target.label.lowercased())") { try? store.remove(made) }
        } catch { self.error = error.localizedDescription }
    }

    static func order(_ item: DiscoverItem, calories: Int? = nil) -> FoodPlanningStore.Choice {
        let known = calories ?? item.calories
        var choice = FoodPlanningStore.Choice(source: .eatOut, title: item.title,
                                              nutrition: ServingNutrition(calories: known ?? 0, protein: item.nutrition?.protein.map { Int($0.rounded()) } ?? 0,
                                                                          facts: item.facts, partial: true))
        choice.restaurant = item.chain
        choice.sourceURL = item.url
        choice.imageURL = item.image
        if known == nil { choice.notes = "Calories not given. Put them in when you log it." }
        return choice
    }

    private func saveOrder(_ item: DiscoverItem, _ context: ModelContext) throws -> SavedMeal {
        var draft = RecipeDraft()
        draft.name = item.chain.map { "\(item.title) (\($0))" } ?? item.title
        draft.sourceURL = item.url
        draft.sourceName = item.source
        draft.imageURL = item.image
        draft.origin = .imported
        if let calories = item.nutrition?.calories {
            draft.setPerServing(calories: calories, protein: item.nutrition?.protein ?? 0, carbs: item.nutrition?.carbs ?? 0, fat: item.nutrition?.fat ?? 0)
        } else {
            draft.asReference = true
        }
        return try RecipeSheet.save(draft, in: context)
    }

    func savedMeal(for item: DiscoverItem) -> SavedMeal? {
        let url: String? = item.url
        let found = try? context?.fetch(FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.sourceURL == url }))
        return found?.first { $0.inLibrary }
    }

    private func attempt(_ item: DiscoverItem, _ work: @escaping (ModelContext) async throws -> Void) {
        guard let context, !working.contains(item.id) else { return }
        working.insert(item.id)
        error = nil
        Task {
            defer { working.remove(item.id) }
            do {
                try await work(context)
                Haptics.success()
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Not for me

    func reject(_ item: DiscoverItem) {
        Haptics.tap()
        hidden.insert(item.id)
        plan.hideDish(item.title)
        try? context?.save()
        toast = Toast(text: "Hidden. You won't see it again.") { [self] in
            hidden.remove(item.id)
            plan.showDish(item.title)
            try? context?.save()
        }
    }

    // MARK: Blood work

    func useBloodWork() { personal.useBloodWork(); bloodWorkChanges += 1; Haptics.success() }
    func declineBloodWork() { personal.declineBloodWork(); bloodWorkChanges += 1 }
    func turnOffBloodWork() {
        personal.turnOffBloodWork()
        bloodWorkChanges += 1
        sheet = nil
        toast = Toast(text: "Blood work is off in Discover")
    }
}

extension DiscoverItem {
    var calories: Int? { nutrition?.calories.map { Int($0.rounded()) } }

    var facts: NutritionFacts {
        NutritionFacts(carbsGrams: nutrition?.carbs ?? 0, fatGrams: nutrition?.fat ?? 0, saturatedFatGrams: nutrition?.saturatedFat ?? 0,
                       cholesterolMg: nutrition?.cholesterol ?? 0, sodiumMg: nutrition?.sodium ?? 0, fiberGrams: nutrition?.fiber ?? 0,
                       sugarGrams: nutrition?.sugar ?? 0, ironMg: nutrition?.iron ?? 0)
    }
}

// MARK: - What goes around every Discover screen

private struct DiscoverHost: ViewModifier {
    @Bindable var actions: DiscoverActions
    @State private var id = UUID()

    private var isFront: Bool { actions.screens.last == id }

    func body(content: Content) -> some View {
        content
            .onAppear { actions.screens = actions.screens.filter { $0 != id } + [id] }
            .onDisappear { actions.screens.removeAll { $0 == id } }
            .sheet(item: Binding(get: { isFront ? actions.sheet : nil }, set: { actions.sheet = $0 }), onDismiss: actions.sheetClosed) { sheet in
                Group {
                    switch sheet {
                    case .book(let meal, let suggested): BookSheet(recipe: meal, plan: actions.plan, suggested: suggested)
                    case .meal(let meal): NavigationStack { AddRecipeToMealSheet(recipe: meal, plan: actions.plan, profile: actions.profile) }
                    case .read(let item, let thenPlan):
                        RecipeSheet(start: .shared(item.url), plan: actions.plan, onSaved: { actions.wasRead($0, thenPlan: thenPlan) })
                    case .order(let item): DiscoverOrderSheet(item: item, actions: actions)
                    case .bloodWork(let match): BloodWorkReasonSheet(match: match, actions: actions)
                    case .shared(let item):
                        RecipeSheet(start: .shared(item.input), plan: actions.plan, onSaved: {
                            RecipeInbox.shared.remove(item.id)
                            actions.wasRead($0, thenPlan: actions.target != nil)
                        })
                    }
                }
                .themedRoot()
            }
            .alert("Couldn't do that", isPresented: Binding(get: { isFront && actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(actions.error ?? "") }
            .overlay(alignment: .bottom) {
                if isFront, let toast = actions.toast {
                    DiscoverToast(toast: toast) { actions.toast = nil }
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: actions.toast?.id)
    }
}

extension View {
    /// The sheets, errors and undo that Discover's buttons lead to.
    func discoverHost(_ actions: DiscoverActions) -> some View { modifier(DiscoverHost(actions: actions)) }
}

private struct DiscoverToast: View {
    let toast: DiscoverActions.Toast
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(toast.text).font(.subheadline.weight(.medium)).lineLimit(3)
            Spacer(minLength: 0)
            if let undo = toast.undo {
                Button("Undo") { undo(); close(); Haptics.success() }
                    .font(.subheadline.weight(.bold))
                    .tint(Theme.accent)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("discover.undo")
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 48)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline))
        .padding(.horizontal, 16)
        .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { close() }
        }
    }
}

/// A restaurant dish onto a day: eating out, so no groceries and no prep.
private struct DiscoverOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: DiscoverItem
    let actions: DiscoverActions
    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var meal: Meal = .suggested()
    @State private var calories = ""
    @State private var error: String?

    private var target: MealPlanEngine.MealTarget? {
        FoodPlanningContextBuilder.mealTargets(on: date, plan: actions.plan, profile: actions.profile)
            .first { $0.target.meal == meal && !$0.target.isSynthetic }?.target
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    DatePicker("Day", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    Picker("Meal", selection: $meal) {
                        ForEach(FoodPlanningContextBuilder.scheduledMeals(plan: actions.plan)) { Text($0.label).tag($0) }
                    }
                    if item.calories == nil {
                        LabeledContent("Calories (optional)") {
                            TextField("Not given", text: $calories).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    Text("Goes on your plan as eating out. It adds nothing to groceries or prep.")
                }
                if let error { Text(error).foregroundStyle(Theme.danger) }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Add to a meal")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                let meals = FoodPlanningContextBuilder.scheduledMeals(plan: actions.plan)
                if !meals.contains(meal), let first = meals.first { meal = first }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: add) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        guard let context = actions.context else { return }
        let t = target, store = FoodPlanningStore(context: context, plan: actions.plan)
        do {
            let made = try store.assign(DiscoverActions.order(item, calories: Int(calories)), date: date, meal: meal,
                                        occurrenceKey: t.map(FoodOccurrence.key(for:)) ?? FoodOccurrence.key(for: meal),
                                        label: t?.label ?? meal.label, targetCalories: t?.calories ?? 0, targetProtein: t?.proteinGrams ?? 0)
            Haptics.success()
            actions.toast = .init(text: "Added to \(meal.label.lowercased())") { try? store.remove(made) }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
