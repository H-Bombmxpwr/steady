import SwiftData
import SwiftUI

/// Trending healthy food, arranged on the phone for the person holding it.
///
/// Goes inside a `NavigationStack`. With a `target`, everything is aimed at
/// that meal and Add puts food straight on it.
struct DiscoverView: View {
    enum Layout: String { case feed, fullScreen }

    let plan: Plan
    let profile: UserProfile
    let target: MealPickTarget?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("discover.layout") private var layout: Layout = .feed
    @Query(filter: #Predicate<SavedMeal> { $0.sourceURL != nil }) private var saved: [SavedMeal]

    @State private var actions: DiscoverActions
    @State private var playback = DiscoverPlayback()
    @State private var filter: DiscoverFilter = .forYou
    @State private var search = ""
    /// Made when something changes, not on every redraw, so cards don't move
    /// under a finger.
    @State private var cards: [DiscoverCard] = []
    @State private var asking: BloodWorkGoals?
    @State private var usesBloodWork = false
    @State private var loaded = false
    /// What had been seen before this visit. What's scrolled past now counts
    /// next time, so changing a filter doesn't reshuffle the feed.
    @State private var seen: [String: Date]?
    /// Shared to Steady from Instagram, TikTok or anywhere else, not yet checked.
    @State private var waiting: [RecipeInbox.Item] = []

    private let store = DiscoverStore.shared

    init(plan: Plan, profile: UserProfile, target: MealPickTarget? = nil) {
        self.plan = plan
        self.profile = profile
        self.target = target
        _actions = State(initialValue: DiscoverActions(plan: plan, profile: profile, target: target))
    }

    private var feed: DiscoverFeed {
        #if DEBUG
        if DiscoverSample.isEmpty { return .empty }
        if DiscoverSample.isOn { return DiscoverSample.feed }
        #endif
        return store.feed
    }

    private var shown: [DiscoverCard] { cards.filter { !actions.hidden.contains($0.id) } }
    private var savedLinks: Set<String> { Set(saved.filter(\.inLibrary).compactMap(\.sourceURL)) }
    private var filters: [DiscoverFilter] { DiscoverFilter.allCases.filter { $0 != .bloodWork || usesBloodWork } }

    var body: some View {
        Group {
            switch layout {
            case .feed: photoFeed
            case .fullScreen: pages
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .brandBackground()
        .navigationTitle(target.map { "Find \($0.label.lowercased())" } ?? "Discover")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("discover.done") }
            ToolbarItem(placement: .topBarTrailing) { DiscoverSoundButton(playback: playback) }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.selection()
                    search = ""
                    layout = layout == .feed ? .fullScreen : .feed
                } label: {
                    Image(systemName: layout == .feed ? "rectangle.portrait" : "rectangle.grid.1x2")
                }
                .accessibilityLabel(layout == .feed ? "Show one dish at a time" : "Show as a feed")
                .accessibilityIdentifier("discover.layout")
            }
        }
        .environment(\.discoverCards, cards)
        .discoverHost(actions)
        .task {
            actions.context = context
            if seen == nil { seen = store.seen }
            arrange()
            await store.refresh()
            loaded = true
            arrange()
        }
        .onChange(of: filter) { arrange() }
        .onChange(of: search) { arrange() }
        .onChange(of: actions.bloodWorkChanges) { withAnimation { arrange() } }
        .onAppear { playback.isAway = false; updatePlayback() }
        .onDisappear { playback.isAway = true }
        .onChange(of: plan.foodPlanning.discover.restaurants) { withAnimation { arrange() } }
        .onChange(of: actions.sheet?.id) { _, sheet in updatePlayback(); if sheet == nil { arrange() } }
        .onChange(of: scenePhase) { _, phase in updatePlayback(); if phase == .active { arrange() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in updatePlayback() }
    }

    private func updatePlayback() {
        playback.startsAlone = !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
        playback.isCovered = actions.sheet != nil || scenePhase == .background
    }

    private func arrange() {
        let personal = actions.personal
        asking = personal.goalsToAskAbout
        usesBloodWork = personal.goalsInUse != nil
        if filter == .bloodWork, !usesBloodWork { filter = .forYou }
        waiting = RecipeInbox.shared.items().filter { $0.finished == nil }
        cards = DiscoverRanker.cards(from: feed, for: personal.context(target: target, seen: seen ?? store.seen), filter: filter, search: search)
    }

    // MARK: Top

