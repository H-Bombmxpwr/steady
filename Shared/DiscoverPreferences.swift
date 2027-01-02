import Foundation

/// What Discover remembers about a person. Lives inside
/// `FoodPlanningPreferences`, so it's on the phone and in backups, and nowhere
/// else.
struct DiscoverPreferences: Codable, Equatable {
    /// Whether blood results may change what Discover shows. Nobody's are used
    /// before they say so.
    enum BloodWork: String, Codable { case notAsked, on, off }

    var restaurants: [Restaurant] = []
    var bloodWork: BloodWork = .notAsked
    /// The date of the newest panel when they answered. A "no thanks" stands
    /// until there's a newer one.
    var bloodWorkAnsweredFor: Date?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        restaurants = (try? c.decodeIfPresent([Restaurant].self, forKey: .restaurants)) ?? nil ?? []
        bloodWork = (try? c.decodeIfPresent(BloodWork.self, forKey: .bloodWork)) ?? nil ?? .notAsked
        bloodWorkAnsweredFor = (try? c.decodeIfPresent(Date.self, forKey: .bloodWorkAnsweredFor)) ?? nil
    }
}

/// A place someone eats at. A chain has a name and nothing else; a local
/// place also has somewhere to be.
struct Restaurant: Codable, Hashable, Identifiable {
    var id: String { name.lowercased() + "|" + address }
    var name: String
    /// Empty for a chain.
    var address: String = ""
    /// Its town or neighbourhood, for looking up its menu. Never coordinates.
    var area: String = ""
    var isChain = true
    /// Kept in the list, left out of the feed.
    var isMuted = false
}
