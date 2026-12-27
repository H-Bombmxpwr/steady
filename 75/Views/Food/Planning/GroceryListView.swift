import SwiftUI
import SwiftData

/// One shopping list for everything planned that still has to be made or
/// bought. Works with no stores, no prices, no location and no AI: it's a
/// categorized checklist first, with store routing, aisle notes and price
/// estimates as optional detail.
struct GroceryListView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan

    enum Tab: String, CaseIterable, Identifiable {
        case needed = "To buy", have = "Have", bought = "Bought"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .needed
    @State private var editing: GroceryLine?
    @State private var adding = false
    @State private var pricing = false
    @State private var error: String?
    @State private var liveShopping = ShoppingPublisher.isLiveShopping
    @State private var revision = 0

    // Observed so the list refreshes when the plan behind it changes.
    @Query private var assignments: [MealAssignment]
    @Query private var sessions: [PrepSession]
    @Query private var purchases: [GroceryPurchase]
    @Query private var extras: [GroceryExtra]

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }
    private var prefs: FoodPlanningPreferences { plan.foodPlanning }
    private var system: FoodUnitSystem { prefs.unitSystem }

    var body: some View {
        let _ = (assignments.count, sessions.count, purchases.count, extras.count, revision)
        let lines = store.groceryLines()
        let trip = store.trip(lines: lines)
        let today = Calendar.current.startOfDay(for: Date())
        let boughtRecently = lines.filter { line in
            line.hasPurchases && store.activePurchases().contains { $0.key == line.key && !$0.isUse && $0.date >= Calendar.current.date(byAdding: .day, value: -7, to: today)! }
        }
        PanelList {
            summary(lines: lines, trip: trip)
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            surplusSection(lines)

            switch tab {
            case .needed: neededSections(trip)
            case .have: haveSection(lines.filter { $0.haveAll || !$0.pantry.isEmpty })
            case .bought: boughtSection(boughtRecently)
            }
            if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
        }
        .scrollContentBackground(.hidden)
        .brandBackground()
        .navigationTitle("Groceries")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItemGroup(placement: .topBarLeading) {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add an item")
                ShareLink(item: GroceryPlanner.shareText(trip: trip, system: system)) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share the list")
            }
        }
        .sheet(item: $editing) { line in
            GroceryLineSheet(line: line, plan: plan) { revision += 1 }.themedRoot()
        }
        .sheet(isPresented: $adding) { AddGroceryExtraSheet(plan: plan).themedRoot() }
        .onAppear {
            ShoppingPublisher.applyWidgetCommands(store: store)
            revision += 1
        }
    }

    // MARK: Summary

    private func summary(lines: [GroceryLine], trip: TripPlan) -> some View {
        let toBuy = lines.filter { !$0.isCovered }
        let code = Money.localCode
        return Section {
            HStack(alignment: .firstTextBaseline) {
                Text(toBuy.isEmpty ? "All set" : "\(toBuy.count) to buy").font(.title3.bold())
                Spacer()
                if !trip.stops.isEmpty {
                    Text(trip.stops.count == 1 ? "1 stop" : "\(trip.stops.count) stops").font(.subheadline.weight(.semibold))
                }
            }
            if !trip.stops.isEmpty {
                Text(trip.stops.map(\.store).joined(separator: " + ")).font(.caption).foregroundStyle(.secondary)
            }
            if !trip.forcedStops.isEmpty {
                Label("\(trip.forcedStops.joined(separator: ", ")) added because you pinned items there — that's more than your \(prefs.maxStops)-stop limit.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.warn)
            }
            // Prices: a known subtotal, labeled as incomplete when it is.
            if trip.knownTotal > 0 {
                let complete = trip.isPriceComplete
                Text(complete ? "About \(Money.string(trip.knownTotal, code: code))"
                              : "\(Money.string(trip.knownTotal, code: code, approximate: true)) for priced items · \(trip.unpricedCount) without a price")
                    .font(.subheadline)
                if complete, let budget = prefs.weeklyBudget {
                    Text(trip.knownTotal <= budget ? "Within your \(Money.string(budget, code: code)) budget" : "Over your \(Money.string(budget, code: code)) budget")
                        .font(.caption).foregroundStyle(trip.knownTotal <= budget ? Theme.accent : Theme.warn)
                }
                if let savings = trip.skippedSavings {
                    Text("Another stop could save about \(Money.string(savings, code: code)) — under your threshold for an extra trip.")
                        .font(.caption2).foregroundStyle(Theme.textDim)
                }
                Text(priceBasis(trip)).font(.caption2).foregroundStyle(Theme.textDim)
            }
            if !toBuy.isEmpty && !plan.preferredStores.isEmpty {
                Button {
                    Task { await estimatePrices(lines) }
                } label: {
                    HStack {
                        Label(trip.knownTotal > 0 ? "Re-estimate prices" : "Estimate prices", systemImage: "dollarsign.circle")
                        if pricing { Spacer(); ProgressView() }
                    }
                }
                .disabled(pricing)
            }
            if !toBuy.isEmpty, ShoppingPublisher.canUseLiveShopping {
                Toggle("Show list on Lock Screen", isOn: Binding(get: { liveShopping }, set: { on in
                    if on {
                        do { try ShoppingPublisher.startLiveShopping(store: store); liveShopping = true }
                        catch { self.error = "Couldn't start the Lock Screen list. Check Settings → Steady → Live Activities." }
                    } else {
                        ShoppingPublisher.stopLiveShopping()
                        liveShopping = false
                    }
                }))
            }
        } footer: {
            if plan.preferredStores.isEmpty {
                Text("Add stores in Settings → Food → Food Preferences to group this by store and get optional price estimates.")
            }
        }
    }

    private func priceBasis(_ trip: TripPlan) -> String {
        let bases = Set(trip.stops.flatMap(\.items).compactMap(\.basis))
        if bases == [.actual] { return "Prices you entered." }
        if bases.contains(.searched) { return "Estimates from a web search — not live store prices or stock." }
        return "Rough estimates — not live store prices or stock."
    }

    // MARK: Sections

    @ViewBuilder
    private func surplusSection(_ lines: [GroceryLine]) -> some View {
        let extra = lines.filter { $0.hasSurplus && !$0.isExtra }
        if !extra.isEmpty {
            Section {
                ForEach(extra) { line in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("You already bought \(line.name.lowercased()) (\(line.text(line.surplus, system)) more than the plan needs now).")
                            .font(.footnote)
                        HStack {
                            Text("It stays as food on hand for another meal.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("It's gone") { act { try store.discardSurplus(line) } }.font(.caption.bold())
                        }
                    }
                }
            } header: {
                SectionHeader(icon: "arrow.triangle.2.circlepath", title: "After your plan changed", tint: Theme.warn)
            }
        }
    }

    @ViewBuilder
    private func neededSections(_ trip: TripPlan) -> some View {
        if trip.itemCount == 0 {
            Section {
                Text("Nothing to buy. Plan meals with recipes and their ingredients land here, minus what you already have.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if trip.stops.isEmpty {
            ForEach(GroceryCategory.allCases) { category in
                let group = trip.unassigned.filter { $0.category == category }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { line in row(line, store: nil, price: nil) }
                    } header: {
                        SectionHeader(icon: category.icon, title: category.label, tint: Theme.foodTint)
                    }
                }
            }
        } else {
            ForEach(trip.stops) { stop in
                Section {
                    let ordered = AisleOrder.sorted(stop.items.map(\.line), aisles: prefs.aisles[stop.store] ?? [:])
                    ForEach(ordered) { line in
                        let item = stop.items.first { $0.line.key == line.key }
                        row(line, store: stop.store, price: item?.price)
                    }
                } header: {
                    HStack {
                        SectionHeader(icon: "cart.fill", title: stop.store, tint: Theme.accent)
                        Spacer()
                        if stop.subtotal > 0 {
                            Text(Money.string(stop.subtotal, code: Money.localCode, approximate: true) + (stop.unpriced > 0 ? "+" : ""))
                                .font(.caption.bold())
                        }
                    }
                }
            }
            if !trip.unassigned.isEmpty {
                Section {
                    ForEach(trip.unassigned) { line in row(line, store: nil, price: nil) }
                } header: {
                    Text("Not priced at your stops")
                } footer: {
                    Text("Still on the list — tap to pick a store.")
                }
            }
        }
    }

    private func row(_ line: GroceryLine, store storeName: String?, price: Double?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { act { try store.markBought(line, store: storeName) } } label: {
                Image(systemName: "circle").font(.title3).foregroundStyle(Theme.textDim)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Bought \(line.name)")
            Button { editing = line } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name).foregroundStyle(.primary)
                    Text(line.toBuyText(system)).font(.caption).foregroundStyle(.secondary)
                    if !line.pantry.isEmpty {
                        Text("Have \(line.text(line.pantry, system)) already").font(.caption2).foregroundStyle(Theme.textDim)
                    }
                    if line.unresolved > 0 {
                        Label("Check the amount", systemImage: "questionmark.circle").font(.caption2).foregroundStyle(Theme.warn)
                    }
                    if let storeName, let aisle = prefs.aisles[storeName]?[line.key] {
                        Text(AisleOrder.label(aisle)).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    if !line.usedIn.isEmpty {
                        Text(line.usedIn.joined(separator: ", ")).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if let price {
                Text(Money.string(price, code: Money.localCode, approximate: true)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Have it") { act { try store.setHave(line, quantity: nil, unit: nil) } }.tint(Theme.supplementTint)
            if line.isExtra { Button("Remove", role: .destructive) { act { try store.removeExtra(line) } } }
        }
        .swipeActions(edge: .leading) {
            Button("Always have") { act { try store.setStaple(line, true) } }.tint(Theme.accent)
        }
    }

    @ViewBuilder
    private func haveSection(_ lines: [GroceryLine]) -> some View {
        Section {
            if lines.isEmpty {
                Text("Swipe an item on the list and tap “Have it”, or set a partial amount by tapping it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(lines) { line in
                Button { editing = line } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.name).foregroundStyle(.primary)
                            Text(line.isStaple ? "Always have" : line.haveAll ? "Have enough" : "Have \(line.text(line.pantry, system))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.supplementTint)
                    }
                }
                .swipeActions { Button("Need it") { act { try store.clearHave(line) } }.tint(Theme.warn) }
            }
        } footer: {
            Text("No need to keep a full pantry — just correct what the list gets wrong.")
        }
    }

    @ViewBuilder
    private func boughtSection(_ lines: [GroceryLine]) -> some View {
        Section {
            if lines.isEmpty {
                Text("Nothing bought this week yet.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(lines) { line in
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name).strikethrough(line.isCovered)
                        Text("Bought \(line.text(line.purchased, system))\(line.isCovered ? "" : " · still need \(line.toBuyText(system))")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Undo") { act { try store.unmarkBought(line) } }.font(.caption.bold()).buttonStyle(.borderless)
                }
            }
        } footer: {
            Text("Purchases are kept as a record even if the plan changes, so the list shows the difference rather than forgetting.")
        }
    }

    private func act(_ change: () throws -> Void) {
        do {
            try withAnimation { try change() }
            Haptics.success()
            revision += 1
        } catch { self.error = error.localizedDescription }
    }

    private func estimatePrices(_ lines: [GroceryLine]) async {
        pricing = true
        defer { pricing = false }
        do {
            let quotes = try await MealPlannerAI().prices(for: lines, stores: plan.preferredStores, system: system,
                                                         currency: Money.localCode, search: true)
            plan.updateFoodPlanning { p in
                for (key, byStore) in quotes {
                    for (shop, quote) in byStore where p.prices[key]?[shop]?.basis != .actual {
                        p.prices[key, default: [:]][shop] = quote
                    }
                }
            }
            try store.commit()
            revision += 1
        } catch {
            self.error = "Couldn't get price estimates — the list works without them. (\(error.localizedDescription))"
        }
    }
}

/// Everything about one item: what you have, where to buy it, its aisle.
struct GroceryLineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let line: GroceryLine
    let plan: Plan
    var onChange: () -> Void

    @State private var haveAmount: Double?
    @State private var pinnedStore: String?
    @State private var aisleStore: String = ""
    @State private var aisle = ""
    @State private var price: Double?
    @State private var error: String?

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }
    private var mainUnit: FoodBaseUnit {
        line.needed.max { $0.value < $1.value }?.key ?? .count
    }
    private var system: FoodUnitSystem { plan.foodPlanning.unitSystem }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    LabeledContent("Needed", value: line.text(line.needed, system).isEmpty ? "—" : line.text(line.needed, system))
                    LabeledContent("Still to buy", value: line.isCovered ? "Nothing" : line.toBuyText(system))
                    if line.unresolved > 0 {
                        Text("\(line.unresolved) recipe line\(line.unresolved == 1 ? "" : "s") didn't say how much. Check the recipe.")
                            .font(.caption).foregroundStyle(Theme.warn)
                    }
                } header: { Text(line.name) }

                Section {
                    HStack {
                        Text("I have")
                        TextField("amount", value: $haveAmount, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text(unitLabel).foregroundStyle(.secondary)
                    }
                    Button("Save amount") {
                        act { try store.setHave(line, quantity: haveAmount.map(toBase), unit: mainUnit) }
                    }
                    .disabled(haveAmount == nil)
                    Button("I have enough") { act { try store.setHave(line, quantity: nil, unit: nil) } }
                    Toggle("Always have this", isOn: Binding(get: { line.isStaple }, set: { on in act { try store.setStaple(line, on) } }))
                    if line.haveAll || !line.pantry.isEmpty {
                        Button("I don't have it", role: .destructive) { act { try store.clearHave(line) } }
                    }
                } header: {
                    Text("In the kitchen")
                } footer: {
                    Text("A partial amount comes off what's needed — e.g. need 800 g, have 300 g, buy 500 g.")
                }

                if !plan.preferredStores.isEmpty {
                    Section("Where to buy") {
                        Picker("Buy at", selection: $pinnedStore) {
                            Text("Let Steady choose").tag(String?.none)
                            ForEach(plan.preferredStores, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        .onChange(of: pinnedStore) { _, new in
                            store.setStoreOverride(new, for: line.key)
                            onChange()
                        }
                        Picker("Aisle at", selection: $aisleStore) {
                            ForEach(plan.preferredStores, id: \.self) { Text($0).tag($0) }
                        }
                        TextField("Aisle — 7, or Back wall", text: $aisle)
                        Button("Save aisle") {
                            plan.updateFoodPlanning { p in
                                let trimmed = aisle.trimmingCharacters(in: .whitespacesAndNewlines)
                                p.aisles[aisleStore, default: [:]][line.key] = trimmed.isEmpty ? nil : trimmed
                            }
                            act { try store.commit() }
                        }
                        HStack {
                            Text("Actual price")
                            TextField("Price", value: $price, format: .currency(code: Money.localCode))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        Button("Bought it at this price") {
                            act { try store.markBought(line, store: pinnedStore ?? aisleStore, price: price) }
                        }
                        .disabled(price == nil || line.isCovered)
                    }
                }

                if !line.usedIn.isEmpty {
                    Section("Used in") { ForEach(line.usedIn, id: \.self) { Text($0) } }
                }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                pinnedStore = store.storeOverride(for: line.key)
                aisleStore = pinnedStore ?? plan.foodPlanning.primaryStore ?? plan.preferredStores.first ?? ""
                aisle = plan.foodPlanning.aisles[aisleStore]?[line.key] ?? ""
                haveAmount = line.pantry[mainUnit].map(fromBase)
            }
        }
    }

    private var unitLabel: String {
        switch (mainUnit, system) {
        case (.grams, .us): return "oz"
        case (.grams, .metric): return "g"
        case (.milliliters, .us): return "cups"
        case (.milliliters, .metric): return "ml"
        case (.count, _): return "count"
        }
    }

    private func toBase(_ value: Double) -> Double {
        switch (mainUnit, system) {
        case (.grams, .us): return value * 28.3495
        case (.milliliters, .us): return value * 236.588
        default: return value
        }
    }

    private func fromBase(_ value: Double) -> Double {
        switch (mainUnit, system) {
        case (.grams, .us): return (value / 28.3495 * 10).rounded() / 10
        case (.milliliters, .us): return (value / 236.588 * 10).rounded() / 10
        default: return value
        }
    }

    private func act(_ change: () throws -> Void) {
        do { try change(); Haptics.success(); onChange(); dismiss() } catch { self.error = error.localizedDescription }
    }
}

struct AddGroceryExtraSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    @State private var name = ""
    @State private var count = 1
    @State private var category: GroceryCategory = .other

    var body: some View {
        NavigationStack {
            PanelForm {
                TextField("Coffee, paper towels…", text: $name)
                Stepper("How many: \(count)", value: $count, in: 1...24)
                Picker("Aisle type", selection: $category) {
                    ForEach(GroceryCategory.allCases) { Text($0.label).tag($0) }
                }
            }
            .themedForm()
            .navigationTitle("Add an item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        try? FoodPlanningStore(context: context, plan: plan).addExtra(name: name, quantity: Double(count), category: category)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
