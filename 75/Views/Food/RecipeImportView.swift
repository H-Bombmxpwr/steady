import SwiftUI
import SwiftData
import UIKit

/// "Paste a link" — drop in a recipe web page or video URL and Gemini reads
/// it into its ingredients with full nutrition. Recipes make several
/// servings, so the whole-recipe numbers divide down to however many
/// servings you're actually logging (default one), and every item stays
/// editable before it lands in the day.
struct RecipeImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var mealLabel: String = "Today"
    let onLog: ([FoodLog]) -> Void

    @State private var savedName = ""
    @State private var didSave = false
    /// Kept so correcting the yield after saving updates the stored batch
    /// rather than stranding the wrong number in Add Food.
    @State private var savedMeal: SavedMeal?

    @State private var url = ""
    @State private var importing = false
    @State private var importError: String?

    @State private var title = ""
    @State private var items: [AIFoodEstimator.MealItem] = []
    @State private var recipeServings = 1
    @State private var servingsToLog = 1.0
    @State private var assumed = ""
    @State private var note = ""
    @State private var grounded: Bool?
    @State private var editingItem: AIFoodEstimator.MealItem?

    /// Fraction of the whole recipe being logged.
    private var factor: Double { servingsToLog / Double(max(1, recipeServings)) }

    private func scaled(_ item: AIFoodEstimator.MealItem) -> AIFoodEstimator.MealItem {
        item.scaled(by: factor)
    }

    private var totalCalories: Int { items.reduce(0) { $0 + scaled($1).calories } }
    private var totalProtein: Int { items.reduce(0) { $0 + scaled($1).proteinGrams } }

    /// The whole batch divided by what it makes — what the recipe is worth per
    /// sitting, independent of today's portion.
    private var perServingCalories: Int {
        Int((Double(items.reduce(0) { $0 + $1.calories }) / Double(max(1, recipeServings))).rounded())
    }
    private var perServingProtein: Int {
        Int((Double(items.reduce(0) { $0 + $1.proteinGrams }) / Double(max(1, recipeServings))).rounded())
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                // --- The link
                Section {
                    TextField("https://…", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                    Button {
                        if let s = UIPasteboard.general.string { url = s }
                    } label: {
                        Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                    }
                    .disabled(!UIPasteboard.general.hasStrings)
                } footer: {
                    Text("A recipe website or a YouTube link works best. Short-form video (TikTok, Instagram) is hit-or-miss — if it can't be read, paste the ingredients into Describe Your Meal instead.")
                }

                Section {
                    Button {
                        Task { await runImport() }
                    } label: {
                        HStack {
                            Label(items.isEmpty ? "Read the Recipe" : "Re-read",
                                  systemImage: "link")
                            if importing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || importing)
                    if let importError {
                        Text(importError).font(.footnote).foregroundStyle(.red)
                    }
                }

                if !items.isEmpty {
                    // --- Servings
                    //
                    // Two numbers, and they're different questions. What the
                    // recipe *makes* is a property of the recipe — Gemini
                    // guesses it off the page and is often a serving or two
                    // out, so it's editable. What you're *eating* is today's
                    // portion. Getting the yield right is what makes every
                    // portion after this one correct.
                    Section {
                        Stepper(value: $recipeServings, in: 1...48, step: 1) {
                            HStack {
                                Text("Makes")
                                Spacer()
                                Text("\(recipeServings) serving\(recipeServings == 1 ? "" : "s")")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onChange(of: recipeServings) { _, new in
                            // Never leave the portion above the batch.
                            servingsToLog = min(servingsToLog, Double(max(1, new)))
                            savedMeal?.setServings(Double(max(1, new)))
                        }
                        HStack {
                            Text("Each serving")
                            Spacer()
                            Text("\(perServingCalories) cal · \(perServingProtein) g protein")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.foodTint)
                        }
                        Stepper(value: $servingsToLog,
                                in: 0.5...Double(max(1, recipeServings)), step: 0.5) {
                            HStack {
                                Text("Eating now")
                                Spacer()
                                Text("\(servingsToLog.formatted()) serving\(servingsToLog == 1 ? "" : "s")")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text("Which is")
                            Spacer()
                            Text("\(Int((factor * 100).rounded()))% of the batch")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Servings")
                    } footer: {
                        Text("“Makes” is read off the recipe and is a guess — fix it and every serving below re-divides. The item numbers are for what you're eating now; save the meal and the whole batch is stored with its yield, so next time it's a stepper.")
                    }

                    // --- Keep it
                    Section {
                        HStack {
                            TextField("Name it", text: $savedName)
                                .textInputAutocapitalization(.words)
                            Button {
                                saveAsMeal()
                            } label: {
                                Label(didSave ? "Saved" : "Save",
                                      systemImage: didSave ? "checkmark.circle.fill" : "bookmark.fill")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                            .tint(didSave ? .green : Theme.accent)
                            .disabled(didSave || savedName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } header: {
                        Text("Save as a Meal")
                    } footer: {
                        Text("Stores the whole batch as \(recipeServings) serving\(recipeServings == 1 ? "" : "s"), so next time it's one tap and a servings-or-percentage stepper instead of reading the link again. Saving doesn't log it — that's the button below.")
                    }

                    // --- Items (whole recipe, scaled to servingsToLog)
                    Section {
                        ForEach(items) { item in
                            let s = scaled(item)
                            Button { editingItem = s } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(FoodDensity(rawValue: item.density ?? "")?.color ?? .secondary)
                                        .frame(width: 9, height: 9)
                                        .padding(.top, 5)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).lineLimit(2).foregroundStyle(.primary)
                                        if let a = item.assumed, !a.isEmpty {
                                            Text(a).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("\(s.calories) cal").foregroundStyle(.primary)
                                        Text("\(s.proteinGrams) g protein")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { idx in items.remove(atOffsets: idx) }
                        Button {
                            Haptics.success()
                            onLog(items.map { scaled($0) }.map {
                                FoodLog(name: $0.name,
                                        calories: $0.calories,
                                        proteinGrams: $0.proteinGrams,
                                        grams: $0.grams,
                                        source: "ai",
                                        density: $0.density,
                                        facts: $0.facts)
                            })
                            dismiss()
                        } label: {
                            Text("Log \(items.count) Item\(items.count == 1 ? "" : "s") to \(mealLabel) — \(totalCalories) cal · \(totalProtein)g protein")
                                .bold()
                        }
                    } header: {
                        HStack {
                            Text(title.isEmpty ? "Ingredients" : title)
                            Spacer()
                            if let grounded { GroundingBadge(grounded: grounded) }
                        }
                    } footer: {
                        Text(footerText)
                    }
                }
            }
            .sheet(item: $editingItem) { item in
                MealItemEditSheet(item: item) { edited in
                    // The edit sheet works on the scaled (per-serving) item —
                    // fold the change back up to the whole-recipe baseline so
                    // the servings math stays consistent.
                    if let i = items.firstIndex(where: { $0.id == edited.id }) {
                        items[i] = factor > 0 ? edited.scaled(by: 1 / factor) : edited
                    }
                }
                .themedRoot()
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Recipe from a Link")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                // Prefill a link already sitting on the clipboard.
                if url.isEmpty, let s = UIPasteboard.general.string,
                   s.lowercased().hasPrefix("http") {
                    url = s
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var footerText: String {
        var parts: [String] = []
        if !assumed.isEmpty { parts.append("Assumed: \(assumed)") }
        if !note.isEmpty { parts.append(note) }
        parts.append("Tap an item to edit its numbers · swipe to remove one you're leaving out.")
        return parts.joined(separator: "\n")
    }

    /// Snapshot the WHOLE recipe — not the servings being logged — alongside
    /// its yield. Storing the batch is what makes "I had a third of it" a
    /// stepper later instead of arithmetic.
    private func saveAsMeal() {
        let trimmed = savedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !items.isEmpty else { return }
        let meal = SavedMeal(name: trimmed,
                             servings: Double(max(1, recipeServings)),
                             sourceURL: url.trimmingCharacters(in: .whitespaces),
                             notes: assumed.isEmpty ? nil : assumed)
        for (index, item) in items.enumerated() {
            meal.items.append(SavedMealItem(name: item.name,
                                            orderIndex: index,
                                            calories: item.calories,
                                            proteinGrams: item.proteinGrams,
                                            grams: item.grams,
                                            source: "ai",
                                            density: item.density,
                                            facts: item.facts))
        }
        context.insert(meal)
        try? context.save()
        savedMeal = meal
        didSave = true
        Haptics.success()
    }

    private func runImport() async {
        importing = true
        importError = nil
        defer { importing = false }
        do {
            let recipe = try await AIFoodEstimator.recipeBreakdown(url: url)
            title = recipe.title
            items = recipe.items
            recipeServings = recipe.servings
            servingsToLog = 1
            if savedName.isEmpty { savedName = recipe.title }
            savedMeal = nil
            didSave = false
            assumed = recipe.assumed
            note = recipe.note
            grounded = recipe.grounded
        } catch {
            importError = error.localizedDescription
        }
    }
}
