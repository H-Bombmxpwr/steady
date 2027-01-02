import Foundation
import Security

/// Steady's own server.
enum SteadyServer {
    /// A build run from Xcode can use a server on this Mac.
    static var origin: String {
        #if DEBUG
        if let local = ProcessInfo.processInfo.environment["FRIENDS_SERVER"] { return local }
        #endif
        return "https://steady.hxr.life"
    }
}

/// The Gemini key everyone shares, for people who haven't added their own.
///
/// It comes from Steady's server the first time an AI feature needs it, so it
/// isn't in the app, and changing it doesn't take an update. The request says
/// nothing about who's asking, and what someone asks Gemini never goes this
/// way: that goes straight from the phone to Google.
actor SharedGeminiKey {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// A key and when the server last gave it.
    struct Kept: Codable, Equatable { var key: String; var at: Date }

    /// Where it's kept between launches: the Keychain, or a test's own place.
    struct Vault: Sendable {
        var load: @Sendable () -> Kept?
        var save: @Sendable (Kept?) -> Void
    }

    static let maxAge: TimeInterval = 24 * 3600
    /// How long a refusal, or a server that's down, is left alone when there's
    /// already an answer to go on with.
    static let pause: TimeInterval = 5 * 60

    /// Replaced in tests.
    nonisolated(unsafe) static var shared = SharedGeminiKey()

    private let fetch: Fetch
    private let vault: Vault
    private let now: @Sendable () -> Date
    private var kept: Kept?
    private var loaded = false
    private var asking: Task<Result<String, Error>, Never>?
    private var quietUntil = Date.distantPast
    /// The server said it has no key to give.
    private var none = false
    /// A key Google turned down, and when, so one bad key isn't asked about
    /// again on every request.
    private var rejected: (key: String, at: Date)?

    init(fetch: @escaping Fetch = SharedGeminiKey.ask, vault: Vault = .keychain, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fetch = fetch
        self.vault = vault
        self.now = now
    }

    /// The shared key: today's, a new one, or failing that the last one.
    /// Throws `noKey` when there's never been one, and `offline` when that's
    /// because the phone has no connection.
    func key() async throws -> String {
        let kept = current
        if let kept, isFresh(kept) || now() < quietUntil { return kept.key }
        if none, now() < quietUntil { throw AIFoodEstimator.EstimatorError.noKey }
        switch await renew() {
        case .success(let key): return key
        case .failure(let error):
            if let last = current { return last.key }
            throw error
        }
    }

    /// Another key to try after Google turned `bad` down, or nil when the
    /// server has nothing newer.
    func replacement(for bad: String) async -> String? {
        // Someone else's request already found the new one.
        if let kept = current, kept.key != bad { return kept.key }
        if let rejected, rejected.key == bad, now().timeIntervalSince(rejected.at) < Self.pause { return nil }
        rejected = (bad, now())
        guard case .success(let key) = await renew(), key != bad else { return nil }
        return key
    }

    private var current: Kept? {
        if !loaded { kept = vault.load(); loaded = true }
        return kept
    }

    private func isFresh(_ kept: Kept) -> Bool {
        // A clock set back shouldn't keep an old key for years.
        (0..<Self.maxAge).contains(now().timeIntervalSince(kept.at))
    }

    /// Everyone who needs it at once shares one request.
    private func renew() async -> Result<String, Error> {
        if let asking { return await asking.value }
        let task = Task { await load() }
        asking = task
        defer { asking = nil }
        return await task.value
    }

    private func load() async -> Result<String, Error> {
        var request = URLRequest(url: URL(string: SteadyServer.origin + "/v1/ai/key")!, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        struct Reply: Decodable { let key: String }
        do {
            let (data, response) = try await fetch(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200, let key = Self.clean((try? JSONDecoder().decode(Reply.self, from: data))?.key) {
                kept = Kept(key: key, at: now())
                loaded = true
                none = false
                vault.save(kept)
                return .success(key)
            }
            quietUntil = now().addingTimeInterval(Self.pause)
            // Taken down on purpose, so the last one goes too.
            if status == 404 { none = true; kept = nil; loaded = true; vault.save(nil) }
            return .failure(AIFoodEstimator.EstimatorError.noKey)
        } catch {
            quietUntil = now().addingTimeInterval(Self.pause)
            let offline = [.notConnectedToInternet, .dataNotAllowed].contains((error as? URLError)?.code)
            return .failure(offline ? AIFoodEstimator.EstimatorError.offline : .noKey)
        }
    }

    /// Something shaped like a key, or nothing: it's about to go in a header.
    private static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), (10...200).contains(text.count),
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else { return nil }
        return text
    }

    /// No cookies, no cache on disk, nothing saved between requests.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static let ask: Fetch = { try await session.data(for: $0) }
}

extension SharedGeminiKey.Vault {
    /// On this phone only: not in backups, and not in iCloud Keychain. The
    /// share sheet is a separate app to the Keychain and keeps its own.
    static let keychain = SharedGeminiKey.Vault(
        load: {
            var ask = query
            ask[kSecReturnData as String] = true
            var out: AnyObject?
            guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
            return try? JSONDecoder().decode(SharedGeminiKey.Kept.self, from: data)
        },
        save: { kept in
            SecItemDelete(query as CFDictionary)
            guard let kept, let data = try? JSONEncoder().encode(kept) else { return }
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        })

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "steady.gemini.shared", kSecAttrAccount as String: "key"]
    }
}