    private var header: some View {
        VStack(spacing: 4) {
            if layout == .feed { searchField }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters) { option in
                        let chosen = option == filter
                        Button { Haptics.selection(); filter = option } label: {
                            Text(option.label)
                                .font(.subheadline.weight(chosen ? .semibold : .regular))
                                .foregroundStyle(chosen ? Theme.onAccent : Color.primary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(chosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface)))
                                .overlay(Capsule().strokeBorder(Theme.hairline))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("discover.filter.\(option.rawValue)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            if usesBloodWork { BloodWorkLine(turnOff: actions.turnOffBloodWork).dynamicTypeSize(...DynamicTypeSize.accessibility2) }
        }
        .padding(.bottom, 4)
        .background(.bar)
    }

    /// Our own rather than `searchable`, whose field moves to the bottom of the
    /// screen, over the Undo bar, once the layout has been switched.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Dish, ingredient or place", text: $search)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("discover.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 44)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().strokeBorder(Theme.hairline))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16)
    }

    // MARK: Photo feed

    private var photoFeed: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if let asking { BloodWorkAskCard(goals: asking, use: actions.useBloodWork, decline: actions.declineBloodWork) }
                if filter == .forYou, search.isEmpty, !waiting.isEmpty { shared }
                // It runs edge to edge and keeps its own margins.
                DiscoverRestaurantsRow(plan: plan).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, -16)
                if let problem = store.problem, !feed.items.isEmpty { oldFeedNote(problem) }
                ForEach(shown) { card in
                    DiscoverCardView(card: card, actions: actions, playback: playback, isSaved: savedLinks.contains(card.item.url))
                        .onScrollVisibilityChange(threshold: 0.5) { if $0 { store.markSeen(card.id) } }
                }
                ending
            }
            .padding(16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refresh(ifOlderThan: 0); arrange() }
        .accessibilityIdentifier("discover.feed")
    }

    private func oldFeedNote(_ problem: String) -> some View {
        Label(problem, systemImage: "wifi.slash")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Posts from apps that don't let anyone else search them still get here:
    /// shared to Steady, and read when they're opened.
    private var shared: some View {
        Card(title: "Shared to Steady", icon: "tray.and.arrow.down.fill", tint: Theme.warn) {
            ForEach(waiting.prefix(3)) { item in
                Button { actions.sheet = .shared(item) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                            Text("Shared \(item.receivedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Review").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if waiting.count > 3 { Text("\(waiting.count - 3) more in Saved meals & recipes").font(.footnote).foregroundStyle(.secondary) }
        }
        .accessibilityIdentifier("discover.shared")
    }

    private var hasLimits: Bool {
        let limits = FoodRestrictions(plan: plan)
        return !limits.allergies.isEmpty || !limits.diets.isEmpty
    }
    private static let videosLeftOut = "Videos don't list their ingredients, so they're left out while you have an allergy or a diet set."

    /// The bottom of the feed, or what there is instead of one.
    @ViewBuilder
    private var ending: some View {
        if !shown.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("You're caught up").font(.headline)
                Text("New dishes are gathered a few times a day.\(hasLimits ? " " + Self.videosLeftOut : "")").font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.vertical, 24)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("discover.end")
        } else if store.isLoading || !loaded {
            ProgressView("Looking for what's new").padding(.vertical, 60)
        } else if feed.items.isEmpty {
            message("Nothing to show yet", store.problem ?? "There's no feed on this phone yet. Try again when you're online.", button: "Try again") {
                Task { await store.refresh(ifOlderThan: 0); arrange() }
            }
        } else if !search.isEmpty {
            message("No matches", "Nothing in today's feed matches “\(search)”.", button: nil) {}
        } else if filter != .forYou {
            message("Nothing under \(filter.label)", filter == .videos && hasLimits ? Self.videosLeftOut : "Nothing in today's feed fits this and your food preferences.", button: "Show everything") { filter = .forYou }
        } else {
            message("Nothing fits right now", "Your allergies, diet and “never suggest” list rule out everything in today's feed.", button: nil) {}
        }
    }

    private func message(_ title: String, _ text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(icon: "fork.knife").font(.largeTitle).foregroundStyle(Theme.textDim).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let button { Button(button, action: action).buttonStyle(.bordered) }
        }
        .padding(.vertical, 50).padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("discover.empty")
    }

    // MARK: Full screen

    private var pages: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let asking {
                    page { BloodWorkAskCard(goals: asking, use: actions.useBloodWork, decline: actions.declineBloodWork).padding(16) }
                }
                ForEach(shown) { card in
                    page { DiscoverPageView(card: card, actions: actions, playback: playback, isSaved: savedLinks.contains(card.item.url)) }
                        .onScrollVisibilityChange(threshold: 0.6) { if $0 { store.markSeen(card.id) } }
                }
                page { ending }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollIndicators(.hidden)
        // A page reaches the bottom edge, so the next one doesn't show under it.
        .ignoresSafeArea(.container, edges: .bottom)
        // A new filter starts at its first dish.
        .id("\(filter.rawValue)-\(usesBloodWork)")
        .accessibilityIdentifier("discover.pages")
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.bottom, 30)
            .frame(maxWidth: 620)
            .containerRelativeFrame([.horizontal, .vertical])
    }
}
