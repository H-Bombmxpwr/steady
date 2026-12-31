import SwiftUI

/// From nothing to a reviewed recipe: paste, describe or type it in, then the
/// same editor whichever way it began. The words someone pasted stay put
/// through every failure.
struct RecipeIntakeView: View {
    enum Start {
        /// An existing recipe: a link, a caption or the text itself.
        case paste
        case byHand
        /// A name and maybe a link, with no ingredients.
        case reference
        /// Made up by the AI from a description.
        case create
        /// Something already shared, read straight away.
        case shared(String)
        case edit(RecipeDraft)
    }

    let start: Start
    var importer: RecipeImporter
    var system: FoodUnitSystem = .metric
    var picker: RecipeFoodPicker?
    var books: [String] = []
    var saveTitle = "Save"
    /// Offered while reading and when it fails, where there's a later.
    var onLater: (() -> Void)?
    /// Offered at the end of the form when editing a saved recipe.
    var onDelete: (() -> Void)?
    let onSave: (RecipeDraft) throws -> Void
    let onCancel: () -> Void

    private enum Phase: Equatable { case entry, working, review }
    @State private var phase: Phase
    @State private var mode: RecipeImporter.Mode
    @State private var input: String
    /// A link that opened without its caption, kept while the caption is pasted.
    @State private var keptLink: URL?
    @State private var problem: RecipeImporter.Problem?
    @State private var draft: RecipeDraft
    @State private var original: RecipeDraft
    @State private var notices: [String] = []
    @State private var saveError: String?
    @State private var reading: Task<Void, Never>?
    @State private var confirmDiscard = false
    @FocusState private var typing: Bool
    @ScaledMetric(relativeTo: .body) private var boxHeight: CGFloat = 170
    @Environment(\.openURL) private var openURL

