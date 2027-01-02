import SwiftData
import SwiftUI

/// Your restaurants across the top of Discover: tap one for its menu, or to
/// mute, edit or remove it, without leaving.
struct DiscoverRestaurantsRow: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [UserProfile]
    let plan: Plan

    @State private var adding = false
    @State private var editing: Restaurant?
    @State private var menuOf: Restaurant?

    private var places: [Restaurant] { plan.foodPlanning.discover.restaurants }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your restaurants").font(.footnote.bold()).foregroundStyle(.primary.opacity(0.8)).padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(places) { place in
                        Menu {
                            Button { menuOf = place } label: { Label("See what fits", icon: "fork.knife") }
                            Button { change { $0.setMuted(!place.isMuted, place.id) } } label: {
                                Label(place.isMuted ? "Show in Discover" : "Mute", systemImage: place.isMuted ? "bell" : "bell.slash")
                            }
                            Button { editing = place } label: { Label("Edit", systemImage: "pencil") }
                            Button(role: .destructive) { change { $0.remove(place.id) } } label: { Label("Remove", systemImage: "trash") }
                        } label: {
                            RestaurantChip(name: place.name, icon: place.isMuted ? "bell.slash" : nil)
                                .opacity(place.isMuted ? 0.55 : 1)
                        }
                        .accessibilityLabel(place.isMuted ? "\(place.name), muted" : place.name)
                        .accessibilityIdentifier("discover.restaurant.\(place.name)")
                    }
                    Button { adding = true } label: {
                        RestaurantChip(name: places.isEmpty ? "Add the places you eat at" : "Add", icon: "plus", filled: false)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Add a restaurant")
                    .accessibilityIdentifier("discover.restaurants.add")
                }
                .padding(.horizontal, 16)
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                RestaurantListView(plan: plan)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { adding = false } } }
            }
            .themedRoot()
        }
        .sheet(item: $editing) { RestaurantEditSheet(plan: plan, place: $0).themedRoot() }
        .sheet(item: $menuOf) { place in
            if let profile = profiles.first { LocalMenuSheet(restaurant: place, plan: plan, profile: profile) }
        }
    }

    private func change(_ edit: (inout DiscoverPreferences) -> Void) {
        withAnimation { plan.updateFoodPlanning { edit(&$0.discover) } }
        try? context.save()
        Haptics.tap()
    }
}

/// A place as a tappable name.
struct RestaurantChip: View {
    let name: String
    var icon: String?
    var filled = true

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
            Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(filled ? Color.primary : Theme.foodTint)
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .background(Capsule().fill(filled ? AnyShapeStyle(Theme.surface) : AnyShapeStyle(Theme.foodTint.opacity(0.14))))
        .overlay(Capsule().strokeBorder(Theme.hairline))
        .contentShape(Capsule())
    }
}

/// Your places as choices under Eat out. Each opens its own menu, for the
/// meal being chosen.
struct RestaurantChoices: View {
    @Query private var profiles: [UserProfile]
    let plan: Plan
    var target: MealPickTarget?
    @State private var menuOf: Restaurant?

    var body: some View {
        let places = plan.foodPlanning.discover.restaurants
        if !places.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Or one of your restaurants").font(.caption).foregroundStyle(.secondary)
                FlowLayout(spacing: 7) {
                    ForEach(places) { place in
                        Button { menuOf = place } label: {
                            Text(place.name).font(.caption.weight(.medium)).foregroundStyle(Theme.foodTint)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Capsule().fill(Theme.foodTint.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Looks for what fits on its menu")
                        .accessibilityIdentifier("ideas.restaurant.\(place.name)")
                    }
                }
            }
            .padding(.vertical, 4)
            .sheet(item: $menuOf) { place in
                if let profile = profiles.first { LocalMenuSheet(restaurant: place, plan: plan, profile: profile, target: target) }
            }
        }
    }
}

/// Names your places for a meal being described.
struct RestaurantNameChips: View {
    @Query(sort: \Plan.createdAt) private var plans: [Plan]
    @Binding var text: String

    var body: some View {
        let names = plans.first?.foodPlanning.discover.restaurants.map(\.name) ?? []
        if !names.isEmpty {
            ChipFlow(items: FoodPreferences.clean(names), tint: Theme.foodTint) { name in
                text = RestaurantNames.adding(name, to: text)
                Haptics.tap()
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your restaurants")
        }
    }
}
