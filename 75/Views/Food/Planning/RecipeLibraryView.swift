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
    @State private var adding: Adding?
    @State private var waiting: [RecipeInbox.Item] = []
    @Environment(\.scenePhase) private var scenePhase
    @State private var list: RecipeCatalog.List = .trending
    @State private var catalog: RecipeCatalog? = RecipeCatalog.current()
    @State private var working: String?
    @State private var refreshing = false
    @State private var error: String?
    @State private var toast: Toast?
    @State private var placing: Placing?
    @State private var naming = false
    @State private var bookName = ""
    @State private var opened: OpenedBook?
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]

    private struct Adding: Identifiable {
        let id = UUID()
        let start: RecipeIntakeView.Start
        /// The shared recipe this came from, taken off the list once saved.
        var inboxID: String?
    }

    /// What just happened in Discover, and how to take it back.
    private struct Toast: Identifiable {
        let id = UUID()
        let text: String
        let undo: () -> Void
    }

    private struct Placing: Identifiable {
        let recipe: SavedMeal
        var id: PersistentIdentifier { recipe.persistentModelID }
    }

    private struct OpenedBook: Hashable { let name: String }

    private var taste: TasteProfile {
        TasteProfile(ratings: plan.foodPlanning.ratings, rejectedIdeas: plan.foodPlanning.rejectedIdeas)
    }

    var body: some View {
        PanelList {
            TextTabs("Show", selection: $tab, label: \.rawValue)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(.tabs)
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
        .navigationDestination(item: $opened) { book in RecipeBookView(name: book.name, plan: plan) { row($0) } }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { adding = .init(start: .paste) } label: { Label("Import recipe", icon: "link") }
                    Button { adding = .init(start: .byHand) } label: { Label("Create by hand", systemImage: "square.and.pencil") }
                    Button { adding = .init(start: .create) } label: { Label("Create with AI", systemImage: "sparkles") }
                    Button { adding = .init(start: .reference) } label: { Label("Save a reference", icon: "bookmark") }
                    Divider()
                    Button { bookName = ""; naming = true } label: { Label("New book", icon: "books.vertical") }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add a recipe")
                    .accessibilityIdentifier("library.add")
            }
        }
        .sheet(item: $adding, onDismiss: loadWaiting) { item in
            RecipeSheet(start: item.start, plan: plan) { _ in
                if let id = item.inboxID { RecipeInbox.shared.remove(id) }
                tab = .saved
            }
            .themedRoot()
        }
        .sheet(item: $placing) { BookSheet(recipe: $0.recipe, plan: plan).themedRoot() }
        .alert("New book", isPresented: $naming) {
            TextField("Name", text: $bookName).textInputAutocapitalization(.words)
            Button("Create") {
                plan.addBook(bookName, meals: saved)
                tab = .saved
            }
            Button("Cancel", role: .cancel) {}
        }
        .overlay(alignment: .bottom) {
            if let toast {
                UndoToast(text: toast.text) {
                    toast.undo()
                    self.toast = nil
                }
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { self.toast = nil }
                }
            }
        }
        .animation(.spring(duration: 0.3), value: toast?.id)
        .onChange(of: tab) { _, _ in error = nil; toast = nil }
        .onAppear(perform: loadWaiting)
        .onChange(of: plan.recipeBooks(saved), initial: true) { _, books in plan.keepBooks(books) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { loadWaiting() } }
    }

    private func loadWaiting() { waiting = RecipeInbox.shared.items().filter { $0.finished == nil } }

    @ViewBuilder
    private var savedList: some View {
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { item in
                    Button { adding = .init(start: .shared(item.input), inboxID: item.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(Color.primary).lineLimit(2)
                                Text("Shared \(item.receivedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Review").font(.subheadline.weight(.semibold))
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { waiting[$0].id }.forEach(RecipeInbox.shared.remove)
                    loadWaiting()
                }
            } header: {
                SectionHeader(icon: "tray.and.arrow.down.fill", title: "To review", tint: Theme.warn)
            } footer: {
                Text("Shared to Steady and not saved yet. Swipe to remove one.")
            }
        }
        shelf
        let library = saved.filter { $0.inLibrary && $0.matches(search: search) }
        if library.isEmpty, !search.isEmpty {
            Text("No matches.").foregroundStyle(.secondary)
        } else if library.isEmpty {
            Text("Save meals from Add Food or meal ideas, or tap + to import a recipe, write one yourself, or have AI make one.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        let recipes = library.filter { $0.hasRecipeDetails || $0.isReference }
        let quick = library.filter { !$0.hasRecipeDetails && !$0.isReference }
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

    /// Books that match the search by name or by what's in them.
    @ViewBuilder
    private var shelf: some View {
        let all = saved.filter(\.inLibrary)
        let books = plan.recipeBooks(saved).map { name in (name: name, meals: all.filter { $0.isIn(name) }) }
            .filter { book in search.isEmpty || book.name.localizedStandardContains(search) || book.meals.contains { $0.matches(search: search) } }
        if !books.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(books, id: \.name) { book in
                            Button { opened = OpenedBook(name: book.name) } label: { BookCover(name: book.name, meals: book.meals) }
                                .buttonStyle(.pressable)
                                .accessibilityIdentifier("shelf.\(book.name)")
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                SectionHeader(icon: "books.vertical.fill", title: "Books", tint: Theme.accent)
            }
        }
    }

    private func row(_ recipe: SavedMeal) -> some View {
        // Not a value link: on a stack that also opens books with `item:`, the
        // book is pushed again over the recipe.
        NavigationLink { RecipeDetailView(recipe: recipe, plan: plan, profile: profile) } label: {
            HStack(spacing: 12) {
                FoodImage(url: recipe.imageURL).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.name).lineLimit(2)
                    if recipe.isReference {
                        TagChip(text: "REFERENCE", tint: Theme.textDim)
                    } else {
                        Text(recipe.servingSummary).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(recipe.sourceLabel)
                        if recipe.crockPot { Label("Crock pot", icon: "timer") }
                        if let v = taste.rating(uid: recipe.uidRaw, name: recipe.name)?.verdict { Image(icon: v.symbol) }
                    }
                    .font(.caption2).foregroundStyle(Theme.textDim)
                    if !recipe.books.isEmpty {
                        HStack(spacing: 4) {
                            Image(icon: "book.closed")
                            Text(recipe.books.joined(separator: ", ")).lineLimit(1)
                        }
                        .font(.caption2).foregroundStyle(Theme.textDim)
                    }
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button { placing = Placing(recipe: recipe) } label: { Label("Books", icon: "books.vertical") }.tint(Theme.accent)
        }
        .contextMenu {
            Button { placing = Placing(recipe: recipe) } label: { Label("Move to a book", icon: "books.vertical") }
        }
    }

    private func delete(_ items: [SavedMeal]) {
        items.forEach { context.delete($0) }
        try? context.save()
    }

    @ViewBuilder
    private var discoverList: some View {
        Section {
            TextTabs("List", selection: $list, label: \.label)
        }
        .listRowBackground(Color.clear)
        if let catalog {
            let fits = RecipeCatalog(fetchedAt: catalog.fetchedAt, ideas: catalog.usable(taste: taste, restrictions: FoodRestrictions(plan: plan)))
            let ideas = fits.ideas(in: list)
                .filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
            Section {
                if ideas.isEmpty { Text("Nothing here fits your preferences right now.").foregroundStyle(.secondary) }
                ForEach(ideas) { idea in ideaRow(idea) }
            } footer: {
                Text("Updated \(catalog.fetchedAt.formatted(.relative(presentation: .named))). Links go to the original recipe. Swipe left on a dish to hide it.")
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
            let reason = idea.reason()
            if !reason.isEmpty { Text(reason).font(.subheadline).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                if let c = idea.calories { Text("~\(c) cal") }
                if let p = idea.protein { Text("\(p) g protein") }
                if let m = idea.minutes { Text("\(m) min") }
                if idea.crockPot == true { Label("Crock pot", icon: "timer") }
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
                    if working == idea.id.uuidString { ProgressView() }
                    else if isSaved(idea) { Label("Saved", icon: "bookmark.fill") }
                    else { Label("Save recipe", icon: "bookmark") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(Theme.foodTint)
                .disabled(working != nil || isSaved(idea))
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button("Not for me") {
                plan.hideDish(idea.title)
                try? context.save()
                toast = Toast(text: "Hid \(idea.title)") {
                    plan.showDish(idea.title)
                    try? context.save()
                }
            }
            .tint(Theme.danger)
        }
    }

    private func isSaved(_ idea: RecipeIdea) -> Bool {
        guard let link = idea.sourceURL else { return false }
        return saved.contains { $0.inLibrary && $0.sourceURL == link }
    }

    /// Saves the whole recipe with its source, and stays here.
    private func save(_ idea: RecipeIdea) async {
        working = idea.id.uuidString
        error = nil
        defer { working = nil }
        do {
            let meal = try await RecipeSaver().save(idea, plan: plan, in: context)
            Haptics.success()
            toast = Toast(text: meal.books.first.map { "Saved to \($0)" } ?? "Saved") {
                context.delete(meal)
                try? context.save()
            }
        } catch { self.error = error.localizedDescription }
    }

    private func refresh() async {
        refreshing = true
        error = nil
        defer { refreshing = false }
        do { catalog = try await RecipeCatalog.refresh(restrictions: FoodRestrictions(plan: plan)) }
        catch { self.error = "Couldn't look for new recipes right now — the saved list still works." }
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
    /// Turning a reference into a recipe, rather than editing its name and link.
    @State private var fillingIn = false
    @State private var cookedSheet = false
    @State private var askingWhy = false
    @State private var reasons: Set<String> = []
    @State private var note = ""
    @State private var message: String?
    /// Deleted from the edit screen, so nothing here reads it again.
    @State private var gone = false
    @Environment(\.dismiss) private var dismiss
    @Query private var library: [SavedMeal]

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }
    private var system: FoodUnitSystem { plan.foodPlanning.unitSystem }
    private var rating: RecipeRating? {
        TasteProfile(ratings: plan.foodPlanning.ratings).rating(uid: recipe.uidRaw, name: recipe.name)
    }

    var body: some View {
        if gone { Color.clear.brandBackground() } else { page }
    }

    private func delete() {
        editing = false
        gone = true
        // Once the edit screen has closed.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            dismiss()
            context.delete(recipe)
            try? context.save()
        }
    }

    private var editable: RecipeDraft {
        var draft = RecipeDraft(meal: recipe)
        draft.ingredients = draft.ingredients.measured(in: system, from: recipe.notes)
        if fillingIn { draft.asReference = false }
        return draft
    }

    private var page: some View {
        PanelForm {
            if recipe.imageURL != nil {
                Section { FoodImage(url: recipe.imageURL, cornerRadius: 0).frame(height: 230).listRowInsets(EdgeInsets()) }
            }
            Section {
                if let summary = recipe.summary { Text(summary) }
                if recipe.isReference {
                    TagChip(text: "REFERENCE", tint: Theme.textDim)
                    Text("Kept to look back at. It can go on a meal plan, and adds no calories or groceries until you fill it in.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        stat("\(recipe.caloriesPerServing)", "cal")
                        stat("\(recipe.proteinPerServing) g", "protein")
                        stat("\(Int(recipe.factsPerServing.carbsGrams.rounded())) g", "carbs")
                        if recipe.activeMinutes != nil { stat("\(recipe.activeMinutesValue)", "min") }
                    }
                    Text("Per portion · makes \(QuantityFormatter.servings(recipe.servings))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if recipe.elapsedMinutes > recipe.activeMinutesValue + 15 {
                    Label("Ready in \(FoodPlanningStore.duration(recipe.elapsedMinutes)), \(recipe.activeMinutesValue) min hands-on.",
                          systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                }
                let missing = recipe.ingredientsWithoutNutrition
                if !missing.isEmpty {
                    Label("Not counted yet: \(missing.joined(separator: ", ")). Tap Edit to match a food.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warn)
                } else if recipe.partialNutrition {
                    Label("Only calories and macros are known.",
                          systemImage: "info.circle").font(.caption2).foregroundStyle(Theme.textDim)
                }
                HStack(spacing: 8) {
                    if recipe.freezes == true { TagChip(text: "FREEZES", tint: Theme.waterTint) }
                    if recipe.packable == true { TagChip(text: "PACKS", tint: Theme.supplementTint) }
                    if recipe.makeFresh { TagChip(text: "MAKE FRESH", tint: Theme.accent) }
                    if recipe.crockPot { TagChip(text: "CROCK POT", tint: Theme.warn) }
                    if recipe.serveRaw != nil, !recipe.isReference { TagChip(text: recipe.serve.label.uppercased(), tint: Theme.textDim) }
                }
            }

            Section {
                Button { planning = true } label: { Label("Add to a meal", systemImage: "calendar.badge.plus") }
                if recipe.hasRecipeDetails {
                    Button { cookedSheet = true } label: { Label("I cooked this", icon: "frying.pan") }
                }
                Button {
                    recipe.inLibrary.toggle()
                    try? context.save()
                } label: {
                    Label(recipe.inLibrary ? "In Saved Meals" : "Save to Saved Meals",
                          icon: recipe.inLibrary ? "bookmark.fill" : "bookmark")
                }
                if recipe.inLibrary {
                    BookRow(chosen: Binding(get: { recipe.books }, set: { recipe.books = $0; try? context.save() }), known: plan.recipeBooks(library))
                }
            }

            if recipe.hasRecipeDetails {
                Section {
                    Stepper("For \(QuantityFormatter.servings(shownPortions)) portions", value: Binding(get: { shownPortions }, set: { portions = $0 }),
                            in: 0.5...48, step: 0.5)
                    ForEach(recipe.ingredients.measured(in: system, from: recipe.notes)) { item in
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
                                    Image(icon: stepsDone.contains(index) ? "checkmark.circle.fill" : "circle")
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
                    Button { fillingIn = recipe.isReference; editing = true } label: { Label("Add recipe details", systemImage: "square.and.pencil") }
                } footer: {
                    Text(recipe.isReference ? "Add its ingredients and it becomes a full recipe, on any plan it's already in too."
                         : "Add what you buy for it to use this for groceries and prep. Until then it logs exactly as saved.")
                }
                if let notes = recipe.notes, !notes.isEmpty { Section("Notes") { Text(notes).font(.footnote) } }
            }

            if let storage = recipe.storageNotes, !storage.isEmpty { Section("Storing it") { Text(storage) } }
            if let pack = recipe.packNotes, !pack.isEmpty { Section("Packing it") { Text(pack) } }

            if !recipe.isReference || recipe.sourceURL != nil {
                Section("Source") {
                    if let link = recipe.sourceURL.flatMap(URL.init(string:)) {
                        Link(recipe.sourceLabel, destination: link)
                    } else {
                        Text(recipe.sourceLabel).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Made it? How was it?") {
                HStack {
                    ForEach(Verdict.allCases) { verdict in
                        Button {
                            if verdict == .notAgain { askingWhy = true } else { rate(verdict) }
                        } label: {
                            VStack(spacing: 4) {
                                Image(icon: verdict.symbol)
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
            Button("Edit") { fillingIn = false; editing = true }.accessibilityIdentifier("recipe.edit")
        }
        .sheet(isPresented: $planning) {
            NavigationStack { AddRecipeToMealSheet(recipe: recipe, plan: plan, profile: profile) }.themedRoot()
        }
        .sheet(isPresented: $editing) {
            RecipeSheet(start: .edit(editable), plan: plan, editing: recipe, onDelete: delete).themedRoot()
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
                        Text("It won't be suggested again. Its ingredients still can be.")
                    }
                }
                .themedForm()
                .keyboardDoneButton()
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
        message = verdict == .notAgain ? "It won't be suggested again." : "Saved. Plans lean toward what you like."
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
            if recipe.isReference {
                Text("A reference has no calories yet, so this meal keeps its full aim.").font(.caption).foregroundStyle(.secondary)
            } else {
                PortionStepper(title: "Your portion", servings: $servings, perServingCalories: recipe.caloriesPerServing)
            }
            if let target = target, !recipe.isReference {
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
