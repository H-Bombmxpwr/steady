import SwiftData
import SwiftUI

/// What fits a meal on one restaurant's menu. Nothing is looked up until it's
/// asked for, and blood results are never part of the question.
struct LocalMenuView: View {
    let restaurant: Restaurant
    let plan: Plan
    let profile: UserProfile
    var target: MealPickTarget?
    var client: any FoodAIClient = GeminiFoodAI()

    @State private var chosen: MealPickTarget?
    @State private var lookup: RestaurantMenus.Lookup?
    @State private var looking = false
    @State private var error: String?

    var body: some View {
        PanelForm {
            MealTargetSection(plan: plan, profile: profile, fixed: target, chosen: $chosen)
            Section {
                Button { Task { await look() } } label: {
                    HStack {
                        Label(lookup == nil ? "Look up what fits" : "Look for something else", systemImage: "magnifyingglass")
                        if looking { Spacer(); ProgressView() }
                    }
                }
                .disabled(looking || chosen == nil)
                .accessibilityIdentifier("menu.look")
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Searches the web for this menu with Gemini. It's sent the restaurant's name\(restaurant.area.isEmpty ? "" : " and town"), this meal's target and your food preferences. Blood results aren't sent.")
            }
            if let lookup { RestaurantLookupSections(lookup: lookup, plan: plan, target: chosen) }
        }
        .themedForm()
        .navigationTitle(restaurant.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: chosen) { _, _ in lookup = nil; error = nil }
    }

    private func look() async {
        guard let meal = chosen else { return }
        looking = true
        error = nil
        defer { looking = false }
        do {
            let found = try await RestaurantMenus.menu(of: restaurant, brief: meal.slot.brief, restrictions: FoodRestrictions(plan: plan),
                                                       avoid: lookup?.options.map(\.meal.name) ?? [], client: client)
            // The meal was changed while it looked.
            if chosen == meal { lookup = found }
        } catch is CancellationError {
        } catch { if chosen == meal { self.error = error.localizedDescription } }
    }
}

/// `LocalMenuView` on a sheet of its own.
struct LocalMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    let restaurant: Restaurant
    let plan: Plan
    let profile: UserProfile
    var target: MealPickTarget?

    var body: some View {
        NavigationStack {
            LocalMenuView(restaurant: restaurant, plan: plan, profile: profile, target: target)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .themedRoot()
    }
}

/// Something new at a chain: what it is, and on request its numbers and a
/// lighter way to order it.
struct RestaurantItemView: View {
    let item: DiscoverItem
    let plan: Plan
    let profile: UserProfile
    var target: MealPickTarget?
    var client: any FoodAIClient = GeminiFoodAI()

    @State private var chosen: MealPickTarget?
    @State private var lookup: RestaurantMenus.Lookup?
    @State private var looking = false
    @State private var error: String?

