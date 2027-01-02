import SwiftUI

/// The photo, or the video in YouTube's player. Nothing is ever put on top of
/// the player; the play mark sits only on its still picture.
struct DiscoverMedia: View {
    let item: DiscoverItem
    let playback: DiscoverPlayback
    var side: CGFloat = 480
    @AppStorage(DiscoverSoundButton.key) private var hasSound = true

    private var isPlaying: Bool { item.kind == .video && YouTubePlayer.isValid(item.videoID) && playback.active == item.id }

    var body: some View {
        ZStack {
            if isPlaying, let id = item.videoID {
                YouTubePlayer(videoID: id, muted: !hasSound && !playback.isLoud(item.id))
                    .frame(minWidth: YouTubePlayer.smallest, minHeight: YouTubePlayer.smallest)
            } else if item.kind == .video {
                Button { playback.play(item.id) } label: {
                    DiscoverImage(url: item.image, side: side)
                        .overlay {
                            Image(systemName: "play.fill").font(.title)
                                .foregroundStyle(.white)
                                .frame(width: 68, height: 68)
                                .background(Circle().fill(.black.opacity(0.55)))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(item.title)")
            } else {
                DiscoverImage(url: item.image, side: side)
            }
        }
        .onScrollVisibilityChange(threshold: 0.6) { playback.show(item.id, $0) }
        .onDisappear { playback.show(item.id, false) }
    }
}

/// Who it's from, when, and for a video YouTube's own count.
struct DiscoverSourceLine: View {
    let item: DiscoverItem

    private var details: [String] {
        var parts: [String] = []
        if let chain = item.chain { parts.append("New at \(chain)") }
        if item.platform == "youtube" { parts.append("YouTube") }
        if let views = item.views { parts.append("\(views.formatted(.number.notation(.compactName))) views") }
        if let date = item.publishedAt { parts.append(date.formatted(.relative(presentation: .named))) }
        return parts
    }

    var body: some View {
        HStack(spacing: 10) {
            SectionIcon(systemImage: icon, size: 32, tint: item.kind == .video ? Theme.danger : Theme.foodTint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.source).font(.subheadline.weight(.semibold)).lineLimit(1)
                if !details.isEmpty { Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch item.kind {
        case .recipe: "book.closed"
        case .video: "play.rectangle.fill"
        case .restaurant: "storefront"
        case .post: "photo"
        }
    }
}

/// How it fits, its numbers, and why it's here.
struct DiscoverFacts: View {
    let card: DiscoverCard
    var limit = 3

    private var numbers: String {
        let item = card.item
        var parts: [String] = []
        if let c = item.calories { parts.append("\(c) cal") }
        if let p = item.nutrition?.protein { parts.append("\(Int(p.rounded())) g protein") }
        if let m = item.minutes { parts.append("\(m) min") }
        if item.isSlowCooker { parts.append("Slow cooker") }
        return parts.joined(separator: " · ")
    }

    private var tint: Color {
        switch card.fit {
        case .fits: Theme.accent
        case .over: Theme.warn
        case .caloriesFit, .under, .unknown: Theme.textDim
        }
    }

    private var icon: String {
        switch card.fit {
        case .fits: "checkmark.circle.fill"
        case .caloriesFit: "checkmark.circle"
        case .over: "arrow.up.circle.fill"
        case .under: "arrow.down.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
                Text(card.fit.text)
            }
            .font(.subheadline.weight(.semibold))
            if !numbers.isEmpty { Text(numbers).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(card.reasons.prefix(limit), id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Save, Add to a meal, Not for me, Share.
struct DiscoverButtons: View {
    let item: DiscoverItem
    let actions: DiscoverActions
    let isSaved: Bool
    var onReject: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Button { actions.save(item) } label: {
                label(isSaved ? "Saved" : "Save", isSaved ? "bookmark.fill" : "bookmark", busy: actions.working.contains(item.id))
            }
            .accessibilityIdentifier("discover.save")
            Button { actions.add(item) } label: { label(actions.target == nil ? "Add to meal" : "Add", "calendar.badge.plus") }
                .accessibilityLabel(actions.addTitle)
                .accessibilityIdentifier("discover.add")
            Button { withAnimation { actions.reject(item) }; onReject() } label: { label("Not for me", "hand.thumbsdown") }
                .accessibilityIdentifier("discover.reject")
            if let link = item.link {
                // The link and nothing else: not the fit, and never blood work.
                ShareLink(item: link) { label("Share", "square.and.arrow.up") }.accessibilityIdentifier("discover.share")
            }
        }
        .buttonStyle(.plain)
        .disabled(actions.working.contains(item.id))
    }

    private func label(_ title: String, _ icon: String, busy: Bool = false) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        return layout {
            Group {
                if busy { ProgressView() } else { Image(icon: icon).font(.system(size: 20)) }
            }
            .frame(width: 28, height: 24)
            Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: size.isAccessibilitySize ? .leading : .center)
        .contentShape(Rectangle())
    }
}

/// One dish in the photo feed.
struct DiscoverCardView: View {
    let card: DiscoverCard
    let actions: DiscoverActions
    let playback: DiscoverPlayback
    let isSaved: Bool

    private var item: DiscoverItem { card.item }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DiscoverSourceLine(item: item).padding(.horizontal, 16)
            media
            VStack(alignment: .leading, spacing: 10) {
                DiscoverDishLink(card: card, actions: actions) {
                    Text(item.title).font(.title3.bold()).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Opens the dish")
                .accessibilityIdentifier("discover.title")
                DiscoverFacts(card: card)
                if let match = card.bloodWork { BloodWorkLabel(match: match) { actions.sheet = .bloodWork(match) } }
            }
            .padding(.horizontal, 16)
            Divider().overlay(Theme.hairline).padding(.horizontal, 16)
            DiscoverButtons(item: item, actions: actions, isSaved: isSaved).padding(.horizontal, 12)
        }
        .padding(.vertical, 14)
        .panel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.card")
    }

    @ViewBuilder
    private var media: some View {
        if item.kind == .video {
            DiscoverMedia(item: item, playback: playback).aspectRatio(4 / 5, contentMode: .fit)
        } else if item.image != nil {
            DiscoverDishLink(card: card, actions: actions) {
                DiscoverMedia(item: item, playback: playback).aspectRatio(5 / 4, contentMode: .fit)
            }
            .accessibilityHidden(true)
        }
    }
}

/// One dish filling the screen. The words and buttons sit under the picture,
/// which is also where a swipe moves on from a video.
struct DiscoverPageView: View {
    let card: DiscoverCard
    let actions: DiscoverActions
    let playback: DiscoverPlayback
    let isSaved: Bool

    private var item: DiscoverItem { card.item }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DiscoverSourceLine(item: item)
            Group {
                if item.kind == .video {
                    DiscoverMedia(item: item, playback: playback, side: 800)
                } else {
                    DiscoverDishLink(card: card, actions: actions) { DiscoverMedia(item: item, playback: playback, side: 800) }
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: YouTubePlayer.smallest, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: item.kind == .video ? 0 : 16, style: .continuous))
            DiscoverDishLink(card: card, actions: actions) {
                Text(item.title).font(.title3.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Opens the dish")
            .accessibilityIdentifier("discover.title")
            DiscoverFacts(card: card, limit: 1).fixedSize(horizontal: false, vertical: true)
            if let match = card.bloodWork { BloodWorkLabel(match: match) { actions.sheet = .bloodWork(match) } }
            DiscoverButtons(item: item, actions: actions, isSaved: isSaved)
        }
        // Past this the words would push the picture off the page. The dish's
        // own page has no limit.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.page")
    }
}

/// Opens a dish's own page.
struct DiscoverDishLink<Label: View>: View {
    let card: DiscoverCard
    let actions: DiscoverActions
    @ViewBuilder let label: Label
    @Environment(\.discoverCards) private var all

    var body: some View {
        NavigationLink {
            if card.item.kind == .restaurant {
                RestaurantItemView(item: card.item, plan: actions.plan, profile: actions.profile, target: actions.target)
            } else {
                DiscoverDishView(card: card, all: all, actions: actions)
            }
        } label: { label }
            .buttonStyle(.plain)
    }
}

extension EnvironmentValues {
    /// Everything in the feed, for "More like this".
    @Entry var discoverCards: [DiscoverCard] = []
}
