import CloudKit
import Foundation
import Observation
import UIKit

/// The Friends feed: posts people wrote, and everyone's reactions and
/// comments. What people did (goals, streaks, workouts) comes in their status.
@MainActor @Observable
final class FriendFeed {
    static let shared = FriendFeed()

    /// What one sync found.
    struct Fetched {
        var posts: [String: [FeedPost]] = [:]
        var answers: [String: FeedAnswers] = [:]
        var hasMine = false

        mutating func merge(_ other: Fetched) {
            posts.merge(other.posts) { mine, more in mine + more.filter { p in !mine.contains { $0.id == p.id } } }
            answers.merge(other.answers) { a, _ in a }
        }
        mutating func readPost(_ data: Data, from owner: String) {
            if let post = try? JSONDecoder().decode(FeedPost.self, from: data) { posts[owner, default: []].append(post) }
        }
        mutating func readAnswers(_ data: Data?, from owner: String) {
            if let data, let found = try? JSONDecoder().decode(FeedAnswers.self, from: data) { answers[owner] = found }
        }
    }

    private struct State: Codable {
        var posts: [String: [FeedPost]] = [:]
        var answers: [String: FeedAnswers] = [:]
        /// Items I've hidden, newest last.
        var hidden: [String] = []
        /// Items whose owner I've already told I reacted or commented.
        var told: [String] = []
    }

    private var state = State()
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// An answer of mine is still on its way up.
    @ObservationIgnored private var unsent = false
    @ObservationIgnored private let photos = NSCache<NSString, UIImage>()
    private var social: SocialService { .shared }
    private static let answersRecord = "feed"

    private init() {
        #if DEBUG
        if SocialService.demo { seedDemo(); return }
        #endif
        if let data = try? Data(contentsOf: Self.cacheURL), let saved = try? JSONDecoder().decode(State.self, from: data) { state = saved }
    }

    // MARK: Reading

    func items(me: FriendStatus?) -> [FeedItem] {
        var people = social.friends.map { (id: $0.id, status: $0.status) }
        if let me, let myID = social.myID { people.append((id: myID, status: me)) }
        return FeedItem.build(people: people, posts: state.posts, results: social.results, hidden: Set(state.hidden))
    }

    struct Reaction: Identifiable { let id: String; let name: String; let emoji: String }
    struct Comment: Identifiable { let id: String; let personID: String; let name: String; let text: String; let at: Date }

    private var people: [(id: String, name: String)] {
        (social.myID.map { [(id: $0, name: "You")] } ?? []) + social.friends.map { (id: $0.id, name: $0.status.name) }
    }

    func reactions(to item: FeedItem) -> [Reaction] {
        people.compactMap { p in
            state.answers[p.id]?.feedAnswers[item.id]?.emoji.map { Reaction(id: p.id, name: p.name, emoji: $0) }
        }
    }

    func comments(on item: FeedItem) -> [Comment] {
        people.flatMap { p in
            (state.answers[p.id]?.feedAnswers[item.id]?.comments ?? [])
                .map { Comment(id: $0.id, personID: p.id, name: p.name, text: $0.text, at: $0.at) }
        }.sorted { $0.at < $1.at }
    }

    func myReaction(to item: FeedItem) -> String? {
        social.myID.flatMap { state.answers[$0]?.feedAnswers[item.id]?.emoji }
    }

    // MARK: Writing

    /// nil when it's up; otherwise what went wrong.
    func post(_ text: String, photo: UIImage?) async -> String? {
        let post = FeedPost(postID: UUID().uuidString, text: text, at: Date(), hasPhoto: photo != nil)
        let me: String
        switch await social.readyToShare() {
        case .failure(let unready): return unready.reason
        case .success(let id): me = id
        }
        // Drawn again, which leaves behind where and when it was taken.
        let jpeg = photo.flatMap(Self.jpeg)
        if photo != nil, jpeg == nil { return "That photo couldn't be read. Try another one." }
        if !SocialService.demo {
            do { try await social.save(post, photo: jpeg) } catch { return SocialService.describe(error, during: "posting that") }
        }
        if let photo { photos.setObject(photo, forKey: post.id as NSString) }
        if let jpeg { try? jpeg.write(to: Self.photoURL(post.id)) }
        state.posts[me, default: []].append(post)
        saveCache()
        return nil
    }

    func delete(_ post: FeedPost) async -> String? {
        if !SocialService.demo {
            do { try await social.deletePayload(named: "post-\(post.id)") } catch {
                return SocialService.describe(error, during: "deleting that")
            }
        }
        if let me = social.myID { state.posts[me]?.removeAll { $0.id == post.id } }
        try? FileManager.default.removeItem(at: Self.photoURL(post.id))
        saveCache()
        return nil
    }

    func react(_ emoji: String?, to item: FeedItem) {
        change(item, tell: emoji.map { "Reacted \($0) to your update" }) { $0.react(emoji, to: item.id) }
    }

