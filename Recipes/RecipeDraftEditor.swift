import SwiftUI

/// Food search, opened to find a food for a recipe. The app provides it; the
/// share sheet does without.
struct RecipeFoodPicker {
    struct Request: Identifiable {
        let id = UUID()
        /// The ingredient being matched, or nil to add new ones.
        var ingredient: UUID?
        var name = ""
    }
    let view: (Request, @escaping ([FoodLog]) -> Void) -> AnyView
}

/// Every recipe, however it started, is finished here: a name, how many it
/// makes, foods and amounts, steps, and what a serving is worth.
struct RecipeDraftEditor: View {
    @Binding var draft: RecipeDraft
    var notices: [String] = []
    var system: FoodUnitSystem = .metric
    var picker: RecipeFoodPicker?
    var books: [String] = []
    /// Goes back to the text it was read from, to add to it and read it again.
    var onAddText: (() -> Void)?
    var onDelete: (() -> Void)?
    var error: String?

    enum Field: Hashable { case name, ingredient(UUID), amount(UUID), step(UUID), number(Int) }
    @FocusState private var focus: Field?
    @State private var picking: RecipeFoodPicker.Request?
    @State private var typingNumbers = false
    @State private var reveal: UUID?
    /// Kept once an amount is touched, so the unit doesn't change under it.
    @State private var measures: [UUID: KitchenMeasure] = [:]
    @State private var confirmDelete = false