    init(start: Start, importer: RecipeImporter, system: FoodUnitSystem = .metric, picker: RecipeFoodPicker? = nil, books: [String] = [],
         saveTitle: String = "Save", onLater: (() -> Void)? = nil, onDelete: (() -> Void)? = nil, onSave: @escaping (RecipeDraft) throws -> Void, onCancel: @escaping () -> Void) {
        self.start = start
        self.importer = importer
        self.importer.system = system
        self.system = system
        self.picker = picker
        self.books = books
        self.onDelete = onDelete
        self.saveTitle = saveTitle
        self.onLater = onLater
        self.onSave = onSave
        self.onCancel = onCancel
        var phase = Phase.entry, mode = RecipeImporter.Mode.keep, input = "", draft = RecipeDraft()
        switch start {
        case .paste: break
        case .byHand: phase = .review; draft.suggestBook(from: books)
        case .reference: phase = .review; draft.asReference = true
        case .create: mode = .create
        case .shared(let text): phase = .working; input = text
        case .edit(let existing): phase = .review; draft = existing
        }
        _phase = State(initialValue: phase)
        _mode = State(initialValue: mode)
        _input = State(initialValue: input)
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    private var isEditing: Bool { if case .edit = start { true } else { false } }

    private var title: String {
        if isEditing { return draft.isReference ? "Edit reference" : "Edit recipe" }
        switch phase {
        case .review: return draft.isReference ? "New reference" : "New recipe"
        case .entry, .working: return mode == .create ? "Create with AI" : "Import recipe"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if phase == .review {
                    RecipeDraftEditor(draft: $draft, notices: notices, system: system, picker: picker, books: books,
                                      onAddText: draft.sourceText == nil || isEditing ? nil : addText, onDelete: isEditing ? onDelete : nil, error: saveError)
                } else {
                    entry
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel).accessibilityIdentifier("recipe.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    if phase == .review {
                        Button(saveTitle, action: save).bold().accessibilityIdentifier("recipe.save")
                    } else {
                        Button(mode == .create ? "Create" : "Read") { read() }
                            .bold()
                            .disabled(input.isBlank || phase == .working)
                            .accessibilityIdentifier("recipe.read")
                    }
                }
            }
            .confirmationDialog(isEditing ? "Discard your changes?" : "Discard this recipe?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: onCancel)
                if let onLater, !isEditing { Button("Keep it for later", action: onLater) }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(phase == .working || hasWork)
        .task { if case .shared = start, reading == nil, phase == .working { read() } }
        .task(id: draft.isReference ? draft.sourceURL : nil) { await findPhoto() }
        .onDisappear { reading?.cancel() }
    }

    // MARK: Entry

    private var entry: some View {
        ScrollViewReader { scroll in
            PanelForm {
                Section {
                    // A fixed height that scrolls inside. A field that grew with
                    // its text pushed everything under it off the screen.
                    TextEditor(text: $input)
                        .frame(height: min(boxHeight, 320))
                        .scrollContentBackground(.hidden)
                        .focused($typing)
                        .disabled(phase == .working)
                        .overlay(alignment: .topLeading) {
                            if input.isEmpty {
                                Text(placeholder).foregroundStyle(Theme.textDim).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel(placeholder)
                        .accessibilityIdentifier("recipe.input")
                    HStack {
                        PasteButton(payloadType: String.self) { found in
                            guard let text = found.first else { return }
                            Task { @MainActor in input = input.isBlank ? text : input + "\n" + text }
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        Spacer()
                        if input.count > RecipeImporter.longest * 3 / 4 {
                            Text("\(input.count.formatted()) of \(RecipeImporter.longest.formatted())")
                                .font(.caption).monospacedDigit()
                                .foregroundStyle(input.count > RecipeImporter.longest ? Theme.danger : .secondary)
                        }
                        if !input.isEmpty, phase == .entry { Button("Clear") { input = ""; problem = nil }.buttonStyle(.borderless) }
                    }
                } footer: { Text(footer) }

                if let keptLink {
                    Section {
                        Link(destination: keptLink) { Label("Open the post on \(RecipeImporter.siteName(keptLink))", systemImage: "arrow.up.right.square") }
                        if SocialCaption.site(keptLink) == "Instagram", !SharedSettings.isExtension {
                            Button {
                                UIPasteboard.general.string = keptLink.absoluteString
                                if let page = URL(string: "https://ig.snaplytics.io/instagram-caption-copy/") { openURL(page) }
                            } label: { Label("Copy the link and open Snaplytics", systemImage: "doc.on.clipboard") }
                        }
                    } header: {
                        SectionHeader(icon: "link", title: "Getting the caption", tint: Theme.accent)
                    } footer: {
                        if SocialCaption.site(keptLink) == "Instagram", !SharedSettings.isExtension {
                            Text("Snaplytics is a separate website that shows a public post's caption so you can copy it. Paste the link there yourself, then come back.")
                        }
                    }
                }
                status.id("status")
            }
            .themedForm()
            .keyboardDoneButton()
            .onChange(of: phase) { _, new in if new == .working { show("status", scroll) } }
            .onChange(of: problem) { _, new in if new != nil { show("status", scroll) } }
        }
    }

    /// Once the keyboard is out of the way.
    private func show(_ id: String, _ scroll: ScrollViewProxy) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { scroll.scrollTo(id, anchor: .bottom) }
        }
    }

    private var placeholder: String {
        if keptLink != nil { return "Paste the caption here" }
        return mode == .create ? "Describe a dish, or paste a link or notes" : "Paste a link, a caption or the whole recipe"
    }

    private var footer: String {
        if mode == .create { return "The AI writes a recipe from this and guesses whatever's missing. It tells you what it guessed, and you can change all of it before saving." }
        return "The recipe is kept as written. Recipe sites, Instagram, TikTok and YouTube links work, and so does pasted text."
    }

    @ViewBuilder
    private var status: some View {
        if phase == .working {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(mode == .create ? "Writing the recipe…" : "Reading the recipe…")
                    Spacer()
                    Button("Stop") { reading?.cancel(); reading = nil; phase = .entry }.buttonStyle(.borderless).accessibilityIdentifier("recipe.stop")
                }
                .accessibilityIdentifier("recipe.working")
                if let onLater { Button("Save it for later instead", action: onLater).font(.footnote) }
            }
        } else if let problem {
            Section {
                Label(problem.localizedDescription, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.warn)
                    .accessibilityIdentifier("recipe.problem")
                if let onLater { Button { onLater() } label: { Label("Save it for later", systemImage: "tray.and.arrow.down") } }
                Button { byHand() } label: { Label("Fill it in by hand", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("recipe.byHand")
                Button { byHand(); draft.becomeReference() } label: { Label("Save it as a reference", icon: "bookmark") }
                    .accessibilityIdentifier("recipe.asReference")
                if mode == .keep, problem.wantsCaption {
                    Button {
                        mode = .create
                        input = ""
                        self.problem = nil
                        typing = true
                    } label: { Label("Describe it and let AI estimate", systemImage: "sparkles") }
                }
            }
        }
    }

    // MARK: Doing it

    private func read() {
        guard reading == nil else { return }
        typing = false
        Keyboard.dismiss()
        problem = nil
        phase = .working
        let text = input, link = keptLink, mode = mode, importer = importer
        reading = Task {
            defer { reading = nil }
            do {
                let source = try await importer.read(text, keeping: link)
                let result = try await importer.draft(from: source, mode: mode)
                guard !Task.isCancelled else { return }
                var made = result.draft
                made.suggestBook(from: books)
                draft = made
                original = RecipeDraft()
                notices = result.notices
                phase = .review
                Haptics.success()
            } catch {
                guard !Task.isCancelled else { return }
                let failure = error as? RecipeImporter.Problem ?? .linkUnreadable("that site")
                if failure.wantsCaption, let found = RecipeImporter.links(in: text).first {
                    keptLink = found
                    // The link has its own row now; the box is for the caption.
                    if failure != .offline { input = "" }
                }
                problem = failure
                phase = .entry
            }
        }
    }

    private func byHand() {
        var blank = RecipeDraft()
        blank.sourceURL = keptLink?.absoluteString
        blank.sourceName = keptLink.map(RecipeImporter.siteName)
        blank.sourceText = input.isBlank ? nil : input
        blank.suggestBook(from: books)
        draft = blank
        original = blank
        notices = []
        phase = .review
    }

    /// The page's own picture, once its link has stopped changing. Nothing's
    /// said when there isn't one.
    private func findPhoto() async {
        guard draft.isReference, draft.imageURL == nil, draft.sourceURL != nil else { return }
        do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
        var tidy = draft
        tidy.tidyLink()
        let before = draft.sourceURL
        guard let link = tidy.sourceURL.flatMap(URL.init(string:)), link.host?.contains(".") == true,
              let page = try? await importer.fetch(RecipeImporter.secure(link)),
              !Task.isCancelled, draft.isReference, draft.sourceURL == before, draft.imageURL == nil else { return }
        draft.imageURL = RecipePage.image(in: String(decoding: page, as: UTF8.self))
    }

    private func addText() {
        input = draft.sourceText ?? ""
        keptLink = draft.sourceURL.flatMap(URL.init(string:))
        problem = nil
        phase = .entry
        typing = true
    }

    private var hasWork: Bool { phase == .review ? draft != original && !draft.isEmpty : !input.isBlank && onLater == nil }

    private func cancel() {
        Keyboard.dismiss()
        if phase == .review, hasWork { confirmDiscard = true } else { onCancel() }
    }

    private func save() {
        // Leaving a number field is what commits it, so that has to finish
        // before the draft is read.
        Keyboard.dismiss()
        Task { @MainActor in
            if draft.isReference { draft.tidyLink(); if draft.sourceURL != nil { draft.suggestBook(from: books) } }
            if let missing = draft.problem { saveError = missing; return }
            do {
                try onSave(draft)
                saveError = nil
                Haptics.success()
            } catch {
                saveError = "That couldn't be saved: \(error.localizedDescription) Nothing was lost, so you can try again."
            }
        }
    }
}
