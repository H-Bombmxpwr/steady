import CryptoKit
import Foundation

/// Recipes shared to Steady that aren't in the library yet.
///
/// The share sheet can be closed at any moment, so what was shared is written
/// here first and worked on second. The share sheet never opens the database:
/// a finished draft waits here too, and the app adds it.
///
/// One small file per recipe, in the App Group. Sharing the same post twice
/// finds the same file.
struct RecipeInbox: Sendable {
    struct Item: Codable, Identifiable, Equatable, Sendable {
        var id: String
        var receivedAt = Date()
        /// What was shared: a link, or text, or both.
        var input: String
        /// Set once it's been checked and saved in the share sheet.
        var finished: RecipeDraft?

        /// Something to call it before it's been read.
        var title: String {
            if let finished { return finished.trimmedName }
            let link = RecipeImporter.links(in: input).first
            let words = input.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
            let line = RecipeTextParser.title(words.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
            if line.contains(where: \.isLetter) { return line }
            return link.map { "From \(RecipeImporter.siteName($0))" } ?? "Shared recipe"
        }
    }

    let folder: URL

    static let shared = RecipeInbox(folder: (FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
        ?? FileManager.default.temporaryDirectory).appendingPathComponent("RecipeInbox", isDirectory: true))

    /// The same post always gets the same id: links lose the tracking bits
    /// Instagram adds for each person who shares.
    static func id(for input: String) -> String {
        var key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = RecipeImporter.links(in: input).first, var parts = URLComponents(url: link, resolvingAgainstBaseURL: false) {
            let tracking = ["igsh", "igshid", "si", "is_from_webapp", "sender_device", "web_id", "fbclid", "gclid"]
            parts.queryItems = parts.queryItems?.filter { !tracking.contains($0.name) && !$0.name.hasPrefix("utm_") }
            if parts.queryItems?.isEmpty ?? true { parts.query = nil }
            parts.fragment = nil
            parts.scheme = "https"
            parts.host = parts.host?.lowercased().replacingOccurrences(of: "www.", with: "")
            while parts.path.hasSuffix("/") { parts.path.removeLast() }
            key = parts.string ?? key
        }
        return SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private func url(_ id: String) -> URL { folder.appendingPathComponent(id).appendingPathExtension("json") }

    private func coordinate(writing url: URL, _ work: (URL) throws -> Void) throws {
        var outer: NSError?, inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &outer) { place in
            do { try work(place) } catch { inner = error }
        }
        if let error = outer ?? inner { throw error }
    }

    /// Keeps what was shared. Sharing it again leaves a finished draft alone.
    @discardableResult
    func receive(_ input: String) throws -> Item {
        let id = Self.id(for: input)
        if let have = item(id) { return have }
        let item = Item(id: id, input: input)
        try save(item)
        return item
    }

    func save(_ item: Item) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(item)
        try coordinate(writing: url(item.id)) {
            try data.write(to: $0, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func item(_ id: String) -> Item? {
        var found: Item?
        NSFileCoordinator().coordinate(readingItemAt: url(id), options: .withoutChanges, error: nil) { place in
            found = (try? Data(contentsOf: place)).flatMap { try? JSONDecoder().decode(Item.self, from: $0) }
        }
        return found
    }

    /// Newest first.
    func items() -> [Item] {
        let names = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return names.filter { $0.pathExtension == "json" }.compactMap { item($0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.receivedAt > $1.receivedAt }
    }

    func remove(_ id: String) {
        try? coordinate(writing: url(id)) { place in
            if FileManager.default.fileExists(atPath: place.path) { try FileManager.default.removeItem(at: place) }
        }
    }
}
