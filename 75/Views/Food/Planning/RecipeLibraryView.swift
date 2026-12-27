import SwiftUI
import SwiftData

/// One library: quick-log saved meals and full cooking recipes side by side,
/// plus a Discover shelf of real, sourced recipes people are making.
struct RecipeLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile

    enum Tab: String, CaseIterable, Identifiable {
        case saved = "Saved", discover = "Discover"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .saved
    @State private var search = ""
    @State private var importing = false
    @State private var list: RecipeCatalog.List = .trending
    @State private var catalog: RecipeCatalog? = RecipeCatalog.current()
    @State private var working: String?
    @State private var refreshing = false
    @State private var error: String?
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]

    private var taste: TasteProfile {
        TasteProfile(ratings: plan.foodPlanning.ratings, rejectedIdeas: plan.foodPlanning.rejectedIdeas)
    }

    var body: some View {
        PanelList {
            Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
            switch tab {
            case .saved: savedList
            case .discover: discoverList
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
        .scrollContentBackground(.hidden)
        .brandBackground()
        .navigationTitle("Saved meals & recipes")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: SavedMeal.self) { RecipeDetailView(recipe: $0, plan: plan, profile: profile) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add a recipe")
            }
        }
        .sheet(isPresented: $importing) { ImportRecipeSheet(plan: plan).themedRoot() }
    }

    @ViewBuilder
    private var savedList: some View {
        let library = saved.filter { $0.inLibrary && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        if library.isEmpty {
            Text("Save meals from Add Food or meal ideas, or tap + to add a recipe from a link or pasted text.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        let recipes = library.filter(\.hasRecipeDetails)
        let quick = library.filter { !$0.hasRecipeDetails }
        if !recipes.isEmpty {
            Section {
                ForEach(recipes) { row($0) }
                    .onDelete { offsets in delete(offsets.map { recipes[$0] }) }
            } header: {
                SectionHeader(icon: "book.closed.fill", title: "Recipes", tint: Theme.foodTint)
            }
        }
        if !quick.isEmpty {
            Section {
                ForEach(quick) { row($0) }
                    .onDelete { offsets in delete(offsets.map { quick[$0] }) }
            } header: {
                SectionHeader(icon: "bookmark.fill", title: "Quick meals", tint: Theme.accent)
            } footer: {
                Text("These log as they are. Add recipe details to any of them to use it for groceries and prep.")
            }
        }
    }

    private func row(_ recipe: SavedMeal) -> some View {
        NavigationLink(value: recipe) {
            HStack(spacing: 12) {
                FoodImage(url: recipe.imageURL).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.name).lineLimit(2)
                    Text(recipe.servingSummary).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(recipe.sourceLabel)
                        if recipe.crockPot { Label("Crock pot", systemImage: "timer") }
                        if let v = taste.rating(uid: recipe.uidRaw, name: recipe.name)?.verdict { Image(systemName: v.symbol) }
                    }
                    .font(.caption2).foregroundStyle(Theme.textDim)
                }
            }
        }
    }

    private func delete(_ items: [SavedMeal]) {
        items.forEach { context.delete($0) }
        try? context.save()
    }

    @ViewBuilder
    private var discoverList: some View {
        Section {
            Picker("List", selection: $list) { ForEach(RecipeCatalog.List.allCases) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented)
        }
        .listRowBackground(Color.clear)
        if let catalog {
            let restrictions = FoodRestrictions(plan: plan)
            let ideas = catalog.ideas(in: list)
                .filter { !taste.rejects($0.title) && restrictions.conflict(in: [$0.title] + ($0.ingredients ?? [])) == nil }
                .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
            Section {
                if ideas.isEmpty { Text("Nothing here fits your preferences right now.").foregroundStyle(.secondary) }
                ForEach(ideas) { idea in ideaRow(idea) }
            } footer: {
                Text("Updated \(catalog.fetchedAt.formatted(.relative(presentation: .named))). Links go to the original recipe. Swipe left on anything you don't want suggested.")
            }
            if list == .trending {
                Section {
                    Button {
                        Task { await refresh() }
                    } label: {
                        HStack {
                            Label("Look for what's new", systemImage: "arrow.clockwise")
                            if refreshing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(refreshing)
                } footer: {
                    Text("Reads a few public recipe feeds and picks dishes from them — titles and links come from the source.")
                }
            }
        } else {
            Text("No recipe catalog available.").foregroundStyle(.secondary)
        }
    }

    private func ideaRow(_ idea: RecipeIdea) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if idea.imageURL != nil {
                FoodImage(url: idea.imageURL, cornerRadius: 12).frame(height: 150)
            }
            Text(idea.title).font(.headline)
            if (idea.ingredients ?? []).isEmpty {
                Text("The post doesn't list ingredients, so saving it estimates them.").font(.caption).foregroundStyle(Theme.warn)
            }
            if !idea.why.isEmpty { Text(idea.why).font(.subheadline).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                if let c = idea.calories { Text("~\(c) cal") }
                if let p = idea.protein { Text("\(p) g protein") }
                if let m = idea.minutes { Text("\(m) min") }
                if idea.crockPot == true { Label("Crock pot", systemImage: "timer") }
            }
            .font(.caption).foregroundStyle(Theme.textDim)
            HStack {
                if let name = idea.sourceName, let link = idea.sourceURL.flatMap(URL.init(string:)) {
                    Link("On \(name)", destination: link).font(.caption)
                }
                Spacer()
                Button {
                    Task { await save(idea) }
                } label: {
                    if working == idea.id.uuidString { ProgressView() } else { Label("Save recipe", systemImage: "bookmark") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.foodTint)
                .disabled(working != nil)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button("Not for me") {
                plan.updateFoodPlanning { $0.rejectedIdeas.append(idea.title) }
                try? context.save()
            }
            .tint(Theme.danger)
        }
    }

    /// Writes the idea up into a full recipe, keeping its source.
    private func save(_ idea: RecipeIdea) async {
        working = idea.id.uuidString
        defer { working = nil }
        do {
            let recipe = try await MealPlannerAI().recipe(from: idea, for: nil, servings: 4, restrictions: FoodRestrictions(plan: plan))
            let meal = recipe.makeSavedMeal(inLibrary: true)
            meal.origin = .adapted
            context.insert(meal)
            try context.save()
            Haptics.success()
            tab = .saved
        } catch { self.error = error.localizedDescription }
    }

    private func refresh() async {
        refreshing = true
        defer { refreshing = false }
        do { catalog = try await RecipeCatalog.refresh(restrictions: FoodRestrictions(plan: plan)) }
        catch { self.error = "Couldn't look for new recipes right now — the saved list still works." }
    }
}

/// Add your own: a link to a recipe page, or the recipe pasted in. Kept as
/// written, with purchase quantities so it can drive groceries and prep.
struct ImportRecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    @State private var input = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    TextField("Paste a link, or the whole recipe", text: $input, axis: .vertical)
                        .lineLimit(6...14)
                } footer: {
                    Text("A recipe site link works best. For Instagram or TikTok, paste the caption. Nutrition per portion is estimated and stays editable.")
                }
                if working { HStack { ProgressView(); Text("Reading your recipe…") } }
                if let error { Text(error).foregroundStyle(Theme.danger) }
            }
            .themedForm()
            .navigationTitle("Add a recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                }
            }
        }
    }

    private func add() async {
        working = true
        error = nil
        defer { working = false }
        do {
            let recipe = try await MealPlannerAI().importRecipe(input)
            context.insert(recipe.makeSavedMeal(inLibrary: true))
            try context.save()
            Haptics.success()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// A recipe in full: what it takes, how it's made, how it keeps, where it's
/// from — and the ways to use it.
struct RecipeDetailView: View {
    @Environment(\.modelContext) private var context
    @Bindable var recipe: SavedMeal
    let plan: Plan
    let profile: UserProfile

    @State private var portions: Double = 0
    @State private var stepsDone: Set<Int> = []
    @State private var planning = false
    @State private var editing = false
    @State private var cookedSheet = false
    @State private var askingWhy = false
    @State private var reasons: Set<String> = []
    @State private var note = ""
    @State private var message: String?

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }
    private var system: FoodUnitSystem { plan.foodPlanning.unitSystem }
    private var rating: RecipeRating? {
        TasteProfile(ratings: plan.foodPlanning.ratings).rating(uid: recipe.uidRaw, name: recipe.name)
    }

    var body: some View {
        PanelForm {
            if recipe.imageURL != nil {
                Section { FoodImage(url: recipe.imageURL, cornerRadius: 0).frame(height: 230).listRowInsets(EdgeInsets()) }
            }
            Section {
                if let summary = recipe.summary { Text(summary) }
                HStack {
                    stat("\(recipe.caloriesPerServing)", "cal")
                    stat("\(recipe.proteinPerServing) g", "protein")
                    stat("\(Int(recipe.factsPerServing.carbsGrams.rounded())) g", "carbs")
                    if recipe.activeMinutes != nil { stat("\(recipe.activeMinutesValue)", "min") }
                }
                Text("Per portion · makes \(QuantityFormatter.servings(recipe.servings))")
                    .font(.caption).foregroundStyle(.secondary)
                if recipe.elapsedMinutes > recipe.activeMinutesValue + 15 {
                    Label("Ready in \(FoodPlanningStore.duration(recipe.elapsedMinutes)) — only \(recipe.activeMinutesValue) min of that is you.",
                          systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                }
                if recipe.partialNutrition {
                    Label("Only calories and macros are known; other nutrients show as not provided, not zero.",
                          systemImage: "info.circle").font(.caption2).foregroundStyle(Theme.textDim)
                }
                HStack(spacing: 8) {
                    if recipe.freezes == true { TagChip(text: "FREEZES", tint: Theme.waterTint) }
                    if recipe.packable == true { TagChip(text: "PACKS", tint: Theme.supplementTint) }
                    if recipe.makeFresh { TagChip(text: "MAKE FRESH", tint: Theme.accent) }
                    if recipe.crockPot { TagChip(text: "CROCK POT", tint: Theme.warn) }
                    if recipe.serveRaw != nil { TagChip(text: recipe.serve.label.uppercased(), tint: Theme.textDim) }
                }
            }

            Section {
                Button { planning = true } label: { Label("Add to a meal", systemImage: "calendar.badge.plus") }
                if recipe.hasRecipeDetails {
                    Button { cookedSheet = true } label: { Label("I cooked this", systemImage: "frying.pan") }
                }
                Button {
                    recipe.inLibrary.toggle()
                    try? context.save()
                } label: {
                    Label(recipe.inLibrary ? "In Saved Meals" : "Save to Saved Meals",
                          systemImage: recipe.inLibrary ? "bookmark.fill" : "bookmark")
                }
            }

            if recipe.hasRecipeDetails {
                Section {
                    Stepper("For \(QuantityFormatter.servings(shownPortions)) portions", value: Binding(get: { shownPortions }, set: { portions = $0 }),
                            in: 0.5...48, step: 0.5)
                    ForEach(recipe.ingredients) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                if let n = item.note { Text(n).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(item.quantity.map { QuantityFormatter.string($0 * shownPortions / max(0.25, recipe.servings), item.unit, in: system) } ?? "to taste")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    SectionHeader(icon: "basket.fill", title: "Ingredients", tint: Theme.foodTint)
                } footer: {
                    Text("Scaling changes the shopping amounts, not the nutrition of a portion.")
                }
                if !recipe.steps.isEmpty {
                    Section {
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                            Button {
                                if stepsDone.contains(index) { stepsDone.remove(index) } else { stepsDone.insert(index) }
                            } label: {
                                HStack(alignment: .top) {
                                    Image(systemName: stepsDone.contains(index) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(stepsDone.contains(index) ? Theme.accent : Theme.textDim)
                                    Text("\(index + 1). \(step)").foregroundStyle(stepsDone.contains(index) ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        SectionHeader(icon: "list.number", title: "Method", tint: Theme.foodTint)
                    }
                }
            } else {
                Section {
                    Button { editing = true } label: { Label("Add recipe details", systemImage: "square.and.pencil") }
                } footer: {
                    Text("Add what you buy for it to use this for groceries and prep. Until then it logs exactly as saved.")
                }
                if let notes = recipe.notes, !notes.isEmpty { Section("Notes") { Text(notes).font(.footnote) } }
            }

            if let storage = recipe.storageNotes, !storage.isEmpty { Section("Storing it") { Text(storage) } }
            if let pack = recipe.packNotes, !pack.isEmpty { Section("Packing it") { Text(pack) } }

            Section("Source") {
                if let link = recipe.sourceURL.flatMap(URL.init(string:)) {
                    Link(recipe.sourceLabel, destination: link)
                } else {
                    Text(recipe.sourceLabel).foregroundStyle(.secondary)
                }
            }

            Section("Made it? How was it?") {
                HStack {
                    ForEach(Verdict.allCases) { verdict in
                        Button {
                            if verdict == .notAgain { askingWhy = true } else { rate(verdict) }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: verdict.symbol)
                                Text(verdict.label).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(rating?.verdict == verdict ? Theme.accent : Theme.textDim)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let reasons = rating?.reasons, !reasons.isEmpty {
                    Text(reasons.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message { Section { Text(message).font(.footnote) } }
        }
        .themedForm()
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if recipe.hasRecipeDetails {
                Button("Edit") { editing = true }
            }
        }
        .sheet(isPresented: $planning) {
            NavigationStack { AddRecipeToMealSheet(recipe: recipe, plan: plan, profile: profile) }.themedRoot()
        }
        .sheet(isPresented: $editing) {
            NavigationStack { RecipeIngredientsEditor(recipe: recipe) }.themedRoot()
        }
        .sheet(isPresented: $cookedSheet) {
            CookedThisSheet(recipe: recipe, plan: plan).themedRoot()
        }
        .sheet(isPresented: $askingWhy) {
            NavigationStack {
                PanelForm {
                    Section {
                        ForEach(RecipeRating.reasonOptions, id: \.self) { reason in
                            Toggle(reason, isOn: Binding(get: { reasons.contains(reason) },
                                                         set: { if $0 { reasons.insert(reason) } else { reasons.remove(reason) } }))
                        }
                        TextField("Anything else (optional)", text: $note)
                    } footer: {
                        Text("It won't be suggested again. This is about this dish — it doesn't ban its ingredients.")
                    }
                }
                .themedForm()
                .navigationTitle("What didn't work?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { askingWhy = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { rate(.notAgain); askingWhy = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .themedRoot()
        }
    }

    private var shownPortions: Double { portions > 0 ? portions : recipe.servings }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack {
            Text(value).font(.headline)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func rate(_ verdict: Verdict) {
        let uid = recipe.ensureUID()
        plan.updateFoodPlanning { p in
            p.ratings.removeAll { $0.recipeUID == uid || $0.recipeName == recipe.name }
            p.ratings.append(RecipeRating(recipeUID: uid, recipeName: recipe.name, verdict: verdict,
                                          reasons: verdict == .notAgain ? Array(reasons) : [],
                                          note: note.isEmpty ? nil : note,
                                          ingredients: recipe.ingredients.map(\.name)))
        }
        if verdict == .loved { recipe.inLibrary = true }
        try? context.save()
        Haptics.success()
        message = verdict == .notAgain ? "Got it — it won't be suggested again." : "Saved. Plans lean toward what you like."
    }
}

/// Add a recipe to one meal on one day.
struct AddRecipeToMealSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let recipe: SavedMeal
    let plan: Plan
    let profile: UserProfile
    @State private var date = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var meal: Meal = .dinner
    @State private var servings: Double = 1
    @State private var fitted = false
    @State private var error: String?

    var body: some View {
        PanelForm {
            DatePicker("Day", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
            Picker("Meal", selection: $meal) {
                ForEach(FoodPlanningContextBuilder.scheduledMeals(plan: plan)) { Text($0.label).tag($0) }
            }
            PortionStepper(title: "Your portion", servings: $servings, perServingCalories: recipe.caloriesPerServing)
            if let target = target {
                Text("That meal aims for about \(target.calories) cal.").font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(Theme.danger) }
        }
        .themedForm()
        .navigationTitle("Add to a meal")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: fit)
        .onChange(of: meal) { _, _ in fit() }
        .onChange(of: date) { _, _ in fit() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let store = FoodPlanningStore(context: context, plan: plan)
                    var choice = store.choice(for: recipe, servings: servings)
                    choice.servings = servings
                    let t = target
                    do {
                        try store.assign(choice, date: date, meal: meal,
                                         occurrenceKey: t.map(FoodOccurrence.key(for:)) ?? FoodOccurrence.key(for: meal),
                                         label: t?.label ?? meal.label, targetCalories: t?.calories ?? 0,
                                         targetProtein: t?.proteinGrams ?? 0)
                        Haptics.success()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }

    private var target: MealPlanEngine.MealTarget? {
        FoodPlanningContextBuilder.mealTargets(on: date, plan: plan, profile: profile)
            .first { $0.target.meal == meal && !$0.target.isSynthetic }?.target
    }

    private func fit() {
        if let t = target { servings = PortionFit.servings(for: t.calories, perServing: recipe.caloriesPerServing) }
    }
}

/// Record a batch made from this recipe, outside any plan.
struct CookedThisSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let recipe: SavedMeal
    let plan: Plan
    @State private var portions: Double = 0
    @State private var frozen: Double = 0
    @State private var cookedAt = Date()

    var body: some View {
        NavigationStack {
            PanelForm {
                Stepper("Made \(QuantityFormatter.servings(portions)) portions", value: $portions, in: 0.5...48, step: 0.5)
                Stepper("Froze \(QuantityFormatter.servings(frozen))", value: $frozen, in: 0...max(0, portions), step: 0.5)
                DatePicker("Finished", selection: $cookedAt, in: ...Date())
                Text("Leftovers appear under Ready when you choose a meal. Nothing is logged until you eat it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .themedForm()
            .navigationTitle("I cooked this")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if portions == 0 { portions = recipe.servings } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        try? FoodPlanningStore(context: context, plan: plan).addBatch(from: recipe, portions: portions, frozen: frozen, cookedAt: cookedAt)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Add or fix what you buy for a recipe, how many it makes, and how it keeps.
/// Never invented from calories: amounts come from you.
struct RecipeIngredientsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var recipe: SavedMeal
    @State private var items: [RecipeIngredient] = []
    @State private var steps = ""
    @State private var yield: Double = 1
    @State private var active: Int = 30

    var body: some View {
        PanelForm {
            Section {
                Stepper("Makes \(QuantityFormatter.servings(yield)) portions", value: $yield, in: 1...48, step: 1)
                Stepper("Hands-on: \(active) min", value: $active, in: 0...240, step: 5)
                Toggle("Freezes well", isOn: Binding(get: { recipe.freezes ?? false }, set: { recipe.freezes = $0 }))
                Toggle("Packs well for work", isOn: Binding(get: { recipe.packable ?? true }, set: { recipe.packable = $0 }))
                Toggle("Make fresh, no prep session", isOn: $recipe.makeFresh)
            } footer: {
                Text("Changing what it makes changes the per-portion numbers — the batch's total stays the same.")
            }
            Section("What you buy") {
                ForEach($items) { $item in
                    VStack(alignment: .leading) {
                        TextField("Ingredient, as bought", text: $item.name)
                        HStack {
                            TextField("Amount", value: $item.quantity, format: .number).keyboardType(.decimalPad)
                            Picker("", selection: $item.unit) {
                                Text("g").tag(FoodBaseUnit.grams)
                                Text("ml").tag(FoodBaseUnit.milliliters)
                                Text("count").tag(FoodBaseUnit.count)
                            }
                            .pickerStyle(.segmented)
                        }
                        Picker("Aisle", selection: $item.category) {
                            ForEach(GroceryCategory.allCases) { Text($0.label).tag($0) }
                        }
                        .font(.caption)
                    }
                }
                .onDelete { items.remove(atOffsets: $0) }
                Button { items.append(RecipeIngredient(name: "", quantity: nil, unit: .grams)) } label: {
                    Label("Add ingredient", systemImage: "plus")
                }
            }
            Section("Method (one step per line)") {
                TextField("Steps", text: $steps, axis: .vertical).lineLimit(4...12)
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Recipe details")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            items = recipe.ingredients
            steps = recipe.steps.joined(separator: "\n")
            yield = recipe.servings
            active = recipe.activeMinutesValue
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    recipe.ingredients = items.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
                    recipe.steps = steps.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    recipe.activeMinutes = active
                    if abs(yield - recipe.servings) > 0.01 { recipe.setServings(yield) }
                    recipe.ensureUID()
                    if recipe.origin == nil { recipe.origin = .manual }
                    recipe.noteEdited()
                    try? context.save()
                    dismiss()
                }
            }
        }
    }
}
