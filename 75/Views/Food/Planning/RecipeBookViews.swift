import SwiftData
import SwiftUI

extension Plan {
    /// Every book there is: the ones made, in order, then any only a recipe
    /// mentions (saved in the share sheet, or restored from a backup).
    func recipeBooks(_ meals: [SavedMeal]) -> [String] {
        RecipeBooks.all(listed: foodPlanning.recipeBooks, used: meals.filter(\.inLibrary).flatMap(\.books))
    }

    /// Lists books only a recipe mentions, so one stays when it's emptied.
    func keepBooks(_ books: [String]) {
        guard foodPlanning.recipeBooks != books else { return }
        updateFoodPlanning { $0.recipeBooks = books }
        try? modelContext?.save()
    }

    func addBook(_ raw: String, meals: [SavedMeal]) {
        let name = RecipeBooks.tidy(raw)
        let have = recipeBooks(meals)
        guard !name.isEmpty, !have.contains(where: { RecipeBooks.same($0, name) }) else { return }
        updateFoodPlanning { $0.recipeBooks = have + [name] }
        try? modelContext?.save()
    }

    /// Renaming to a name that's taken puts the two together.
    func renameBook(_ old: String, to raw: String, meals: [SavedMeal]) {
        let name = RecipeBooks.tidy(raw)
        guard !name.isEmpty, name != old else { return }
        let have = recipeBooks(meals)
        let target = have.first { RecipeBooks.same($0, name) && !RecipeBooks.same($0, old) } ?? name
        for meal in meals where meal.isIn(old) {
            meal.books = RecipeBooks.all(listed: meal.books.map { RecipeBooks.same($0, old) ? target : $0 }, used: [])
        }
        updateFoodPlanning { $0.recipeBooks = RecipeBooks.all(listed: have.map { RecipeBooks.same($0, old) ? target : $0 }, used: []) }
        try? modelContext?.save()
    }

    /// The recipes stay.
    func deleteBook(_ name: String, meals: [SavedMeal]) {
        for meal in meals where meal.isIn(name) { meal.books.removeAll { RecipeBooks.same($0, name) } }
        updateFoodPlanning { $0.recipeBooks.removeAll { RecipeBooks.same($0, name) } }
        try? modelContext?.save()
    }
}

extension SavedMeal {
    func isIn(_ book: String) -> Bool { books.contains { RecipeBooks.same($0, book) } }

    /// Found by its own name, or by a book it's in.
    func matches(search: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || name.localizedStandardContains(q) || books.contains { $0.localizedStandardContains(q) }
    }
}

/// A cookbook standing on the shelf: a cloth cover with a spine and page
/// edges, its newest picture set into the front, and its name printed below.
struct BookCover: View {
    let name: String
    let meals: [SavedMeal]
    static let size = CGSize(width: 118, height: 164)

    /// Cloth and the ink printed on it. A book keeps its color for as long as
    /// it keeps its name.
    private static let cloths: [(cloth: UInt32, ink: UInt32)] = [
        (0x7A2E2B, 0xF3E3C8), (0x23483F, 0xEBDDB9), (0x2B3F63, 0xE9E2D0), (0xB5652A, 0xFFF1DC),
        (0x55395F, 0xEFDDE6), (0x6B6A35, 0xF6F0D2), (0x26525E, 0xE4EFE9), (0x8A4152, 0xFBE6DF)
    ]

    /// Not `hashValue`, which is different on every launch.
    static func cloth(for name: String) -> Int {
        let sum = RecipeBooks.tidy(name).lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        return Int(sum % UInt32(cloths.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            book
            Text("\(meals.count) recipe\(meals.count == 1 ? "" : "s")").font(.caption).foregroundStyle(Theme.textDim)
        }
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(meals.count) recipe\(meals.count == 1 ? "" : "s")")
    }

    private var book: some View {
        let look = Self.cloths[Self.cloth(for: name)]
        let ink = Color(hex: look.ink)
        let corners = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6, topTrailingRadius: 6, style: .continuous)
        return ZStack(alignment: .topLeading) {
            // The pages, seen past the edge of the cover.
            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                .fill(Color(hex: 0xEDE6D6))
                .overlay {
                    HStack(spacing: 1.2) {
                        Spacer()
                        ForEach(0..<3, id: \.self) { _ in Rectangle().fill(.black.opacity(0.16)).frame(width: 0.6) }
                    }
                }
                .padding(.vertical, 3)
                .padding(.leading, 20)
            corners.fill(Color(hex: look.cloth))
                .overlay {
                    // Light falls from the left; the crease is where it opens.
                    LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .white.opacity(0.10), location: 0.045),
                                           .init(color: .black.opacity(0.26), location: 0.095), .init(color: .white.opacity(0.07), location: 0.125),
                                           .init(color: .clear, location: 0.3), .init(color: .black.opacity(0.10), location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .clipShape(corners)
                }
                .overlay(alignment: .top) { front(ink) }
                .padding(.trailing, 5)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .shadow(color: .black.opacity(0.35), radius: 5, x: 2, y: 4)
    }

    private func front(_ ink: Color) -> some View {
        VStack(spacing: 0) {
            Group {
                if let url = meals.first(where: { $0.imageURL != nil })?.imageURL {
                    FoodImage(url: url, cornerRadius: 2)
                } else {
                    Image(icon: "fork.knife").font(.system(size: 30)).foregroundStyle(ink.opacity(0.85))
                }
            }
            .frame(width: 80, height: 80)
            .overlay(Rectangle().strokeBorder(ink.opacity(0.55), lineWidth: 1).padding(-4))
            .padding(.top, 16)
            Text(name)
                .font(.system(size: 14, weight: .semibold, design: .serif))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .frame(maxHeight: .infinity)
        }
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .padding(.bottom, 6)
    }
}

/// Where a recipe goes: shown after saving one, and for moving one.
struct BookSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let recipe: SavedMeal
    let plan: Plan
    /// Just saved, so a book is offered already ticked.
    var suggested: String?
    @Query private var meals: [SavedMeal]
    @State private var chosen: [String]

