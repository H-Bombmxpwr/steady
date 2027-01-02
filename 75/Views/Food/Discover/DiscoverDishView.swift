import SwiftData
import SwiftUI

/// One dish in full: how it fits, what's in it, its numbers and where it's from.
struct DiscoverDishView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let card: DiscoverCard
    let all: [DiscoverCard]
    let actions: DiscoverActions
    @State private var playback = DiscoverPlayback()
    @Query(filter: #Predicate<SavedMeal> { $0.sourceURL != nil }) private var saved: [SavedMeal]

    private var item: DiscoverItem { card.item }
    private var isSaved: Bool { saved.contains { $0.inLibrary && $0.sourceURL == item.url } }

    /// Same main protein, or a shared tag.
    private var similar: [DiscoverCard] {
        let kind = ProteinKind.of(title: item.title, ingredients: item.ingredients ?? [])
        let tags = Set(item.tags ?? [])
        return Array(all.filter { other in
            guard other.id != card.id, !actions.hidden.contains(other.id) else { return false }
            if kind != .other, ProteinKind.of(title: other.item.title, ingredients: other.item.ingredients ?? []) == kind { return true }
            return !tags.isDisjoint(with: other.item.tags ?? [])
        }.prefix(8))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if item.kind == .video {
                    DiscoverMedia(item: item, playback: playback, side: 800).aspectRatio(4 / 5, contentMode: .fit)
                } else if item.image != nil {
                    DiscoverImage(url: item.image, side: 800).aspectRatio(4 / 3, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                DiscoverSourceLine(item: item)
                Text(item.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                DiscoverFacts(card: card, limit: 10)
                // Goes as soon as blood work does, even with this page open.
                if let match = card.bloodWork, actions.personal.goalsInUse != nil, actions.bloodWorkChanges >= 0 {
                    BloodWorkLabel(match: match) { actions.sheet = .bloodWork(match) }
                }
                DiscoverButtons(item: item, actions: actions, isSaved: isSaved) { dismiss() }
                    .padding(8).panel()
                ingredients
                nutrition
                if let link = item.link {
                    Link(destination: link) {
                        HStack {
                            Text(linkTitle).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(16).contentShape(Rectangle())
                    }
                    .panel()
                    .accessibilityIdentifier("discover.source")
                }
                more
            }
            .padding(16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .brandBackground()
        .navigationTitle(item.chain ?? "Dish")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item.kind == .video { ToolbarItem(placement: .topBarTrailing) { DiscoverSoundButton(playback: playback) } }
        }
        .environment(\.discoverCards, all)
        .onAppear {
            playback.startsAlone = !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            playback.isAway = false
        }
        .onDisappear { playback.isAway = true }
        .onChange(of: actions.sheet?.id) { _, sheet in playback.isCovered = sheet != nil }
        .discoverHost(actions)
        .accessibilityIdentifier("discover.dish")
    }

    private var linkTitle: String {
        switch item.kind {
        case .recipe: "Full recipe on \(item.source)"
        case .video: "Watch on YouTube"
        case .restaurant: "Read about it on \(item.source)"
        case .post: "Open the post"
        }
    }

    @ViewBuilder
    private var ingredients: some View {
        let list = item.ingredients ?? []
        if !list.isEmpty {
            Card(title: "Ingredients", icon: "basket", tint: Theme.foodTint) {
                if let servings = item.servings { Text("Makes \(servings) portions").font(.footnote).foregroundStyle(.secondary) }
                ForEach(Array(list.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                }
                if item.partialIngredients == true {
                    Text("There's more in the full recipe than is listed here.").font(.footnote).foregroundStyle(Theme.warn)
                }
            }
        } else if item.kind != .restaurant {
            Card(title: "Ingredients", icon: "basket", tint: Theme.foodTint) {
                Text(item.kind == .video ? "The ingredients are in the video. Save it and Steady reads them for you to check."
                     : "The source doesn't list them here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var nutrition: some View {
        Card(title: "Nutrition per portion", icon: "chart.pie.fill", tint: Theme.accent) {
            let n = item.nutrition
            if n == nil {
                Text("Not given by \(item.source).").font(.subheadline).foregroundStyle(.secondary)
            } else {
                row("Calories", n?.calories, "cal")
                row("Protein", n?.protein, "g")
                row("Carbs", n?.carbs, "g")
                row("Fat", n?.fat, "g")
                row("Saturated fat", n?.saturatedFat, "g")
                row("Fiber", n?.fiber, "g")
                row("Sugar", n?.sugar, "g")
                row("Sodium", n?.sodium, "mg")
                row("Cholesterol", n?.cholesterol, "mg")
                Text("As \(item.source) states it.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ name: String, _ value: Double?, _ unit: String) -> some View {
        LabeledContent(name) {
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) \(unit)" } ?? "Not given")
                .foregroundStyle(value == nil ? Theme.textDim : Color.primary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var more: some View {
        let cards = similar
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("More like this").font(.headline).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(cards) { other in
                            DiscoverDishLink(card: other, actions: actions) {
                                VStack(alignment: .leading, spacing: 6) {
                                    DiscoverImage(url: other.item.image, side: 160).frame(width: 160, height: 120)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(other.item.title).font(.subheadline.weight(.medium)).lineLimit(3).multilineTextAlignment(.leading)
                                    Text(other.fit.text).font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(width: 160, alignment: .topLeading)
                            }
                        }
                    }
                }
            }
            .accessibilityIdentifier("discover.more")
        }
    }
}
