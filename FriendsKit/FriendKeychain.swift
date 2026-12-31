import Foundation
import Security

/// This person's keys and this phone's. `person` and `device` are IDs made
/// from them.
struct FriendSecrets: Codable, Equatable {
    var person: String
    var sign: Data
    /// Oldest first. Old ones still open what was sealed for them.
    var boxes: [Data]
    var device: Data
    var deviceBox: Data

    var signing: SignKey { get throws { try SignKey(rawRepresentation: sign) } }
    var boxKeys: [BoxKey] { boxes.compactMap { try? BoxKey(rawRepresentation: $0) } }
    var deviceKey: SignKey { get throws { try SignKey(rawRepresentation: device) } }
    var deviceBoxKey: BoxKey { get throws { try BoxKey(rawRepresentation: deviceBox) } }
    var deviceID: String { (try? deviceKey).map { Seal.id(of: $0.publicKey.rawRepresentation) } ?? "" }

    static func new() -> FriendSecrets {
        let sign = SignKey()
        return FriendSecrets(person: Seal.id(of: sign.publicKey.rawRepresentation), sign: sign.rawRepresentation, boxes: [BoxKey().rawRepresentation],
                             device: SignKey().rawRepresentation, deviceBox: BoxKey().rawRepresentation)
    }
}

/// The half of the keys that says who someone is, kept in iCloud Keychain for
/// people who use it, so a new iPhone has its friends.
struct PersonKeys: Codable, Equatable { var person: String; var sign: Data; var boxes: [Data] }

enum FriendKeychain {
    enum Problem: Error { case locked, refused(OSStatus) }

    private static let service = "com.hunter.seventyfivehard.friends"
    /// Shared with the notification extension.
    private static let group = Bundle.main.object(forInfoDictionaryKey: "FriendsKeychainGroup") as? String

    private static func query(_ account: String, synced: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecAttrSynchronizable as String: synced]
        if let group, !group.isEmpty, !group.hasPrefix(".") { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    /// Throws `locked` after a restart until the phone is first unlocked,
    /// when what's there can't be read. That isn't the same as nothing.
    static func read(_ account: String, synced: Bool = false) throws -> Data? {
        var q = query(account, synced: synced)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        switch SecItemCopyMatching(q as CFDictionary, &out) {
        case errSecSuccess: return out as? Data
        case errSecItemNotFound: return nil
        case errSecInteractionNotAllowed: throw Problem.locked
        case let other: throw Problem.refused(other)
        }
    }

    static func write(_ data: Data?, _ account: String, synced: Bool = false) throws {
        let q = query(account, synced: synced)
        guard let data else { SecItemDelete(q as CFDictionary); return }
        // Readable while locked: a message can arrive then.
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(q as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(q.merging(values) { _, new in new } as CFDictionary, nil) }
        if status != errSecSuccess { throw Problem.refused(status) }
    }

    static let device = "device", person = "person"

    static func secrets() throws -> FriendSecrets? { try read(device).flatMap { try? JSONDecoder().decode(FriendSecrets.self, from: $0) } }
}

/// What the notification extension needs to say who a message is from: a
/// small file, since the extension has little memory and can't load them all.
struct FriendsHandoff: Codable, Equatable {
    /// Every box key each person has had, oldest first.
    var keys: [String: [String]] = [:]
    var names: [String: String] = [:]
    var groups: [String: String] = [:]
    /// Notifications say who, not what.
    var hideText = false
    var closed = true
    var streaks = true

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.hunter.seventyfivehard")?.appendingPathComponent("friends-names.json")
    }
    static func load() -> FriendsHandoff {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(FriendsHandoff.self, from: $0) } ?? FriendsHandoff()
    }
    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func clear() { if let url { try? FileManager.default.removeItem(at: url) } }
}

/// The part of a push that's Steady's. `c` category, `i` item, `f` from,
/// `g` group, and when they fit, `b` box and `k` key.
struct FriendPush {
    var category: String
    var item: String?
    var from: String?
    var group: String?
    var box: Data?
    var wrap: Data?

    init?(_ userInfo: [AnyHashable: Any]) {
        guard let s = userInfo["steady"] as? [String: Any] else { return nil }
        category = s["c"] as? String ?? "message"
        item = s["i"] as? String
        from = s["f"] as? String
        group = s["g"] as? String
        box = Data(b64: s["b"] as? String)
        wrap = Data(b64: s["k"] as? String)
    }

    /// What it says, opened without the network. nil when it can't be.
    func open(_ secrets: FriendSecrets, keys: [String: [String]]) -> Data? {
        guard let item, let from, let box, let wrap else { return nil }
        return try? Seal.open(box: box, wrap: wrap, owner: from, item: item, me: secrets.person, mine: secrets.boxKeys, trusted: (keys[from] ?? []).compactMap { Data(b64: $0) })
    }
}
