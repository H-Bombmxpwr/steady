import Foundation
import Observation

/// The feed on this phone: the last one downloaded, or the recipes that come
/// with the app.
///
/// Everyone gets the same file. Asking for it says nothing about who's asking:
/// no account, no ID, no cookies, and nothing from the log.
@MainActor @Observable
final class DiscoverStore {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let shared = DiscoverStore()

    private(set) var feed: DiscoverFeed = .empty
    private(set) var isLoading = false
    /// Said on screen when the newest feed couldn't be had.
    private(set) var problem: String?
    /// Item id → when it was last on screen. Not observed: scrolling shouldn't
    /// redraw the feed.
    @ObservationIgnored private(set) var seen: [String: Date] = [:]
    /// Showing the recipes that come with the app, with nothing downloaded yet.
    private(set) var isBuiltIn = true

    private struct Saved: Codable { var etag: String?; var checkedAt: Date; var feed: DiscoverFeed }

    @ObservationIgnored private let origin: String
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let feedURL: URL
    @ObservationIgnored private let seenURL: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var saved: Saved?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// Caches: it can all be had again, and iOS leaves it out of backups.
    init(origin: String? = nil, folder: URL? = nil, now: @escaping () -> Date = Date.init, fetch: @escaping Fetch = DiscoverStore.download) {
        let folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.origin = origin ?? SteadyServer.origin
        self.fetch = fetch
        self.now = now
        feedURL = folder.appendingPathComponent("discover-feed.json")
        seenURL = folder.appendingPathComponent("discover-seen.json")
        let today = now()
        seen = (FoodJSON.decode([String: Date].self, from: try? Data(contentsOf: seenURL)) ?? [:])
            .filter { today.timeIntervalSince($0.value) < Self.rememberSeen }
        saved = FoodJSON.decode(Saved.self, from: try? Data(contentsOf: feedURL))
        show()
    }

    private static let rememberSeen: TimeInterval = 60 * 86_400
    private static let mostSeen = 2_000

    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    @Sendable nonisolated static func download(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    /// The whole of what's sent. iOS would otherwise add the phone's languages
    /// and the app and system versions.
    nonisolated static func request(origin: String, etag: String?) -> URLRequest? {
        guard let url = URL(string: "\(origin)/v1/discover") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("Steady", forHTTPHeaderField: "User-Agent")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    /// Downloads the feed if it's older than `age`. Asking twice at once is
    /// one download.
    func refresh(ifOlderThan age: TimeInterval = 3600) async {
        if let loading { return await loading.value }
        if let saved, abs(now().timeIntervalSince(saved.checkedAt)) < age { show(); return }
        // Its own task, so leaving the screen doesn't stop it halfway.
        let task = Task { await load() }
        loading = task
        await task.value
        loading = nil
    }

    private func load() async {
        guard let request = Self.request(origin: origin, etag: saved?.etag) else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let (data, response) = try await fetch(request)
            let http = response as? HTTPURLResponse
            switch http?.statusCode {
            case 304 where saved != nil:
                saved?.checkedAt = now()
            case 200:
                guard data.count < 8_000_000, let new = DiscoverFeed.read(data), !new.items.isEmpty else { throw URLError(.cannotParseResponse) }
                saved = Saved(etag: http?.value(forHTTPHeaderField: "ETag"), checkedAt: now(), feed: new)
            default: throw URLError(.badServerResponse)
            }
            save()
            problem = nil
        } catch {
            let offline = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains((error as? URLError)?.code)
            let showing = saved == nil ? "These are the recipes that come with Steady." : "This is the last list it got."
            problem = (offline ? "You're offline. " : "Couldn't get anything new right now. ") + showing
        }
        show()
    }

    /// What's out of date goes from the screen and from the phone, connection
    /// or not.
    private func show() {
        let today = now()
        if let count = saved?.feed.items.count {
            saved?.feed.items.removeAll { $0.isExpired(at: today) }
            if saved?.feed.items.count != count { save() }
        }
        let next: DiscoverFeed
        if let mine = saved?.feed, !mine.items.isEmpty { next = Self.filled(mine); isBuiltIn = false } else { next = Self.builtIn; isBuiltIn = true }
        if next != feed { feed = next }
    }

    /// A short list, filled out with recipes that come with the app.
    nonisolated static let enough = 40
    nonisolated static func filled(_ feed: DiscoverFeed) -> DiscoverFeed {
        let short = enough - feed.items.count { $0.kind != .restaurant }
        guard short > 0 else { return feed }
        let links = Set(feed.items.map(\.url)), titles = Set(feed.items.map { TasteProfile.normalized($0.title) })
        // They were never checked the way the server checks, so only ones with
        // a meal's worth of protein.
        let more = builtIn.items.filter {
            $0.kind == .recipe && ($0.nutrition?.protein ?? 0) >= 20 && !links.contains($0.url) && !titles.contains(TasteProfile.normalized($0.title))
        }
        var full = feed
        full.items += more.prefix(short)
        return full
    }

    /// Dishes the meal planner may pick from: what's in Discover now, then the
    /// recipes that come with the app.
    func ideas(taste: TasteProfile, restrictions: FoodRestrictions) -> [RecipeIdea] {
        let today = now()
        var links = Set<String>()
        let dishes = (feed.items + Self.builtIn.items)
            .filter { ($0.kind == .recipe || $0.kind == .post) && !$0.isExpired(at: today) && links.insert($0.url).inserted }
        return RecipeCatalog(fetchedAt: feed.generatedAt, ideas: dishes.map { RecipeIdea($0) }).usable(taste: taste, restrictions: restrictions)
    }

    private func save() {
        guard let saved, let data = FoodJSON.encode(saved) else { return }
        try? data.write(to: feedURL, options: .atomic)
    }

    func markSeen(_ id: String) {
        let today = now()
        if let last = seen[id], today.timeIntervalSince(last) < 3600 { return }
        seen[id] = today
        if seen.count > Self.mostSeen {
            seen = Dictionary(uniqueKeysWithValues: seen.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(Self.mostSeen * 3 / 4).map { ($0.key, $0.value) })
        }
        if let data = FoodJSON.encode(seen) { try? data.write(to: seenURL, options: .atomic) }
    }

    /// For Erase All Data.
    func clear() {
        seen = [:]
        saved = nil
        problem = nil
        try? FileManager.default.removeItem(at: feedURL)
        try? FileManager.default.removeItem(at: seenURL)
        show()
    }

    /// The recipes in the app, for a phone that has never been online.
    nonisolated static let builtIn: DiscoverFeed = RecipeCatalog.bundled().map { catalog in
        DiscoverFeed(generatedAt: catalog.fetchedAt, items: catalog.ideas.compactMap(DiscoverItem.init))
    } ?? .empty
}

// MARK: - Reading it

extension DiscoverFeed {
    /// The server's JSON. An item that can't be read, or is a kind this version
    /// doesn't know, costs only itself.
    static func read(_ data: Data) -> DiscoverFeed? {
        struct Wire: Decodable { let version: Int?; let generatedAt: Date; let items: [Lossy<DiscoverItem>] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let box = try decoder.singleValueContainer()
            guard let date = Date(iso: try box.decode(String.self)) else { throw DecodingError.dataCorruptedError(in: box, debugDescription: "Not a date") }
            return date
        }
        guard let wire = try? decoder.decode(Wire.self, from: data) else { return nil }
        var ids = Set<String>()
        let items = wire.items.compactMap { $0.value?.checked(from: wire.generatedAt) }.filter { ids.insert($0.id).inserted }
        return DiscoverFeed(version: wire.version ?? 1, generatedAt: wire.generatedAt, items: items)
    }
}

extension DiscoverItem {
    private static func secure(_ text: String?) -> String? {
        text.flatMap { AIFoodEstimator.validLink($0) }.flatMap { $0.lowercased().hasPrefix("https://") ? $0 : nil }
    }

