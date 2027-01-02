import Foundation

/// What Steady's server gathered: the same file for everyone. Nothing about
/// the person asking goes into getting it, and everything personal (hiding,
/// order, labels) happens afterwards on the phone.
///
/// The format is written down in SteadyServer's `docs/discover.md`.
struct DiscoverFeed: Codable, Equatable {
    var version = 1
    var generatedAt: Date
    var items: [DiscoverItem]

    static let empty = DiscoverFeed(generatedAt: .distantPast, items: [])
}

/// One dish, video or menu item, as its source describes it.
struct DiscoverItem: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        /// A recipe page.
        case recipe
        /// A short video, played in its site's own player.
        case video
        /// Something new at a restaurant chain.
        case restaurant
        /// A post: a photo and a caption.
        case post
    }

    /// Per portion, and only what the source states. Nil is "not given",
    /// never zero.
    struct Nutrition: Codable, Hashable {
        var calories: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        var saturatedFat: Double?
        var fiber: Double?
        var sugar: Double?
        /// Milligrams.
        var sodium: Double?
        /// Milligrams.
        var cholesterol: Double?
        /// Milligrams. Recipe sites rarely give it.
        var iron: Double?
    }

    /// The same item has the same id in every feed.
    var id: String
    var kind: Kind
    var title: String
    /// "Skinnytaste", a channel's name, "Brand Eating".
    var source: String
    /// "site", "news", "youtube", "instagram", "threads", "reddit" or
    /// "pinterest". A string, so a new one doesn't break an older app.
    var platform: String
    var url: String
    var image: String?
    var publishedAt: Date?
    /// Not shown after this. YouTube's details may be kept 30 days at most.
    var expiresAt: Date?
    /// YouTube's id, for its player.
    var videoID: String?
    /// The platform's own count, as it gave it.
    var views: Int?
    var minutes: Int?
    var servings: Int?
    var ingredients: [String]?
    /// The source lists more than is here, so it can't be vouched for.
    var partialIngredients: Bool?
    var nutrition: Nutrition?
    var crockPot: Bool?
    var tags: [String]?
    /// The restaurant's name, for `restaurant` items.
    var chain: String?

    var link: URL? { URL(string: url) }
    var knowsIngredients: Bool { !(ingredients ?? []).isEmpty && partialIngredients != true }
}
