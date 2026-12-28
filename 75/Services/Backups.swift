import Foundation
import Observation
import SQLite3

/// Makes backups, by hand or once a day to a folder the person picked, and
/// puts one back.
@MainActor @Observable
final class Backups {
    static let shared = Backups()

    static let fileExtension = "steadybackup"
    private static let keep = 5

    private enum Keys {
        static let folder = "backup.folder"
        static let last = "backup.last"
    }

    private(set) var working = false
    /// Why the last automatic one didn't happen.
    private(set) var problem: String?
    private(set) var lastBackup: Date?
    private(set) var folderName: String?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private init() {
        lastBackup = defaults.object(forKey: Keys.last) as? Date
        folderName = folder()?.lastPathComponent
    }

    // MARK: Making one

    /// A backup in a temporary file, to hand to the share sheet.
    func make(password: String?) async throws -> URL {
        working = true
        defer { working = false }
        try PersistenceController.shared.container.mainContext.save()
        let settings = try Self.settings()
        let store = PersistenceController.storeURL()
        return try await Task.detached(priority: .userInitiated) {
            try Self.build(store: store, photos: photosDir(), settings: settings, password: password)
        }.value
    }

    nonisolated static func build(store: URL, photos: URL, settings: Data, password: String?, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // SQLite makes the copy, so it's whole even while the app writes.
        let copy = work.appendingPathComponent("Fitness.store")
        try copyDatabase(from: store, to: copy)
        try settings.write(to: work.appendingPathComponent("settings.plist"))

        var files: [(path: String, url: URL)] = [("Fitness.store", copy), ("settings.plist", work.appendingPathComponent("settings.plist"))]
        files += contents(of: photos).map { ("Photos/" + $0.path, $0.url) }
        // Where SwiftData keeps larger pictures, like those on your own exercises.
        files += contents(of: supportFolder(of: store)).map { ("Support/" + $0.path, $0.url) }

        let header = BackupArchive.Header(createdAt: now, appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                                          schemaVersion: PersistenceController.schemaVersion)
        let name = now.formatted(.iso8601.year().month().day().timeZone(separator: .omitted).dateSeparator(.dash))
        let out = fm.temporaryDirectory.appendingPathComponent("Steady \(String(name.prefix(10))).\(fileExtension)")
        try? fm.removeItem(at: out)
        try BackupArchive.write(files, header: header, password: password, to: out)
        return out
    }

    nonisolated static func supportFolder(of store: URL) -> URL {
        store.deletingLastPathComponent().appendingPathComponent(".\(store.deletingPathExtension().lastPathComponent)_SUPPORT")
    }

    private nonisolated static func contents(of folder: URL) -> [(path: String, url: URL)] {
        let root = folder.resolvingSymlinksInPath().path + "/"
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return all.compactMap { $0 as? URL }.compactMap { url in
            let path = url.resolvingSymlinksInPath().path
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, path.hasPrefix(root) else { return nil }
            return (String(path.dropFirst(root.count)), url)
        }
    }

