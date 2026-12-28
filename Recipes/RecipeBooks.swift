import SwiftUI

/// Books are names. A recipe lists the ones it's in, so it can be in several,
/// and the share sheet and backups can carry them without the database.
enum RecipeBooks {
    static func tidy(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
    }

    static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// The names in `listed`, then any a recipe uses that aren't in it.
    static func all(listed: [String], used: [String]) -> [String] {
        (listed + used.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }).reduce(into: []) { out, name in
            if !name.isBlank, !out.contains(where: { same($0, name) }) { out.append(name) }
        }
    }

    /// Where a recipe would go, by where it came from. Nil when nothing says.
    static func suggestion(origin: SavedMeal.Origin?, link: String?) -> String? {
        if let url = link.flatMap(URL.init(string:)), let host = url.host?.lowercased() {
            if let site = SocialCaption.site(url) { return site }
            return host.hasSuffix("youtube.com") || host == "youtu.be" ? "YouTube" : "Web recipes"
        }
        switch origin {
        case .manual: return "Homemade"
        case .ai: return "Created with AI"
        default: return nil
        }
    }
}

extension RecipeDraft {
    var suggestedBook: String? { RecipeBooks.suggestion(origin: origin, link: sourceURL) }

    /// Start a new recipe in the book it looks like it belongs in.
    mutating func suggestBook(from books: [String]) {
        guard bookNames == nil, let name = suggestedBook else { return }
        bookNames = [books.first { RecipeBooks.same($0, name) } ?? name]
    }
}

/// Which books a recipe is in: a checklist, and a field for a new one.
struct BookChecklist: View {
    @Binding var chosen: [String]
    let known: [String]
    @State private var new = ""
    /// Everything seen here, so unticking a new book doesn't lose its row.
    @State private var seen: [String] = []

    private var names: [String] { RecipeBooks.all(listed: known + seen, used: chosen) }

    var body: some View {
        Section {
            ForEach(names, id: \.self) { name in
                let isOn = chosen.contains { RecipeBooks.same($0, name) }
                Button { toggle(name, isOn) } label: {
                    HStack {
                        Label(name, systemImage: "book.closed.fill").foregroundStyle(Color.primary)
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Theme.accent : Theme.textDim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("book.\(name)")
            }
            HStack {
                TextField("New book", text: $new)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("book.new")
                Button("Add", action: add).buttonStyle(.borderless).disabled(new.isBlank).accessibilityIdentifier("book.add")
            }
        }
        .onAppear { seen = RecipeBooks.all(listed: seen, used: chosen) }
    }

    private func toggle(_ name: String, _ isOn: Bool) {
        Haptics.tap()
        seen = RecipeBooks.all(listed: seen, used: [name])
        if isOn { chosen.removeAll { RecipeBooks.same($0, name) } } else { chosen.append(name) }
    }

    private func add() {
        let name = RecipeBooks.tidy(new)
        new = ""
        guard !name.isEmpty else { return }
        let have = names.first { RecipeBooks.same($0, name) } ?? name
        if !chosen.contains(where: { RecipeBooks.same($0, have) }) { toggle(have, false) }
    }
}

/// "Books — Instagram, Dinner", opening the checklist.
struct BookRow: View {
    @Binding var chosen: [String]
    let known: [String]

    var body: some View {
        NavigationLink {
            PanelForm { BookChecklist(chosen: $chosen, known: known) }
                .themedForm()
                .keyboardDoneButton()
                .navigationTitle("Books")
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack {
                Label("Books", systemImage: "books.vertical.fill")
                Spacer()
                Text(chosen.isEmpty ? "None" : chosen.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityIdentifier("recipe.books")
    }
}
