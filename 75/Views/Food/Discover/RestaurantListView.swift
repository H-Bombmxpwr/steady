import SwiftData
import SwiftUI

/// Where you eat out: chains and local places. Discover shows what's new at
/// the chains, and looks up a menu at any of them when asked.
struct RestaurantListView: View {
    @Environment(\.modelContext) private var context
    let plan: Plan

    @State private var typed = ""
    @State private var editing: Restaurant?
    @State private var wanted = ""
    @State private var town = ""
    @State private var finder: StoreFinder?
    @State private var results: [Restaurant] = []
    @State private var searching = false
    @State private var message: String?

    private var places: [Restaurant] { plan.foodPlanning.discover.restaurants }
    private var chains: [String] { RestaurantNames.commonChains.filter { name in !places.contains { $0.isSame(chain: name) } } }

    var body: some View {
        PanelForm {
            Section {
                ForEach(places) { place in row(place) }
                    .onDelete { offsets in
                        let gone = offsets.map { places[$0].id }
                        change { prefs in gone.forEach { prefs.remove($0) } }
                    }
                HStack {
                    TextField("Add a restaurant", text: $typed)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit(addTyped)
                        .accessibilityIdentifier("restaurants.type")
                    Button(action: addTyped) { Image(systemName: "plus.circle.fill") }
                        .disabled(typed.isBlank)
                        .accessibilityLabel("Add \(typed)")
                }
            } header: {
                SectionHeader(icon: "fork.knife", title: "Your restaurants", tint: Theme.foodTint)
            } footer: {
                Text("New menu items at chains show in Discover. Swipe a place to mute or remove it. Muted places stay here and out of Discover.")
            }

            if !chains.isEmpty {
                Section {
                    ChipFlow(items: Array(chains.prefix(18)), tint: Theme.foodTint) { name in
                        if let place = Restaurant.named(name) { add(place) }
                    }
                } header: {
                    Text("Common chains")
                }
            }

            Section {
                TextField("Name or kind of food (optional)", text: $wanted).submitLabel(.search).onSubmit(searchTown)
                HStack {
                    TextField("Town or ZIP code", text: $town).textInputAutocapitalization(.words).submitLabel(.search).onSubmit(searchTown)
                    Button("Search", action: searchTown).disabled(town.isBlank || searching)
                }
                Button { search { [wanted] in try await $0.restaurantsNearMe(wanted) } } label: {
                    HStack {
                        Label("Find places near me", systemImage: "location")
                        if searching { Spacer(); ProgressView() }
                    }
                }
                .disabled(searching)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                ForEach(results.filter { found in !places.contains { $0.isSame(as: found) } }.prefix(20)) { found in
                    Button { add(found) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(found.name).foregroundStyle(Color.primary)
                                Text(found.isChain ? "Chain" : found.address).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(Theme.accent)
                        }
                    }
                    .accessibilityLabel("Add \(found.name)")
                }
            } header: {
                SectionHeader(icon: "mappin.and.ellipse", title: "Find local places", tint: Theme.accent)
            } footer: {
                Text("Searches Apple Maps. Your location is used once, only when you tap “near me”, and isn't kept. The names and addresses you add stay on this phone and in your backups.")
            }
        }
        .themedForm()
        .navigationTitle("Restaurants")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { RestaurantEditSheet(plan: plan, place: $0).themedRoot() }
    }

    private func row(_ place: Restaurant) -> some View {
        Button { editing = place } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).foregroundStyle(place.isMuted ? Color.secondary : Color.primary)
                    if !place.detail.isEmpty { Text(place.detail).font(.caption).foregroundStyle(Color.secondary).lineLimit(1) }
                }
                Spacer()
                if place.isMuted { Image(systemName: "bell.slash").foregroundStyle(Theme.textDim).accessibilityLabel("Muted") }
            }
        }
        .accessibilityHint("Edits this place")
        .swipeActions(edge: .leading) {
            Button { change { $0.setMuted(!place.isMuted, place.id) } } label: {
                Label(place.isMuted ? "Unmute" : "Mute", systemImage: place.isMuted ? "bell" : "bell.slash")
            }
            .tint(Theme.accent)
        }
    }

    private func change(_ edit: (inout DiscoverPreferences) -> Void) {
        plan.updateFoodPlanning { edit(&$0.discover) }
        try? context.save()
    }

    private func add(_ place: Restaurant) {
        change { $0.add(place) }
        Haptics.tap()
    }

    private func addTyped() {
        guard let place = Restaurant.named(typed) else { return }
        add(place)
        typed = ""
    }

    private func searchTown() {
        guard !town.isBlank else { return }
        search { [wanted, town] in try await $0.restaurants(wanted, near: town) }
    }

    private func search(_ action: @escaping (StoreFinder) async throws -> [Restaurant]) {
        guard !searching else { return }
        searching = true
        message = nil
        let f = finder ?? StoreFinder()
        finder = f
        Task {
            do {
                results = try await action(f)
                if results.isEmpty { message = "No restaurants found there." }
            } catch { message = error.localizedDescription }
            searching = false
        }
    }
}

extension Restaurant {
    /// Under its name: where it is, or that it's a chain.
    var detail: String { !address.isEmpty ? address : !area.isEmpty ? area : RestaurantNames.knownChain(name) != nil ? "Chain" : "" }
}

/// One place: its name, its town, and whether it shows in Discover.
struct RestaurantEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let place: Restaurant
    @State private var name: String
    @State private var area: String
    @State private var shows: Bool

    init(plan: Plan, place: Restaurant) {
        self.plan = plan
        self.place = place
        _name = State(initialValue: place.name)
        _area = State(initialValue: place.area)
        _shows = State(initialValue: !place.isMuted)
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    TextField("Name", text: $name).textInputAutocapitalization(.words)
                    if RestaurantNames.knownChain(name) == nil {
                        TextField("Town (optional)", text: $area).textInputAutocapitalization(.words)
                    }
                    Toggle("Show in Discover", isOn: $shows)
                } footer: {
                    Text(RestaurantNames.knownChain(name) == nil ? "The town helps find the right menu. It's sent to Google with the name when you look up what fits."
                         : "New items at this chain show in Discover.")
                }
                Section {
                    Button("Remove", role: .destructive) { save { $0.remove(place.id) } }
                }
            }
            .themedForm()
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save { $0.replace(place.id, with: edited) }
                    }
                    .disabled(RestaurantNames.key(name).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var edited: Restaurant {
        // The street address belongs to the old name.
        let sameName = RestaurantNames.key(name) == RestaurantNames.key(place.name)
        var new = Restaurant.named(name, address: sameName ? place.address : "", area: area) ?? place
        new.isMuted = !shows
        return new
    }

    private func save(_ edit: (inout DiscoverPreferences) -> Void) {
        plan.updateFoodPlanning { edit(&$0.discover) }
        try? context.save()
        dismiss()
    }
}