    private nonisolated static func copyDatabase(from: URL, to: URL) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(from.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw BackupArchive.Problem.damaged }
        sqlite3_busy_timeout(db, 10_000)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "VACUUM INTO ?", -1, &statement, nil) == SQLITE_OK else { throw BackupArchive.Problem.damaged }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, to.path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_DONE else { throw BackupArchive.Problem.damaged }
    }

    // MARK: Settings

    /// How the app is set up. Left out: keys and sign-ins, what belongs to
    /// this phone or iCloud account, and notes the app keeps to itself.
    nonisolated static func belongsInBackup(_ key: String) -> Bool {
        let prefixes = ["ai.", "calendar.", "chart.", "dayplan.", "device.", "fasting.", "food.", "foodUnit.", "labs.", "liveactivity.",
                        "milestones.", "notify.", "privacy.", "reminder", "schedule.", "setup.", "sweat.", "theme.", "units.",
                        "weather.", "weightHistory.", "widget.", "workout", "water", "weighIn", "supplement", "lift."]
        let never = ["ai.gemini.key", "ai.grounding.cooldownUntil", "calendar.identifier", "calendar.sync", "widget.snapshot"]
        return prefixes.contains(where: key.hasPrefix) && !never.contains(key)
    }

    private static func settings() throws -> Data {
        func mine(_ store: UserDefaults?, _ domain: String) -> [String: Any] {
            (store?.persistentDomain(forName: domain) ?? [:]).filter { belongsInBackup($0.key) }
        }
        return try PropertyListSerialization.data(fromPropertyList: [
            "app": mine(.standard, Bundle.main.bundleIdentifier ?? ""),
            "group": mine(UserDefaults(suiteName: appGroupID), appGroupID)
        ], format: .binary, options: 0)
    }

    // MARK: Once a day

    /// Remember the folder, which iOS lets the app back into later. These are
    /// always locked: they're made unasked, and may land in someone's cloud.
    func choose(_ url: URL, password: String) throws {
        guard !password.isEmpty else { throw BackupArchive.Problem.needsPassword }
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        defaults.set(try url.bookmarkData(), forKey: Keys.folder)
        BackupPassword.save(password)
        guard BackupPassword.load() == password else {
            defaults.removeObject(forKey: Keys.folder)
            throw BackupArchive.Problem.needsPassword
        }
        folderName = url.lastPathComponent
        problem = nil
    }

    func stopAutomatic() {
        defaults.removeObject(forKey: Keys.folder)
        folderName = nil
        problem = nil
        BackupPassword.clear()
    }

    private func folder() -> URL? {
        guard let data = defaults.data(forKey: Keys.folder) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale, url.startAccessingSecurityScopedResource() {
            if let fresh = try? url.bookmarkData() { defaults.set(fresh, forKey: Keys.folder) }
            url.stopAccessingSecurityScopedResource()
        }
        return url
    }

    /// Called as the app opens. Does nothing unless it's been a day.
    func backUpIfDue(now: Date = Date()) async {
        guard defaults.data(forKey: Keys.folder) != nil, !working, now.timeIntervalSince(lastBackup ?? .distantPast) > 20 * 3600,
              // Never a backup of the empty stand-in for a store that won't open.
              PersistenceController.shared.recoveryNote == nil else { return }
        await backUpNow()
    }

    func backUpNow() async {
        guard let folder = folder() else {
            problem = "Steady can't find the backup folder any more. Choose it again."
            return
        }
        // Never an unlocked one in its place.
        guard let password = BackupPassword.load() else {
            problem = "The backup password isn't on this phone. Set it again to carry on."
            return
        }
        do {
            let made = try await make(password: password)
            try await Task.detached(priority: .utility) { try Self.deliver(made, to: folder) }.value
            lastBackup = Date()
            defaults.set(lastBackup, forKey: Keys.last)
            problem = nil
        } catch {
            problem = "The last backup didn't finish: \(error.localizedDescription)"
        }
    }

    /// Into the folder, then the oldest of ours beyond a handful go.
    nonisolated static func deliver(_ made: URL, to folder: URL) throws {
        let fm = FileManager.default
        let open = folder.startAccessingSecurityScopedResource()
        defer { if open { folder.stopAccessingSecurityScopedResource() } }
        defer { try? fm.removeItem(at: made) }
        // In place under another name first, so a copy cut off halfway never
        // replaces a good one.
        let to = folder.appendingPathComponent(made.lastPathComponent)
        let partial = folder.appendingPathComponent(".\(made.lastPathComponent).partial")
        try? fm.removeItem(at: partial)
        try fm.copyItem(at: made, to: partial)
        if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: partial) } else { try fm.moveItem(at: partial, to: to) }

        // Only files named exactly the way this names them.
        let ours = try fm.contentsOfDirectory(atPath: folder.path)
            .filter { $0.wholeMatch(of: /Steady \d{4}-\d{2}-\d{2}\.steadybackup/) != nil }.sorted(by: >)
        for old in ours.dropFirst(keep) { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
    }

    // MARK: Putting one back

    private nonisolated static var pending: URL {
        documentsURL().deletingLastPathComponent().appendingPathComponent("Library/Application Support/restore", isDirectory: true)
    }

    /// Unpack and check it. What's on the phone stays until the app next opens,
    /// because the database can't be swapped while it's in use.
    func prepareRestore(from url: URL, password: String?) async throws {
        working = true
        defer { working = false }
        let current = PersistenceController.schemaVersion
        try await Task.detached(priority: .userInitiated) {
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            guard try BackupArchive.header(of: url).schemaVersion <= current else { throw BackupArchive.Problem.newer }
            let staging = Self.pending.appendingPathExtension("staging")
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            do {
                try BackupArchive.read(url, password: password, into: staging)
                guard Self.isHealthy(staging.appendingPathComponent("Fitness.store")) else { throw BackupArchive.Problem.damaged }
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
            try? fm.removeItem(at: Self.pending)
            try fm.moveItem(at: staging, to: Self.pending)
        }.value
    }

    private nonisolated static func isHealthy(_ store: URL) -> Bool {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(store.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM ZPLAN", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { return false }
        return sqlite3_column_int(statement, 0) > 0
    }

    /// Every other copy of the data on this phone: what a restore replaced, any
    /// restore still waiting, and the copies made before an update.
    static func eraseOldCopies() { eraseOldCopies(beside: PersistenceController.storeURL(), pending: pending, documents: documentsURL()) }
    static func eraseOldCopies(beside store: URL, pending: URL, documents: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: pending)
        let folder = store.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name == "BeforeRestore" || name.hasPrefix("PreMigration-") {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        // From before the database moved to where the widgets can read it.
        guard documents.standardizedFileURL != folder.standardizedFileURL else { return }
        for suffix in ["", "-shm", "-wal"] { try? fm.removeItem(at: documents.appendingPathComponent(store.lastPathComponent + suffix)) }
    }

    static var restoreIsWaiting: Bool { FileManager.default.fileExists(atPath: pending.path) }

    /// Before the database opens. What was there is kept in `BeforeRestore`,
    /// and goes back if the swap fails partway.
    nonisolated static func finishRestoreIfWaiting(store: URL) {
        finishRestore(from: pending, store: store, photos: photosDir(), defaults: .standard, group: UserDefaults(suiteName: appGroupID))
    }

    nonisolated static func finishRestore(from pending: URL, store: URL, photos: URL, defaults: UserDefaults, group: UserDefaults?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: pending.appendingPathComponent("Fitness.store").path) else { return }
        let kept = store.deletingLastPathComponent().appendingPathComponent("BeforeRestore", isDirectory: true)
        try? fm.removeItem(at: kept)
        try? fm.createDirectory(at: kept, withIntermediateDirectories: true)

        let support = supportFolder(of: store)
        let current = ["", "-shm", "-wal"].map { URL(fileURLWithPath: store.path + $0) } + [support, photos]
        var moved: [(from: URL, to: URL)] = []
        do {
            for item in current where fm.fileExists(atPath: item.path) {
                let to = kept.appendingPathComponent(item.lastPathComponent)
                try fm.moveItem(at: item, to: to)
                moved.append((item, to))
            }
            try fm.moveItem(at: pending.appendingPathComponent("Fitness.store"), to: store)
            for (name, to) in [("Support", support), ("Photos", photos)] {
                let from = pending.appendingPathComponent(name)
                if fm.fileExists(atPath: from.path) { try fm.moveItem(at: from, to: to) }
            }
        } catch {
            for item in current { try? fm.removeItem(at: item) }
            for m in moved { try? fm.moveItem(at: m.to, to: m.from) }
            try? fm.removeItem(at: pending)
            return
        }
        if let data = try? Data(contentsOf: pending.appendingPathComponent("settings.plist")),
           let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]] {
            for (key, value) in all["app"] ?? [:] where belongsInBackup(key) { defaults.set(value, forKey: key) }
            for (key, value) in all["group"] ?? [:] where belongsInBackup(key) { group?.set(value, forKey: key) }
        }
        try? fm.removeItem(at: pending)
    }
}

/// The password automatic backups are locked with, kept in this phone's
/// Keychain so they can run without asking.
enum BackupPassword {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "com.hunter.seventyfivehard.backup",
                                               kSecAttrAccount as String: "password"]
    static func save(_ password: String) {
        clear()
        guard !password.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
    static func load() -> String? {
        var ask = query
        ask[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
