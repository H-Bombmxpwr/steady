import SwiftUI
import SwiftData

/// "What should I eat?" for one meal — from what's already made, something
/// to cook, something to buy, or a real restaurant nearby.
///
/// Opened from the day plan it aims at this meal's own target (its calories,
/// carbs, protein and fat, and whether it feeds a session soon). Opened from
/// anywhere else it falls back to what's left of the day.
///
/// Two different actions, kept apart on purpose:
/// - **Add to lunch** chooses food for later. It's a plan, not a log —
///   today's intake, rings, HealthKit and streak don't move.
/// - **Log** records it as eaten, as an ordinary editable FoodLog.
///
/// Every source is bounded by Food Preferences (stores, exclusions and
/// allergies), checked locally as well as in the prompt.
struct MealIdeasView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var day: DayLog
    let targets: DailyTargets
    var labs: AIFoodEstimator.LabSnapshot?
    var preferences: FoodPreferences = .empty
    /// Which meal these get logged under. Defaults to whatever's next.
    var meal: Meal = .suggested()
    /// The specific meal target, when the ask came from the day plan.
    var brief: AIFoodEstimator.MealBrief?
    /// Present when food can be planned as well as logged.
    var plan: Plan?
    var target: MealPickTarget?

    enum Source: String, CaseIterable, Identifiable {
        case ready, cook, buy, eatOut
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ready: return "Ready"
            case .cook: return "Cook"
            case .buy: return "Buy"
            case .eatOut: return "Eat out"
            }
        }
        var icon: String {
            switch self {
            case .ready: return "checkmark.seal.fill"
            case .cook: return "frying.pan.fill"
            case .buy: return "cart.fill"
            case .eatOut: return "fork.knife"
            }
        }
    }

    @Query private var profiles: [UserProfile]
    /// Why an idea suits the person's blood results, while it's being read.
    @State private var bloodWorkReason: BloodWorkMatch?

    @State private var source: Source = .ready
    @State private var error: String?
    @State private var loading = false
    @State private var done: Set<String> = []
    @State private var refreshing: Set<String> = []
    @State private var expanded: Set<String> = []

    // Cook
    @State private var cookIdeas: [DraftRecipe] = []
    @State private var timeLimit = 0
    @State private var mood = ""

    // Buy
    @State private var storeMeals: [StoreMealOption] = []

    // Eat out
    @State private var restaurantIdeas: [AIFoodEstimator.MealSuggestion] = []
    @State private var area = ""
    @State private var searchedArea: String?
    @State private var locating = false
    @State private var showLocationExplainer = false
    @AppStorage("ideas.lastArea") private var lastArea = ""

    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var savedMeals: [SavedMeal]
    @Query(sort: \PreparedBatch.preparedAt, order: .reverse) private var batches: [PreparedBatch]
    @Query private var assignments: [MealAssignment]

    @State private var toast: String?
    /// Just saved, and offered a book.
    @State private var placing: SavedMeal?
    @State private var suggestedBook: String?
    @State private var lastLogged: MealAssignment?

    private var remainingCalories: Int { max(0, targets.calories - day.totalCalories) }
    private var remainingProtein: Int { max(0, targets.proteinGrams - day.totalProtein) }
    private var requestedCalories: Int { target?.calories ?? brief?.calories ?? remainingCalories }
    // Don't shrink a real meal to a token portion to fit an exhausted budget.
    private var aimCalories: Int {
        FoodRecommendationPolicy.hasSmallBudget(requestedCalories, label: mealLabel) ? 0 : requestedCalories
    }
    private var aimProtein: Int { target?.protein ?? brief?.proteinGrams ?? remainingProtein }
    private var mealLabel: String { target?.label ?? brief?.label ?? meal.label }
    private var store: FoodPlanningStore? { plan.map { FoodPlanningStore(context: context, plan: $0) } }
    private var canPlan: Bool { plan != nil && target != nil }
    private var restrictions: FoodRestrictions {
        plan.map(FoodRestrictions.init(plan:)) ?? FoodRestrictions(avoid: preferences.dislikes, allergies: [], diets: [])
    }
    private var slot: PlannedMealSlot {
        target?.slot ?? PlannedMealSlot(date: day.date, meal: meal, occurrenceKey: FoodOccurrence.key(for: meal),
                                        label: mealLabel, minutesOfDay: meal.typicalMinutesOfDay, role: brief?.role,
                                        calories: aimCalories, proteinGrams: aimProtein,
                                        carbGrams: brief?.carbGrams ?? 0, fatGrams: brief?.fatGrams ?? 0,
                                        remainingCalories: aimCalories, isWorkDay: false, isPast: false,
                                        minutesBeforeSession: brief?.minutesBeforeSession)
    }
    private var isWorkLunch: Bool {
        guard let plan, meal == .lunch else { return false }
        return plan.foodPlanning.isWorkDay(target?.date ?? day.date)
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                targetSection
                Section {
                    TextTabs("Where from", selection: $source, label: \.label)
                        .listRowSeparator(.hidden)
                    .accessibilityIdentifier("ideas.source")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(.tabs)

                switch source {
                case .ready: readySections
                case .cook: cookSections
                case .buy: buySections
                case .eatOut: eatOutSections
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(canPlan ? "Choose \(mealLabel.lowercased())" : "What Should I Eat?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    UndoToast(text: toast) { undoLast() }
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(item: $placing) { meal in
                if let plan { BookSheet(recipe: meal, plan: plan, suggested: suggestedBook).themedRoot() }
            }
            .confirmationDialog("Find food near you?", isPresented: $showLocationExplainer, titleVisibility: .visible) {
                Button("Use My Location Once") { Task { await searchNearMe() } }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Steady checks where you are once to work out the neighbourhood to search. That neighbourhood name is sent with the request; your exact location isn't saved or sent. You can also type an area instead.")
            }
            .onAppear {
                if area.isEmpty { area = lastArea }
                if readyChoices.isEmpty && freeBatches.isEmpty { source = .cook }
            }
            .onChange(of: source) { _, new in Task { await loadIfNeeded(new) } }
            .task { await loadIfNeeded(source) }
            .alert("Why this suits your blood work", isPresented: Binding(get: { bloodWorkReason != nil }, set: { if !$0 { bloodWorkReason = nil } }),
                   presenting: bloodWorkReason) { _ in
                Button("Stop using my results") {
                    plan?.updateFoodPlanning { $0.discover.turnOff() }
                    try? context.save()
                }
                Button("OK", role: .cancel) {}
            } message: { Text($0.detail) }
        }
    }

    // MARK: Target

    private var targetSection: some View {
        Section {
            HStack(spacing: 16) {
                if let brief {
                    stat("\(brief.calories)", "cal target", tint: Theme.foodTint)
                    stat("\(brief.carbGrams) g", "carbs", tint: Theme.foodTint)
                    stat("\(brief.proteinGrams) g", "protein", tint: Theme.workoutTint)
                } else {
                    stat("\(remainingCalories)", "cal left", tint: Theme.foodTint)
                    stat("\(remainingProtein) g", "protein to go", tint: Theme.workoutTint)
                }
                stat(mealLabel, target.map { $0.dayName } ?? (brief == nil ? "up next" : "this meal"), tint: meal.color)
                Spacer()
            }
            .padding(.vertical, 2)
        } footer: {
            if let note = FoodRecommendationPolicy.budgetNote(calories: requestedCalories, label: mealLabel) {
                Text(note)
            }
            if canPlan {
                Text("“Add” plans it for \(target?.dayName ?? "later") without counting it as eaten. “Log” records it now.")
            } else if !preferences.isEmpty {
                Text(preferenceFooter)
            }
        }
    }

    // MARK: Ready

    private var freeBatches: [(PreparedBatch, Double)] {
        guard let store else { return [] }
        return batches.filter {
            $0.finishedAt == nil && !$0.isEmpty
                && FoodRecommendationPolicy.accepts(name: $0.title, calories: $0.perServing.calories, label: mealLabel)
        }
            .map { ($0, store.freePortions(in: $0)) }
            .filter { $0.1 >= 0.25 }
    }

    /// Saved meals that fit this meal best, closest first.
    private var readyChoices: [SavedMeal] {
        let library = savedMeals.filter { $0.inLibrary && !$0.isReference }
            .filter { FoodRecommendationPolicy.accepts(name: $0.name, calories: $0.caloriesPerServing,
                                                       label: mealLabel, ingredients: $0.ingredients.map(\.name)) }
            .filter { !restrictions.isEmpty ? restrictions.conflict(in: [$0.name]) == nil : true }
        let aim = max(1, aimCalories)
        return library.sorted { abs($0.caloriesPerServing - aim) < abs($1.caloriesPerServing - aim) }.prefix(10).map { $0 }
    }

    @ViewBuilder
    private var readySections: some View {
        if !freeBatches.isEmpty {
            Section {
                ForEach(freeBatches, id: \.0.uid) { batch, free in
                    let servings = min(free, PortionFit.servings(for: aimCalories, perServing: batch.perServing.calories))
                    readyRow(id: "batch-\(batch.uid)", title: batch.title,
                             reason: "Already made · \(QuantityFormatter.servings(free)) free \(free == 1 ? "portion" : "portions") \(batch.freezerPortions > 0 && batch.fridgePortions < servings ? "in the freezer" : "in the fridge") · cooked \(ReadinessExplainer.dayWord(-batch.daysOld()))",
                             nutrition: batch.perServing.scaled(by: servings), servings: servings,
                             imageURL: batch.imageURL) {
                        store?.choice(for: batch, servings: servings)
                    }
                }
            } header: {
                SectionHeader(icon: "refrigerator.fill", title: "Already made", tint: Theme.supplementTint)
            } footer: {
                Text("Leftovers that aren't promised to another meal.")
            }
        }
        if readyChoices.isEmpty && freeBatches.isEmpty {
            Section {
                Text("Nothing saved or cooked yet. Try Cook, Buy, or Eat out — anything you like can be saved for next time.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if !readyChoices.isEmpty {
            Section {
                ForEach(readyChoices) { saved in
                    let servings = saved.isRecipe ? PortionFit.servings(for: aimCalories, perServing: saved.caloriesPerServing) : 1
                    readyRow(id: "saved-\(saved.persistentModelID.hashValue)", title: saved.name,
                             reason: saved.hasRecipeDetails ? "Your recipe · cook it" : "Saved meal · log as is",
                             nutrition: saved.servingNutrition.scaled(by: servings), servings: servings,
                             imageURL: saved.imageURL) {
                        store?.choice(for: saved, servings: servings)
                    }
                }
            } header: {
                SectionHeader(icon: "bookmark.fill", title: "Saved meals & recipes", tint: Theme.accent)
            }
        }
    }

    private func readyRow(id: String, title: String, reason: String, nutrition: ServingNutrition,
                          servings: Double, imageURL: String?, choice: @escaping () -> FoodPlanningStore.Choice?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                FoodImage(url: imageURL).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("\(QuantityFormatter.servings(servings)) portion · \(nutrition.calories) cal · \(nutrition.protein) g protein")
                        .font(.caption2).foregroundStyle(Theme.textDim)
                }
            }
            actionRow(id: id, save: nil, refresh: nil) {
                guard let c = choice() else { return nil }
                return c
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Cook

    @ViewBuilder
    private var cookSections: some View {
        Section {
            Picker("Ready within", selection: $timeLimit) {
                Text("Any time").tag(0)
                Text("15 min").tag(15)
                Text("30 min").tag(30)
                Text("45 min").tag(45)
            }
            TextField("In the mood for… (optional)", text: $mood)
                .onSubmit { Task { await loadCook(reset: true) } }
            if isWorkLunch, plan?.foodPlanning.workHasMicrowave == false {
                Label("Work day with no microwave — ideas are good cold.", icon: "snowflake")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button { Task { await loadCook(reset: true) } } label: {
                HStack {
                    Label(cookIdeas.isEmpty ? "Find recipes" : "New ideas", systemImage: "sparkles")
                    if loading { Spacer(); ProgressView() }
                }
            }
            .disabled(loading)
        } header: {
            SectionHeader(icon: "frying.pan.fill", title: "Cook something", tint: Theme.foodTint)
        }
        resultsState(empty: cookIdeas.isEmpty) {
            Section {
                ForEach(cookIdeas) { recipe in cookRow(recipe) }
            } footer: {
                Text("Adding one updates your grocery list and prep. Nutrition is estimated.")
            }
        }
    }

    private func cookRow(_ r: DraftRecipe) -> some View {
        let servings = PortionFit.servings(for: aimCalories, perServing: r.perPortion.calories)
        let n = r.perPortion.scaled(by: servings)
        let id = r.id.uuidString
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(r.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(n.calories) cal · \(n.protein) g").font(.caption).foregroundStyle(.secondary)
            }
            if !r.summary.isEmpty { Text(r.summary).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                Label("\(r.activeMinutes) min hands-on", systemImage: "hand.raised")
                if let total = r.totalMinutes, total > r.activeMinutes + 5 {
                    Label("ready in \(FoodPlanningStore.duration(total))", systemImage: "clock")
                }
                if r.makeFresh { Label("make fresh", icon: "leaf") }
            }
            .font(.caption2).foregroundStyle(Theme.textDim)
            bloodWorkLabel(n, ingredients: r.ingredients.map(\.name))
            Text("\(QuantityFormatter.servings(servings)) of \(r.servings) portions · Created by Steady's AI")
                .font(.caption2).foregroundStyle(.tertiary)
            if let fit = PortionFit.describe(PortionFit.fit(calories: n.calories, protein: n.protein,
                                                            targetCalories: aimCalories, targetProtein: aimProtein)) {
                Text(fit).font(.caption2).foregroundStyle(Theme.warn)
            }
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(id) },
                                                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(r.ingredients) { item in
                        Text("• \(item.name)\(item.quantity.map { " — " + QuantityFormatter.string($0, item.unit, in: plan?.foodPlanning.unitSystem ?? .us) } ?? "")")
                    }
                    ForEach(Array(r.steps.enumerated()), id: \.offset) { i, step in Text("\(i + 1). \(step)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } label: {
                Text("Ingredients and method").font(.caption.weight(.semibold))
            }
            actionRow(id: id, save: { saveDraft(r) }, refresh: { Task { await refreshCook(r) } }) {
                let saved = r.makeSavedMeal(inLibrary: false)
                context.insert(saved)
                var choice = store?.choice(for: saved, servings: servings)
                    ?? FoodPlanningStore.Choice(source: .cook, title: r.name, nutrition: r.perPortion, servings: servings)
                choice.recipe = saved
                return choice
            }
        }
        .padding(.vertical, 4)
    }

    /// Said only when the person let Discover use their results, and worked
    /// out here: the AI that wrote the idea isn't told.
    @ViewBuilder
    private func bloodWorkLabel(_ nutrition: ServingNutrition, ingredients: [String]) -> some View {
        if let plan, let profile = profiles.first,
           let match = DiscoverContext.bloodWork(plan: plan, profile: profile, labsEnabled: LabCoaching.isOn)?.match(nutrition, ingredients: ingredients) {
            Button { bloodWorkReason = match } label: {
                Label("Suits your blood work: \(match.label)", systemImage: "drop.fill")
                    .font(.caption2.weight(.medium)).foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Says which result and why")
        }
    }

    // MARK: Buy

    @ViewBuilder
    private var buySections: some View {
        Section {
            Button { Task { await loadBuy(reset: true) } } label: {
                HStack {
                    Label(storeMeals.isEmpty ? "Find something to buy" : "New ideas", icon: "cart")
                    if loading { Spacer(); ProgressView() }
                }
            }
            .disabled(loading)
        } header: {
            SectionHeader(icon: "cart.fill", title: "Buy it ready", tint: Theme.foodTint)
        } footer: {
            Text(preferences.stores.isEmpty
                 ? "Things sold at most supermarkets. Add your stores in Food Preferences for ideas that match them."
                 : "From what \(preferences.stores.joined(separator: ", ")) usually sell — stock varies by branch.")
        }
        resultsState(empty: storeMeals.isEmpty) {
            Section {
                ForEach(storeMeals) { option in buyRow(option) }
            }
        }
    }

    private func buyRow(_ o: StoreMealOption) -> some View {
        let id = o.id.uuidString
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(o.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(o.nutrition.calories) cal · \(o.nutrition.protein) g").font(.caption).foregroundStyle(.secondary)
            }
            if !o.why.isEmpty { Text(o.why).font(.caption).foregroundStyle(.secondary) }
            ForEach(o.items, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
            Label(o.availability, icon: "storefront").font(.caption2).foregroundStyle(Theme.textDim)
            bloodWorkLabel(o.nutrition, ingredients: o.items)
            actionRow(id: id, save: { saveBuy(o) }, refresh: nil) {
                let saved = buyRecipe(o, inLibrary: false)
                context.insert(saved)
                var choice = FoodPlanningStore.Choice(source: .buy, title: o.name, nutrition: o.nutrition, recipe: saved)
                choice.notes = o.store.map { "From \($0)" }
                return choice
            }
        }
        .padding(.vertical, 4)
    }

    /// A store meal as a tiny recipe: its items become grocery rows.
    private func buyRecipe(_ o: StoreMealOption, inLibrary: Bool) -> SavedMeal {
        let saved = SavedMeal.recipe(name: o.name, servings: 1, perPortion: o.nutrition,
                                     ingredients: o.items.map { RecipeIngredient(name: $0, quantity: 1, unit: .count) },
                                     steps: [])
        saved.makeFresh = true
        saved.activeMinutes = 0
        saved.sourceName = o.store
        saved.origin = .ai
        saved.inLibrary = inLibrary
        saved.summary = o.why
        return saved
    }

    // MARK: Eat out

    @ViewBuilder
    private var eatOutSections: some View {
        Section {
            HStack {
                TextField("Neighbourhood, town or ZIP", text: $area)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.search)
                    .onSubmit { Task { await searchArea(area) } }
                    .accessibilityIdentifier("ideas.area")
                Button("Search") { Task { await searchArea(area) } }
                    .disabled(area.trimmingCharacters(in: .whitespaces).isEmpty || loading)
            }
            Button {
                Haptics.tap()
                if PlaceLocator.shared.needsPermission { showLocationExplainer = true } else { Task { await searchNearMe() } }
            } label: {
                HStack {
                    Label("Use my location once", systemImage: "location")
                    Spacer()
                    if locating { ProgressView() }
                }
            }
            .disabled(locating || loading)
            .accessibilityIdentifier("ideas.restaurants")
            if let plan { RestaurantChoices(plan: plan, target: target) }
        } header: {
            SectionHeader(icon: "fork.knife", title: "Eat out", tint: Theme.accent)
        } footer: {
            Text(searchedArea.map { "Real menus around \($0), found with web search. Menus, prices and opening hours change — check with the restaurant, especially for allergies." }
                 ?? "Healthy orders at real places, sized to this meal. Type an area, or use your location once — it isn't saved.")
        }
        resultsState(empty: restaurantIdeas.isEmpty) {
            Section {
                ForEach(restaurantIdeas) { s in restaurantRow(s) }
            }
            if !searchSuggestions.isEmpty {
                Section {
                    ForEach(searchSuggestions, id: \.self) { html in
                        SearchSuggestionsView(html: html).frame(height: 62)
                    }
                } footer: {
                    Text("Google searches related to these results. Tapping one opens your browser.")
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    /// One set from each lookup still on screen.
    private var searchSuggestions: [String] {
        restaurantIdeas.compactMap(\.searchSuggestions).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func restaurantRow(_ s: AIFoodEstimator.MealSuggestion) -> some View {
        let id = s.id.uuidString
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(s.calories) cal · \(s.proteinGrams) g").font(.caption).foregroundStyle(.secondary)
            }
            if let restaurant = s.restaurant, !restaurant.isEmpty {
                Label(restaurant, icon: "fork.knife").font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
            }
            if let order = s.order, !order.isEmpty {
                Label(order, systemImage: "hand.raised").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !s.why.isEmpty { Text(s.why).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                Label(s.publishedNutrition ? "Published numbers" : "Estimated numbers",
                      icon: s.publishedNutrition ? "checkmark.seal" : "questionmark.circle")
                if let at = s.retrievedAt { Text("Looked up \(at.formatted(.relative(presentation: .named)))") }
            }
            .font(.caption2).foregroundStyle(Theme.textDim)
            if let link = s.menuURL.flatMap(URL.init(string:)) {
                Link(destination: link) { Label("Menu", systemImage: "arrow.up.right.square") }.font(.caption)
            }
            actionRow(id: id, save: { saveRestaurant(s) }, refresh: { Task { await refreshRestaurant(s) } }) {
                var choice = FoodPlanningStore.Choice(source: .eatOut, title: s.name,
                                                      nutrition: ServingNutrition(calories: s.calories, protein: s.proteinGrams,
                                                                                  facts: s.facts, partial: false))
                choice.restaurant = s.restaurant
                choice.orderNote = s.order
                choice.sourceURL = s.menuURL
                choice.notes = s.publishedNutrition ? "Restaurant's published numbers" : "Estimated — \(s.assumed ?? "from the ingredients")"
                return choice
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Shared pieces

    @ViewBuilder
    private func resultsState<Content: View>(empty: Bool, @ViewBuilder content: () -> Content) -> some View {
        if loading && empty {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(locating ? "Working out what's around you…" : "Thinking about what fits…").foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
        } else if let error, empty {
            Section { RetryRow(message: error) { self.error = nil; Task { await loadIfNeeded(source, force: true) } } }
        } else {
            content()
        }
    }

    /// Add / Log / Save / ↻ — Add only when there's a meal to plan into.
    ///
    /// One height, one line, one shape for every control: the two text
    /// actions share the width, the two icon actions are fixed circles. The
    /// meal's name stays out of the button — the sheet title already says
    /// which meal this is, and "Add to afternoon snack" wrapped to three lines.
    private func actionRow(id: String, save: (() -> Void)?, refresh: (() -> Void)?,
                           choice: @escaping () -> FoodPlanningStore.Choice?) -> some View {
        let added = done.contains("add-\(id)")
        let logged = done.contains("log-\(id)")
        let saved = done.contains("save-\(id)")
        return HStack(spacing: 8) {
            if canPlan {
                IdeaPillButton(title: added ? "Added" : "Add",
                               icon: added ? "checkmark" : "calendar.badge.plus",
                               tint: added ? .green : Theme.accent, filled: true) {
                    add(id: id, choice())
                }
                .disabled(added)
                .accessibilityLabel(added ? "Added to \(mealLabel.lowercased())" : "Add to \(mealLabel.lowercased())")
            }
            IdeaPillButton(title: logged ? "Logged" : "Log",
                           icon: logged ? "checkmark" : "plus",
                           tint: logged ? .green : Theme.foodTint, filled: false) {
                logNow(id: id, choice())
            }
            .disabled(logged)
            if let save {
                IdeaIconButton(icon: saved ? "bookmark.fill" : "bookmark", tint: Theme.foodTint) {
                    save()
                    done.insert("save-\(id)")
                    Haptics.success()
                }
                .disabled(saved)
                .accessibilityLabel("Save for next time")
            }
            if let refresh {
                IdeaIconButton(icon: "arrow.clockwise", tint: Theme.textDim,
                               busy: refreshing.contains(id), action: refresh)
                    .disabled(refreshing.contains(id) || loading)
                    .accessibilityLabel("Swap this idea for another")
            }
        }
        .padding(.top, 4)
    }

    private func stat(_ value: String, _ label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var preferenceFooter: String {
        var parts: [String] = []
        if !preferences.stores.isEmpty { parts.append("Shopping at \(preferences.stores.joined(separator: ", "))") }
        if !preferences.dislikes.isEmpty { parts.append("skipping \(preferences.dislikes.joined(separator: ", "))") }
        return parts.joined(separator: " · ") + "."
    }

    // MARK: - Actions

    private func add(id: String, _ choice: FoodPlanningStore.Choice?) {
        guard let choice, let target, let store else { return }
        do {
            try store.assign(choice, date: target.date, meal: target.meal, occurrenceKey: target.occurrenceKey,
                             label: target.label, targetCalories: target.calories, targetProtein: target.protein)
            done.insert("add-\(id)")
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Log now, through the same bridge a planned meal uses, so it gets Undo
    /// and (for leftovers) takes the portion out of the batch.
    private func logNow(id: String, _ choice: FoodPlanningStore.Choice?) {
        guard let choice else { return }
        if let store {
            do {
                let when = target?.date ?? day.date
                let a = try store.assign(choice, date: when, meal: meal,
                                         occurrenceKey: "now-\(UUID().uuidString.prefix(8))", label: mealLabel,
                                         targetCalories: aimCalories, targetProtein: aimProtein, resync: false)
                try store.log(a, meal: meal)
                lastLogged = a
                done.insert("log-\(id)")
                showToast("Logged to \(meal.label)")
            } catch {
                self.error = error.localizedDescription
            }
        } else {
            let n = choice.nutrition.scaled(by: choice.servings)
            let food = FoodLog(name: choice.restaurant.map { "\(choice.title) — \($0)" } ?? choice.title,
                               calories: n.calories, proteinGrams: n.protein, source: "ai", facts: n.facts)
            food.partialNutrition = n.partial
            day.addFood(food, meal: meal)
            done.insert("log-\(id)")
            Haptics.success()
        }
    }

    private func undoLast() {
        guard let a = lastLogged, let store else { return }
        try? store.undoLog(a)
        try? store.remove(a)
        lastLogged = nil
        done = done.filter { !$0.hasPrefix("log-") }
        withAnimation { toast = nil }
    }

    private func showToast(_ text: String) {
        Haptics.success()
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            withAnimation { if toast == text { toast = nil } }
        }
    }

    private func saveDraft(_ r: DraftRecipe) {
        place(r.makeSavedMeal(inLibrary: true), in: nil)
    }

    private func saveBuy(_ o: StoreMealOption) {
        place(buyRecipe(o, inLibrary: true), in: "Store meals")
    }

    private func place(_ meal: SavedMeal, in book: String?) {
        context.insert(meal)
        try? context.save()
        guard plan != nil else { return }
        suggestedBook = book ?? RecipeBooks.suggestion(origin: meal.origin, link: meal.sourceURL)
        placing = meal
    }

    private func saveRestaurant(_ s: AIFoodEstimator.MealSuggestion) {
        let name = s.restaurant.map { "\(s.name) — \($0)" } ?? s.name
        let saved = SavedMeal(name: name, servings: 1, defaultMeal: meal)
        // Saved orders are records, not fresh menu results — the note says so.
        saved.notes = (["Saved order", s.order, s.assumed].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
        saved.sourceURL = s.menuURL
        saved.items.append(SavedMealItem(name: name, calories: s.calories, proteinGrams: s.proteinGrams,
                                         grams: s.grams, source: "ai", density: s.density, facts: s.facts))
        place(saved, in: "Restaurant orders")
    }

    // MARK: - Loading

    private func loadIfNeeded(_ source: Source, force: Bool = false) async {
        switch source {
        case .ready: break
        case .cook: if cookIdeas.isEmpty || force { await loadCook(reset: true) }
        case .buy: if storeMeals.isEmpty || force { await loadBuy(reset: true) }
        case .eatOut:
            if force, let place = searchedArea { await searchArea(place) }
            else if restaurantIdeas.isEmpty, !lastArea.isEmpty, searchedArea == nil { await searchArea(lastArea) }
        }
    }

    private var planner: MealPlannerAI { MealPlannerAI() }
    private var taste: TasteProfile {
        let prefs = plan?.foodPlanning
        return TasteProfile(ratings: prefs?.ratings ?? [], rejectedIdeas: prefs?.rejectedIdeas ?? [])
    }

    private func loadCook(reset: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            cookIdeas = try await planner.cookIdeas(for: slot, count: 3, maxMinutes: timeLimit == 0 ? nil : timeLimit,
                                                    noMicrowave: isWorkLunch && plan?.foodPlanning.workHasMicrowave == false,
                                                    restrictions: restrictions, stores: preferences.stores,
                                                    avoid: reset ? [] : cookIdeas.map(\.name), taste: taste, note: mood)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func refreshCook(_ r: DraftRecipe) async {
        refreshing.insert(r.id.uuidString)
        defer { refreshing.remove(r.id.uuidString) }
        if let next = try? await planner.cookIdeas(for: slot, count: 1, maxMinutes: timeLimit == 0 ? nil : timeLimit,
                                                   noMicrowave: isWorkLunch && plan?.foodPlanning.workHasMicrowave == false,
                                                   restrictions: restrictions, stores: preferences.stores,
                                                   avoid: cookIdeas.map(\.name), taste: taste, note: mood).first,
           let index = cookIdeas.firstIndex(where: { $0.id == r.id }) {
            withAnimation { cookIdeas[index] = next }
        }
    }

    private func loadBuy(reset: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            storeMeals = try await planner.storeMeals(for: slot, stores: preferences.stores, restrictions: restrictions,
                                                      count: 3, avoid: reset ? [] : storeMeals.map(\.name))
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func searchNearMe() async {
        locating = true
        error = nil
        do {
            let place = try await PlaceLocator.shared.nearbyPlaceName()
            locating = false
            area = place
            await searchArea(place)
        } catch {
            locating = false
            self.error = error.localizedDescription + " You can type an area instead."
        }
    }

    private func searchArea(_ place: String) async {
        let place = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty, !loading else { return }
        searchedArea = place
        lastArea = place
        restaurantIdeas = []
        loading = true
        defer { loading = false }
        do {
            restaurantIdeas = try await askRestaurants(count: 3, avoid: [], nearby: place)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func refreshRestaurant(_ s: AIFoodEstimator.MealSuggestion) async {
        guard let place = searchedArea else { return }
        refreshing.insert(s.id.uuidString)
        defer { refreshing.remove(s.id.uuidString) }
        if let next = try? await askRestaurants(count: 1, avoid: restaurantIdeas.map(\.name), nearby: place).first,
           let index = restaurantIdeas.firstIndex(where: { $0.id == s.id }) {
            withAnimation { restaurantIdeas[index] = next }
        }
    }

    private func askRestaurants(count: Int, avoid: [String], nearby: String) async throws -> [AIFoodEstimator.MealSuggestion] {
        try await AIFoodEstimator.suggestMeals(
            meal: mealLabel.lowercased(),
            remainingCalories: remainingCalories,
            remainingProtein: remainingProtein,
            eatenToday: day.foods.map(\.name),
            labs: labs,
            preferences: preferences,
            brief: brief ?? (target != nil ? slot.brief : nil),
            count: count,
            avoid: avoid,
            nearby: nearby)
    }
}

// MARK: - Idea action controls

private let ideaControlHeight: CGFloat = 36

/// A text action on an idea card: capsule, single line, shares the row's width.
private struct IdeaPillButton: View {
    let title: String
    let icon: String
    let tint: Color
    let filled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(icon: icon).font(.caption.weight(.bold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(filled ? Color.white : tint)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: ideaControlHeight)
            .background(Capsule().fill(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.15))))
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }
}

/// An icon-only action on an idea card: a circle the same height as the pills.
private struct IdeaIconButton: View {
    let icon: String
    let tint: Color
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView().controlSize(.small) }
                else { Image(icon: icon).font(.subheadline.weight(.semibold)) }
            }
            .foregroundStyle(tint)
            .frame(width: ideaControlHeight, height: ideaControlHeight)
            .background(Circle().fill(tint.opacity(0.15)))
            .contentShape(Circle())
        }
        .buttonStyle(.pressable)
    }
}