    /// Only links that are safe to open, and only numbers that can be true.
    fileprivate func checked(from generated: Date) -> DiscoverItem? {
        var item = self
        guard !id.isEmpty, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let link = Self.secure(url) else { return nil }
        item.url = link
        item.image = Self.secure(image)
        if platform == "youtube" {
            // It goes into a web page with the player, so it has to be an id.
            guard let videoID, videoID.wholeMatch(of: /[A-Za-z0-9_-]{6,20}/) != nil else { return nil }
            // YouTube lets its details be kept 30 days.
            let limit = generated.addingTimeInterval(30 * 86_400)
            item.expiresAt = min(expiresAt ?? limit, limit)
        } else if kind == .video { return nil }
        if kind == .restaurant, (chain ?? "").isEmpty { return nil }
        func real(_ value: Double?, _ most: Double) -> Double? { value.flatMap { $0.isFinite && $0 >= 0 && $0 <= most ? $0 : nil } }
        if let n = nutrition {
            item.nutrition = Nutrition(calories: real(n.calories, 5_000).flatMap { $0 > 0 ? $0 : nil }, protein: real(n.protein, 500), carbs: real(n.carbs, 1_000),
                                       fat: real(n.fat, 500), saturatedFat: real(n.saturatedFat, 300), fiber: real(n.fiber, 200), sugar: real(n.sugar, 1_000),
                                       sodium: real(n.sodium, 30_000), cholesterol: real(n.cholesterol, 5_000), iron: real(n.iron, 200))
        }
        if let m = minutes, !(1...10_080).contains(m) { item.minutes = nil }
        if let v = views, v < 0 { item.views = nil }
        return item
    }

    /// A recipe that comes with the app.
    init?(_ idea: RecipeIdea) {
        guard let link = Self.secure(idea.sourceURL) else { return nil }
        self.init(id: "built-in:\(link)", kind: link.contains("reddit.com") ? .post : .recipe, title: idea.title, source: idea.sourceName ?? "Steady",
                  platform: link.contains("reddit.com") ? "reddit" : "site", url: link, image: Self.secure(idea.imageURL), minutes: idea.minutes,
                  ingredients: idea.ingredients, partialIngredients: idea.partialIngredients,
                  nutrition: Nutrition(calories: idea.calories.map(Double.init), protein: idea.protein.map(Double.init)),
                  crockPot: idea.crockPot, tags: idea.tags)
    }
}