    var body: some View {
        ScrollViewReader { scroll in
            PanelForm {
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) }.id("error") }
                noticeSection
                if draft.isReference {
                    referenceBasics
                    sourceSection
                    fillInSection
                } else {
                    let offered = error != nil || !notices.isEmpty
                    if offered { referenceOffer }
                    basics
                    ingredientSection
                    if !offered { referenceOffer }
                    nutritionSection
                    stepSection
                    detailSection
                    sourceSection
                }
                if onDelete != nil {
                    Section {
                        Button(role: .destructive) { leaveField(); confirmDelete = true } label: {
                            Label("Delete recipe", systemImage: "trash").foregroundStyle(Theme.danger)
                        }
                        .accessibilityIdentifier("recipe.delete")
                    }
                }
            }
            .confirmationDialog("Delete \(draft.trimmedName.isEmpty ? "this recipe" : draft.trimmedName)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete recipe", role: .destructive) { onDelete?() }
            } message: { Text("Food you've logged from it stays in your log.") }
            .themedForm()
            .keyboardDoneButton()
            .onChange(of: reveal) { _, id in
                guard let id else { return }
                // After the keyboard or the sheet has finished moving.
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    withAnimation { scroll.scrollTo(id, anchor: .center) }
                    reveal = nil
                }
            }
            .onChange(of: error) { _, new in if new != nil { withAnimation { scroll.scrollTo("error", anchor: .top) } } }
        }
        .sheet(item: $picking) { request in
            picker?.view(request) { foods in take(foods, for: request) }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var noticeSection: some View {
        if !notices.isEmpty || !draft.assumptions.isEmpty {
            Section {
                ForEach(notices, id: \.self) { Label($0, systemImage: "info.circle").font(.footnote) }
                if !draft.assumptions.isEmpty {
                    DisclosureGroup("\(draft.assumptions.count) thing\(draft.assumptions.count == 1 ? "" : "s") guessed") {
                        ForEach(draft.assumptions, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .font(.footnote)
                }
            } header: {
                SectionHeader(icon: "eye.fill", title: "Check before saving", tint: Theme.warn)
            }
        }
    }

    // MARK: Just a reference

    /// A recipe doesn't have to be readable to be worth keeping.
    @ViewBuilder
    private var referenceOffer: some View {
        if !draft.hasIngredients {
            Section {
                Button {
                    leaveField()
                    withAnimation { draft.becomeReference() }
                } label: { Label("Save it as a reference instead", icon: "bookmark") }
                    .accessibilityIdentifier("recipe.asReference")
            } footer: {
                Text("For a recipe without its ingredients. Steady keeps the name, link, photo, and text, and you can put it on a meal plan. It adds no calories or groceries until you fill it in.")
            }
        }
    }

    private var referenceBasics: some View {
        Section {
            TextField("Name", text: $draft.name)
                .font(.headline)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .accessibilityIdentifier("recipe.name")
            TextField("Link (optional)", text: Binding(get: { draft.sourceURL ?? "" }, set: {
                guard $0 != draft.sourceURL ?? "" else { return }
                draft.sourceURL = $0.isEmpty ? nil : $0
                draft.sourceName = nil
                draft.imageURL = nil
            }))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("reference.link")
            TextField("Notes (optional)", text: $draft.summary, axis: .vertical)
                .lineLimit(2...10)
                .accessibilityIdentifier("reference.notes")
            BookRow(chosen: $draft.books, known: books)
            if let image = draft.imageURL.flatMap(URL.init(string:)) {
                AsyncImage(url: image) { $0.resizable().scaledToFill() } placeholder: { Theme.surface2 }
                    .frame(height: 150).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
        } footer: {
            Text("Only a name is needed. A reference can go on a meal plan, and adds no calories or groceries.")
        }
    }

    private var fillInSection: some View {
        Section {
            Button { leaveField(); withAnimation { draft.asReference = false } } label: {
                Label("Add ingredients and steps", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("reference.fillIn")
        } footer: { Text("That makes it a full recipe.") }
    }

    private var basics: some View {
        Section {
            TextField("Recipe name", text: $draft.name)
                .font(.headline)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .accessibilityIdentifier("recipe.name")
            Stepper(value: $draft.servings, in: 1...48, step: 1) {
                HStack {
                    Text("Makes")
                    Spacer()
                    Text("\(draft.servings.formatted()) serving\(draft.servings == 1 ? "" : "s")").foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("recipe.servings")
            BookRow(chosen: $draft.books, known: books)
        } footer: {
            Text("Changing what it makes changes each serving. The batch stays the same.")
        }
    }

    private var ingredientSection: some View {
        Section {
            ForEach($draft.ingredients) { $item in
                row($item).id(item.id)
            }
            .onDelete { draft.ingredients.remove(atOffsets: $0); draft.ingredientsChanged() }
            .onMove { draft.ingredients.move(fromOffsets: $0, toOffset: $1) }
            if picker != nil {
                Button { leaveField(); picking = .init() } label: { Label("Add food", systemImage: "magnifyingglass") }
                    .accessibilityIdentifier("recipe.addFood")
            }
            Button {
                let new = RecipeIngredient(name: "", quantity: nil, unit: system == .us ? .milliliters : .grams)
                draft.ingredients.append(new)
                reveal = new.id
                focus = .ingredient(new.id)
            } label: { Label("Type an ingredient", systemImage: "square.and.pencil") }
                .accessibilityIdentifier("recipe.typeIngredient")
        } header: {
            SectionHeader(icon: "basket.fill", title: "Ingredients", tint: Theme.foodTint)
        } footer: {
            Text(picker == nil
                 ? "Amounts are for the whole recipe. After saving, you can match foods from food search in Steady."
                 : "Amounts are for the whole recipe. Hold and drag to reorder. Nothing here is added to your day.")
        }
    }

    private func row(_ item: Binding<RecipeIngredient>) -> some View {
        let value = item.wrappedValue
        let measure = measure(value)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Ingredient", text: item.name)
                    .submitLabel(.done)
                    .focused($focus, equals: .ingredient(value.id))
                Menu {
                    if picker != nil {
                        Button(value.food == nil ? "Match a food" : "Choose a different food", systemImage: "magnifyingglass") { match(value) }
                    }
                    if value.food != nil {
                        Button("Clear its nutrition", systemImage: "xmark.circle") {
                            item.wrappedValue.food = nil
                            draft.ingredientsChanged()
                        }
                    }
                    Picker("Aisle", selection: item.category) { ForEach(GroceryCategory.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.menu)
                    Button("Move up", systemImage: "arrow.up") { move(value.id, by: -1) }
                    Button("Move down", systemImage: "arrow.down") { move(value.id, by: 1) }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        draft.ingredients.removeAll { $0.id == value.id }
                        draft.ingredientsChanged()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.textDim).frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("Options for \(value.name.isBlank ? "ingredient" : value.name)")
            }
            HStack(spacing: 8) {
                TextField("Amount", value: Binding(get: { value.quantity.map(measure.shown) }, set: {
                    // What's shown is rounded, so leaving the field alone
                    // mustn't write it back.
                    guard item.wrappedValue.quantity.map(measure.shown) != $0 else { return }
                    measures[value.id] = measure
                    item.wrappedValue.quantity = $0.map { $0 * measure.factor }
                    draft.ingredientsChanged()
                }), format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                    .frame(maxWidth: 72)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface2))
                    .focused($focus, equals: .amount(value.id))
                    .accessibilityLabel("Amount of \(value.name.isBlank ? "ingredient" : value.name)")
                    .accessibilityIdentifier("recipe.amount")
                if value.food == nil || value.unit != .count {
                    // With a food behind it, its numbers are for a weight or
                    // for a volume, so only the same kind is offered, and the
                    // amount stays what it was. Without one, the number stays.
                    Picker("Unit", selection: Binding(get: { measure }, set: { new in
                        measures[value.id] = new
                        guard value.food == nil else { return }
                        item.wrappedValue.quantity = value.quantity.map { measure.shown($0) * new.factor }
                        item.wrappedValue.unit = new.base
                    })) {
                        ForEach(KitchenMeasure.choices(in: system).filter { value.food == nil || $0.base == value.unit }) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("recipe.unit")
                } else {
                    Text(value.note?.hasPrefix("serving") == true ? "serving\(value.quantity == 1 ? "" : "s")" : "count").foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let n = value.nutrition {
                    Text("\(Int(n.calories.rounded())) cal").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                } else if picker != nil, !value.name.isBlank {
                    Button("Match a food") { match(value) }.font(.caption.weight(.semibold))
                } else if !value.name.isBlank {
                    Text("no nutrition").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            if let hint = hint(value) { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }

    private func measure(_ item: RecipeIngredient) -> KitchenMeasure {
        if let kept = measures[item.id], kept.base == item.unit { return kept }
        return .natural(item.quantity, item.unit, in: system)
    }

    /// "diced"
    private func hint(_ item: RecipeIngredient) -> String? {
        item.note.flatMap { $0 == "serving" || $0.isBlank ? nil : $0 }
    }

    private var nutritionSection: some View {
        Section {
            HStack {
                stat(draft.perServing.calories, "cal", "calories", unit: "")
                stat(draft.perServing.protein, "protein", "protein", unit: " g")
                stat(draft.perServing.facts.carbsGrams, "carbs", "carbs", unit: " g")
                stat(draft.perServing.facts.fatGrams, "fat", "fat", unit: " g")
            }
            Text(basis).font(.footnote).foregroundStyle(draft.usesIngredients && !draft.unknown.isEmpty ? Theme.warn : .secondary)
                .accessibilityIdentifier("recipe.basis")
            if !draft.usesIngredients, draft.canUseIngredients {
                Button("Use the ingredients' total: \(Int((draft.ingredientTotal.calories / max(1, draft.servings)).rounded())) cal a serving") {
                    draft.useIngredients()
                }
                .font(.footnote)
            }
            Toggle("Type the numbers myself", isOn: $typingNumbers.animation())
                .onChange(of: typingNumbers) { _, on in
                    if !on, draft.statedBy == .person, draft.canUseIngredients { draft.useIngredients() }
                }
            if typingNumbers {
                number("Calories", 0, \.calories)
                number("Protein (g)", 1, \.protein)
                number("Carbs (g)", 2, \.facts.carbsGrams)
                number("Fat (g)", 3, \.facts.fatGrams)
            }
        } header: {
            SectionHeader(icon: "chart.bar.fill", title: "One serving", tint: Theme.accent)
        }
    }

    private func stat(_ value: Double, _ label: String, _ id: String, unit: String) -> some View {
        VStack {
            Text(draft.hasNutrition ? "\(Int(value.rounded()))\(unit)" : "–").font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recipe.per.\(id)")
    }

    private func number(_ label: String, _ index: Int, _ path: WritableKeyPath<MeasuredNutrition, Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", value: Binding(get: { (draft.perServing[keyPath: path] * 10).rounded() / 10 }, set: { new in
                var one = draft.perServing
                guard abs(one[keyPath: path] - new) >= 0.05 else { return }
                one[keyPath: path] = new
                draft.setPerServing(calories: one.calories, protein: one.protein, carbs: one.facts.carbsGrams, fat: one.facts.fatGrams)
            }), format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .focused($focus, equals: .number(index))
        }
    }

    /// Where the numbers come from, and what's missing from them.
    private var basis: String {
        let missing = draft.unknown
        if draft.usesIngredients {
            if draft.ingredients.isEmpty { return "Adds up as you add foods." }
            guard !missing.isEmpty else { return "Added up from the ingredients." }
            let names = missing.prefix(3).map(\.name).joined(separator: ", ")
            return "Not complete. No nutrition yet for \(names)\(missing.count > 3 ? " and \(missing.count - 3) more" : "")."
        }
        var text: String
        switch draft.statedBy {
        case .recipe: text = "Stated by the recipe itself."
        case .estimate: text = "An estimate."
        case .person: text = "Typed in by you."
        case .saved: text = "Saved with the recipe."
        }
        if draft.statedIsOld {
            text += " You've changed the ingredients since."
            if !missing.isEmpty { text += " Match a food to the other \(missing.count) and it's added up again." }
        }
        return text
    }

    private var stepSection: some View {
        Section {
            ForEach($draft.steps) { $step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\((draft.steps.firstIndex { $0.id == step.id } ?? 0) + 1).").foregroundStyle(.secondary).monospacedDigit()
                    TextField("What to do", text: $step.text, axis: .vertical)
                        .lineLimit(1...8)
                        .focused($focus, equals: .step(step.id))
                }
                .id(step.id)
            }
            .onDelete { draft.steps.remove(atOffsets: $0) }
            .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
            Button {
                let new = RecipeDraft.Step(text: "")
                draft.steps.append(new)
                reveal = new.id
                focus = .step(new.id)
            } label: { Label("Add a step", systemImage: "plus") }
                .accessibilityIdentifier("recipe.addStep")
        } header: {
            SectionHeader(icon: "list.number", title: "Steps (optional)", tint: Theme.foodTint)
        }
    }

    private var detailSection: some View {
        Section {
            DisclosureGroup("Time and storage") {
                Stepper("Hands-on: \(draft.activeMinutes ?? 30) min", value: Binding(get: { draft.activeMinutes ?? 30 }, set: { draft.activeMinutes = $0 }),
                        in: 0...240, step: 5)
                Toggle("Freezes well", isOn: Binding(get: { draft.freezes ?? false }, set: { draft.freezes = $0 }))
                Toggle("Packs well for work", isOn: Binding(get: { draft.packable ?? true }, set: { draft.packable = $0 }))
                Toggle("Make fresh, no prep session", isOn: $draft.makeFresh)
            }
        }
    }

    @ViewBuilder
    private var sourceSection: some View {
        if draft.sourceURL != nil || !(draft.sourceText ?? "").isBlank {
            Section {
                if let link = draft.sourceURL.flatMap(URL.init(string:)) {
                    Link(draft.sourceName ?? link.host ?? "Original", destination: link)
                }
                if let text = draft.sourceText, !text.isBlank {
                    DisclosureGroup("Original text") { Text(text).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                if let onAddText {
                    Button { leaveField(); onAddText() } label: { Label("Add more text", systemImage: "text.badge.plus") }
                        .accessibilityIdentifier("recipe.addText")
                }
            } header: {
                SectionHeader(icon: "link", title: "Source", tint: Theme.textDim)
            } footer: {
                if onAddText != nil { Text("For a pinned comment, or a part of the caption that's missing. It's read again with what you add.") }
            }
        }
    }

    // MARK: Actions

    private func leaveField() {
        focus = nil
        Keyboard.dismiss()
    }

    private func match(_ item: RecipeIngredient) {
        leaveField()
        picking = .init(ingredient: item.id, name: item.name)
    }

    private func take(_ foods: [FoodLog], for request: RecipeFoodPicker.Request) {
        guard let first = foods.first else { return }
        if let id = request.ingredient {
            draft.match(id, with: first)
            if foods.count > 1 { draft.add(Array(foods.dropFirst())) }
            reveal = id
            picking = nil
        } else {
            draft.add(foods)
            reveal = draft.ingredients.last?.id
        }
    }

    private func move(_ id: UUID, by step: Int) {
        guard let i = draft.ingredients.firstIndex(where: { $0.id == id }), draft.ingredients.indices.contains(i + step) else { return }
        withAnimation { draft.ingredients.swapAt(i, i + step) }
    }
}