    init(recipe: SavedMeal, plan: Plan, suggested: String? = nil) {
        self.recipe = recipe
        self.plan = plan
        self.suggested = suggested
        _chosen = State(initialValue: recipe.books.isEmpty ? suggested.map { [$0] } ?? [] : recipe.books)
    }

    var body: some View {
        NavigationStack {
            PanelForm { BookChecklist(chosen: $chosen, known: plan.recipeBooks(meals)) }
                .themedForm()
                .keyboardDoneButton()
                .navigationTitle(suggested == nil ? "Books" : "Save in a book")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(suggested == nil ? "Cancel" : "No book") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            recipe.books = chosen
                            try? context.save()
                            Haptics.success()
                            dismiss()
                        }
                        .bold()
                        .accessibilityIdentifier("book.done")
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One book, opened.
struct RecipeBookView<Row: View>: View {
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    let row: (SavedMeal) -> Row
    @State private var name: String
    @State private var search = ""
    @State private var adding = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var saved: [SavedMeal]

    init(name: String, plan: Plan, @ViewBuilder row: @escaping (SavedMeal) -> Row) {
        _name = State(initialValue: name)
        self.plan = plan
        self.row = row
    }

    private var library: [SavedMeal] { saved.filter(\.inLibrary) }

    var body: some View {
        let inside = library.filter { $0.isIn(name) }
        let found = inside.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
        PanelList {
            Section {
                if inside.isEmpty { Text("Nothing in this book yet.").foregroundStyle(.secondary) }
                else if found.isEmpty { Text("No matches in this book.").foregroundStyle(.secondary) }
                ForEach(found) { meal in
                    row(meal)
                        .swipeActions {
                            Button("Take out") {
                                meal.books.removeAll { RecipeBooks.same($0, name) }
                                try? meal.modelContext?.save()
                            }
                            .tint(Theme.warn)
                        }
                }
                Button { adding = true } label: { Label("Add recipes", systemImage: "plus") }
                    .accessibilityIdentifier("book.addRecipes")
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search \(name)")
        .scrollContentBackground(.hidden)
        .brandBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button { newName = name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete book", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Book options")
                .accessibilityIdentifier("book.options")
        }
        .alert("Rename book", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let tidy = RecipeBooks.tidy(newName)
                guard !tidy.isEmpty else { return }
                plan.renameBook(name, to: tidy, meals: saved)
                name = tidy
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete book", role: .destructive) {
                plan.deleteBook(name, meals: saved)
                dismiss()
            }
        } message: { Text("The recipes in it stay in your library.") }
        .sheet(isPresented: $adding) { FillBookSheet(name: name, library: library).themedRoot() }
    }
}

/// Put several saved recipes in a book, or take them out, at once.
private struct FillBookSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let name: String
    let library: [SavedMeal]
    @State private var search = ""
    @State private var ticked: Set<PersistentIdentifier>

    init(name: String, library: [SavedMeal]) {
        self.name = name
        self.library = library
        _ticked = State(initialValue: Set(library.filter { $0.isIn(name) }.map(\.persistentModelID)))
    }

    var body: some View {
        NavigationStack {
            PanelList {
                Section {
                    if library.isEmpty { Text("No saved recipes yet.").foregroundStyle(.secondary) }
                    ForEach(library.filter { $0.matches(search: search) }) { meal in
                        let isOn = ticked.contains(meal.persistentModelID)
                        Button {
                            if isOn { ticked.remove(meal.persistentModelID) } else { ticked.insert(meal.persistentModelID) }
                        } label: {
                            HStack(spacing: 12) {
                                FoodImage(url: meal.imageURL).frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(meal.name).foregroundStyle(Color.primary).lineLimit(2)
                                    if !meal.books.isEmpty { Text(meal.books.joined(separator: ", ")).font(.caption).foregroundStyle(Color.secondary) }
                                }
                                Spacer()
                                Image(icon: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Theme.accent : Theme.textDim)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .scrollContentBackground(.hidden)
            .brandBackground()
            .navigationTitle("Add to \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        for meal in library {
                            let wants = ticked.contains(meal.persistentModelID)
                            if wants, !meal.isIn(name) { meal.books.append(name) }
                            if !wants, meal.isIn(name) { meal.books.removeAll { RecipeBooks.same($0, name) } }
                        }
                        try? context.save()
                        Haptics.success()
                        dismiss()
                    }
                    .bold()
                    .accessibilityIdentifier("book.fill.done")
                }
            }
        }
    }
}