    var body: some View {
        PanelForm {
            if item.image != nil {
                Section { FoodImage(url: item.image, cornerRadius: 0).frame(height: 230).listRowInsets(EdgeInsets()) }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if let chain = item.chain { Label("New at \(chain)", icon: "fork.knife").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
                    Text(item.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let date = item.publishedAt { Text(date.formatted(.dateTime.month().day().year())).font(.caption).foregroundStyle(Theme.textDim) }
                }
                if let link = item.link { Link(destination: link) { Label("Read it on \(item.source)", systemImage: "arrow.up.right.square") } }
            }
            MealTargetSection(plan: plan, profile: profile, fixed: target, chosen: $chosen)
            if lookup == nil {
                Section {
                    Button { Task { await look() } } label: {
                        HStack {
                            Label("Look up nutrition and a lighter order", systemImage: "magnifyingglass")
                            if looking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(looking)
                    .accessibilityIdentifier("item.look")
                    if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("Searches the web with Gemini. It's sent this headline, the meal's target and your food preferences. Blood results aren't sent.")
                }
            }
            if let lookup { RestaurantLookupSections(lookup: lookup, plan: plan, target: chosen) }
        }
        .themedForm()
        .navigationTitle(item.chain ?? item.source)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func look() async {
        looking = true
        error = nil
        defer { looking = false }
        do {
            lookup = try await RestaurantMenus.order(for: item, brief: chosen?.slot.brief, restrictions: FoodRestrictions(plan: plan), client: client)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Shared pieces

/// Which meal this is for: the one it was opened from, or one chosen here.
private struct MealTargetSection: View {
    let plan: Plan
    let profile: UserProfile
    let fixed: MealPickTarget?
    @Binding var chosen: MealPickTarget?

    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var meal = Meal.suggested()
    @State private var meals: [Meal] = []

    var body: some View {
        Section {
            if fixed == nil {
                DatePicker("Day", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                Picker("Meal", selection: $meal) { ForEach(meals) { Text($0.label).tag($0) } }
            }
            if let chosen {
                Text("\(fixed == nil ? "That meal" : "\(chosen.label) \(chosen.dayName)") aims for about \(chosen.calories) cal and \(chosen.protein) g protein.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("That meal is skipped on this day. Pick another.").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("For")
        }
        .onAppear {
            guard meals.isEmpty else { return }
            meals = FoodPlanningContextBuilder.scheduledMeals(plan: plan)
            if !meals.contains(meal), let last = meals.last { meal = last }
            pick()
        }
        .onChange(of: date) { _, _ in pick() }
        .onChange(of: meal) { _, _ in pick() }
    }

    private func pick() {
        chosen = fixed ?? FoodPlanningContextBuilder.recommendationSlot(on: date, meal: meal, plan: plan, profile: profile).map(MealPickTarget.init(slot:))
    }
}

/// What a lookup found: each order with where its numbers come from, the
/// pages it was read on, and Google's suggestions.
private struct RestaurantLookupSections: View {
    @Environment(\.modelContext) private var context
    let lookup: RestaurantMenus.Lookup
    let plan: Plan
    let target: MealPickTarget?
    @State private var added: Set<String> = []
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(lookup.options) { option in row(option) }
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
        } footer: {
            Text("Looked up \(lookup.retrievedAt.formatted(date: .omitted, time: .shortened)). Menus, prices and recipes change. Check with the restaurant, especially for allergies.")
        }
        if !lookup.sources.isEmpty || lookup.searchSuggestions != nil {
            Section("Found with Google Search") {
                ForEach(lookup.sources.prefix(5), id: \.uri) { source in
                    if let url = URL(string: source.uri) { Link(source.title, destination: url).font(.footnote).lineLimit(1) }
                }
                if let html = lookup.searchSuggestions { RestaurantSearchSuggestions(html: html) }
            }
        }
    }

    private func row(_ option: RestaurantMenus.Option) -> some View {
        let meal = option.meal
        let key = "\(option.id)|\(target?.id ?? "")"
        return VStack(alignment: .leading, spacing: 6) {
            if option.kind != .fits {
                TagChip(text: option.kind == .asSold ? "AS SOLD" : "LIGHTER ORDER", tint: option.kind == .asSold ? Theme.textDim : Theme.accent)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(meal.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(meal.calories) cal · \(meal.proteinGrams) g").font(.caption).foregroundStyle(.secondary)
            }
            if let order = meal.order, !order.isEmpty {
                Label(order, systemImage: "hand.raised").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !meal.why.isEmpty { Text(meal.why).font(.caption).foregroundStyle(.secondary) }
            Label(meal.publishedNutrition ? "Published numbers" : "Estimated numbers", icon: meal.publishedNutrition ? "checkmark.seal" : "questionmark.circle")
                .font(.caption2).foregroundStyle(Theme.textDim)
            HStack {
                if let link = meal.menuURL.flatMap(URL.init(string:)) {
                    Link(destination: link) { Label("Source", systemImage: "arrow.up.right.square") }.font(.caption)
                }
                Spacer()
                if let target {
                    Button { add(option, to: target, key: key) } label: {
                        Label(added.contains(key) ? "Added" : "Add to \(target.label.lowercased())", systemImage: added.contains(key) ? "checkmark" : "calendar.badge.plus")
                    }
                    .buttonStyle(.bordered).controlSize(.small).tint(Theme.accent)
                    .disabled(added.contains(key))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func add(_ option: RestaurantMenus.Option, to target: MealPickTarget, key: String) {
        do {
            try FoodPlanningStore(context: context, plan: plan)
                .assign(option.choice, date: target.date, meal: target.meal, occurrenceKey: target.occurrenceKey, label: target.label,
                        targetCalories: target.calories, targetProtein: target.protein)
            added = [key]
            error = nil
            Haptics.success()
        } catch { self.error = error.localizedDescription }
    }
}

/// TO WIRE: Google's search suggestions, which its terms want shown with
/// results. Eat out's view for them goes here.
private struct RestaurantSearchSuggestions: View {
    let html: String
    var body: some View { EmptyView() }
}
