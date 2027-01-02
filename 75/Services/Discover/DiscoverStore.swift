import Foundation
import Observation

/// The feed on this phone: the last one downloaded, or the recipes that come
/// with the app.
@MainActor @Observable
final class DiscoverStore {
    static let shared = DiscoverStore()

    private(set) var feed: DiscoverFeed = .empty
    private(set) var isLoading = false
    /// Said on screen when the newest feed couldn't be had.
    private(set) var problem: String?

    /// Downloads the feed if it's older than `age`.
    func refresh(ifOlderThan age: TimeInterval = 3600) async {}
    func markSeen(_ id: String) {}
    var seen: [String: Date] { [:] }
}