    func comment(_ text: String, on item: FeedItem) {
        change(item, tell: "Commented on your update 💬") { $0.comment(text, on: item.id) }
    }

    func removeComment(_ id: String, from item: FeedItem) {
        change(item, tell: nil) { $0.removeComment(id, from: item.id) }
    }

    private func change(_ item: FeedItem, tell: String?, _ edit: (inout FeedAnswers) -> Void) {
        guard let me = social.myID else { return }
        var mine = state.answers[me] ?? FeedAnswers()
        edit(&mine)
        mine.prune()
        state.answers[me] = mine
        saveCache()
        unsent = true
        guard !SocialService.demo else { return }
        saving?.cancel()
        saving = Task {
            // Tapping through a few reactions is one upload.
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            Task { await self.upload(telling: tell, about: item) }
        }
    }

    /// What went wrong sending the last reaction or comment.
    var problem: String?

    private func upload(telling text: String?, about item: FeedItem) async {
        guard let me = social.myID, let mine = state.answers[me] else { return }
        guard case .success = await social.readyToShare() else { return problem = "That hasn't been sent. Check your connection and try again." }
        do {
            try await social.savePayload(mine, named: Self.answersRecord)
            if state.answers[me] == mine { unsent = false }
        } catch {
            return problem = SocialService.describe(error, during: "sending that")
        }
        // One notification for each thing, however often I come back to it.
        // The words stay in the feed: a push goes through a public database.
        guard let text, item.ownerID != me, !state.told.contains(item.id), social.friends.contains(where: { $0.id == item.ownerID }) else { return }
        state.told = (state.told + [item.id]).suffix(300)
        saveCache()
        await social.send(.cheer, text: text, to: item.ownerID, topic: .post)
    }

    func hide(_ item: FeedItem) {
        state.hidden = (state.hidden + [item.id]).suffix(500)
        saveCache()
    }

    // MARK: Photos

    func photo(for post: FeedPost, from owner: String) async -> UIImage? {
        if let hit = photos.object(forKey: post.id as NSString) { return hit }
        var data = try? Data(contentsOf: Self.photoURL(post.id))
        if data == nil, !SocialService.demo {
            data = await social.postPhoto(post, from: owner)
            try? data?.write(to: Self.photoURL(post.id))
        }
        guard let data, let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        photos.setObject(image, forKey: post.id as NSString)
        return image
    }

    static func jpeg(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 1440 / longest)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.78)
    }

    /// In Caches: iOS may clear it, and it's fetched again.
    private static func photoURL(_ id: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("feed")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(id).jpg")
    }

    // MARK: Syncing

    func take(_ new: Fetched, myID: String) {
        var posts = new.posts, answers = new.answers
        // Not read this time isn't gone.
        if !new.hasMine { posts[myID] = state.posts[myID] }
        // The server's copy is this phone's own, so it's right unless an
        // answer hasn't been put there yet. iCloud's can lag behind.
        if let mine = state.answers[myID], unsent || !social.server.state.on || answers[myID] == nil { answers[myID] = mine }
        guard posts != state.posts || answers != state.answers else { return }
        state.posts = posts
        state.answers = answers
        saveCache()

        let old = Date().addingTimeInterval(-Double(FeedPost.keepDays) * 86400)
        let gone = (posts[myID] ?? []).filter { $0.at < old }
        if !gone.isEmpty { Task { for post in gone { _ = await delete(post) } } }
    }

    /// People have new IDs, which are in posts' and answers' names too.
    func rename(_ ids: [String: String]) {
        state = SocialService.renamed(state, ids)
        saveCache()
    }

    func forget(_ id: String) {
        state.posts[id] = nil
        state.answers[id] = nil
        saveCache()
    }

    func reset() {
        state = State()
        photos.removeAllObjects()
        try? FileManager.default.removeItem(at: Self.photoURL("x").deletingLastPathComponent())
        saveCache()
    }

    private static var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("feed-cache.json")
    }

    private func saveCache() {
        guard !SocialService.demo else { return }
        try? JSONEncoder().encode(state).write(to: Self.cacheURL, options: .atomic)
    }

    #if DEBUG
    /// A reaction kept from before this launch.
    static func seedSaved(me: String) {
        var mine = FeedAnswers()
        mine.react("🔥", to: "f1|post-p1")
        try? JSONEncoder().encode(State(answers: [me: mine])).write(to: cacheURL, options: .atomic)
    }

    private func seedDemo() {
        let post = FeedPost(postID: "p1", text: "First 5K without stopping. Knees held up!", at: Date().addingTimeInterval(-2400), hasPhoto: false)
        state.posts = ["f1": [post]]
        var riley = FeedAnswers()
        riley.react("🔥", to: "f1|post-p1")
        riley.comment("Huge. Next one's on me", on: "f1|post-p1")
        state.answers = ["f0": riley]
    }
    #endif
}
