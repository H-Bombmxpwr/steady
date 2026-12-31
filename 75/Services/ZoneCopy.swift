import CloudKit
import Foundation

/// The part of a record this app reads.
struct ZoneRecord: Codable, Equatable {
    var name: String
    var type: String
    var payload: Data?
}

/// What's in one friend's zone, or mine, as of the last sync, with iCloud's
/// marker for that moment. The next sync asks only for what changed since.
///
/// Payloads are kept as they came, so a version that understands more of them
/// has nothing to download again.
struct ZoneCopy: Codable, Equatable {
    /// Goes up when what's kept from a record changes. An older copy is
    /// dropped and the zone read from the start.
    static let current = 1

    var format = Self.current
    private(set) var token: Data?
    private(set) var records: [String: ZoneRecord] = [:]

    /// Safe to add to, rather than starting over.
    var usable: Bool { format == Self.current && token != nil }

    /// One page of changes. When part of it couldn't be read, the marker is
    /// dropped: moving past it would lose that record until it next changed.
    mutating func apply(changed: [ZoneRecord], deleted: [String], token: Data?, complete: Bool = true) {
        for record in changed { records[record.name] = record }
        for name in deleted { records[name] = nil }
        self.token = complete ? token : nil
    }

    var all: [ZoneRecord] { records.values.sorted { $0.name < $1.name } }
}

/// Every zone's copy, for one iCloud identity.
struct ZoneCopies: Codable, Equatable {
    var ownerID: String?
    private var copies: [String: ZoneCopy] = [:]

    private static func key(_ id: CKRecordZone.ID) -> String { "\(id.ownerName)/\(id.zoneName)" }

    subscript(id: CKRecordZone.ID) -> ZoneCopy? {
        get { copies[Self.key(id)].flatMap { $0.usable ? $0 : nil } }
        set { copies[Self.key(id)] = newValue }
    }

    /// Everyone's records, by whose zone they're in.
    var byOwner: [String: [ZoneRecord]] {
        Dictionary(copies.compactMap { key, copy in key.firstIndex(of: "/").map { (String(key[..<$0]), copy.all) } }, uniquingKeysWith: +)
    }

    mutating func keepOnly(_ ids: [CKRecordZone.ID]) {
        let wanted = Set(ids.map(Self.key))
        copies = copies.filter { wanted.contains($0.key) }
    }

    /// Somebody else's copies are no use, and not theirs to see.
    static func load(from url: URL, ownerID: String?) -> ZoneCopies {
        guard let data = try? Data(contentsOf: url), let found = try? JSONDecoder().decode(ZoneCopies.self, from: data),
              ownerID != nil, found.ownerID == ownerID else { return ZoneCopies() }
        return found
    }
    func save(to url: URL) { try? JSONEncoder().encode(self).write(to: url, options: .atomic) }
}

extension CKServerChangeToken {
    var archived: Data? { try? NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: true) }
    static func unarchived(_ data: Data?) -> CKServerChangeToken? {
        data.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
    }
}
