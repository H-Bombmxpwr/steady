import CloudKit
import Foundation
import Observation
import UIKit
import UserNotifications

/// A friend, as last fetched: their iCloud user record name (stable per
/// container, opaque, not their Apple ID), what they share, and their photo.
struct Friend: Identifiable, Codable, Equatable {
    let id: String
    var status: FriendStatus
    var photo: Data?
    var zoneName: String
}

/// Friends over CloudKit sharing. Opt-in: nothing touches iCloud until the
/// person sets up a profile under Friends.
///
/// How it fits together:
/// - **My status** is one `Status` record in a private zone ("Social"), and
///   that zone is shared with a zone-wide `CKShare` whose link is the invite.
///   The share is read-only, so friends can see it and not change it.
/// - **Accepting** a friend's link puts their zone in my shared database.
///   Then, to make it mutual, I leave a `Handshake` in the public database
///   addressed to them, carrying my own link. Their app finds it (by push or
///   on next refresh) and accepts it automatically.
/// - **Cheers, nudges, challenge invites** are `Cheer` records in the public
///   database addressed to a friend, which their query subscription turns
///   into a push. Only messages from actual friends are shown in the app.
/// - **Challenges** live as `Challenge` records in the creator's zone, so
///   every participant can read them; scores come from everyone's history.
/// - Friend changes wake the app with a silent push on the shared database,
///   and `refresh()` compares old and new to post "closed every goal" and
///   streak notifications locally.
@MainActor @Observable
final class SocialService {
    static let shared = SocialService()

    static let containerID = "iCloud.com.hunter.seventyfivehard"

    enum Keys {
        static let enabled = "social.enabled"
        static let name = "social.name"
        static let shareGoals = "social.shareGoals"
        static let shareStreak = "social.shareStreak"
        static let notifyClosed = "social.notify.closed"
        static let notifyStreak = "social.notify.streak"
        static let notifyCheers = "social.notify.cheers"
        static let notifyNudges = "social.notify.nudges"
        static let subscriptionsVersion = "social.subscriptions.version"
        static let processedHandshakes = "social.handshakes.processed"
        static let nudged = "social.nudged"            // "friendID|dayKey"
        static let seenInbox = "social.inbox.seen"
    }

    private enum RecordType {
        static let status = "Status"
        static let challenge = "Challenge"
        static let handshake = "Handshake"
        static let cheer = "Cheer"
    }

    private static let zoneID = CKRecordZone.ID(zoneName: "Social", ownerName: CKCurrentUserDefaultName)
    private static let statusRecordName = "status"
    private static let subscriptionsVersionCurrent = 1

    // MARK: State

    private(set) var enabled = false
    private(set) var accountAvailable: Bool?
    private(set) var myID: String?
    private(set) var shareURL: URL?
    private(set) var friends: [Friend] = []
    private(set) var challenges: [Challenge] = []
    private(set) var inbox: [CheerMessage] = []
    /// A cheer or nudge that just arrived while the app is open, shown as an
    /// in-app banner instead of a system notification.
    var banner: CheerMessage?

    /// The newest message not yet seen on the Friends screen — the dashboard
    /// card previews it.
    var latestUnread: CheerMessage? {
        inbox.first { $0.sentAt > seenInboxAt }
    }

    /// People who accepted my invite but whose share I haven't joined yet,
    /// so they see me and I don't see them. Names when iCloud will give them.
    private(set) var waitingOn: [String] = []
    private(set) var myStatus: FriendStatus?
    private(set) var myPhoto: Data?
    private(set) var refreshing = false
    /// The last sync's trouble. Cleared by the next one that works.
    private(set) var lastError: String?
    /// Trouble with my own side (invite link, notifications). Outlives a
    /// good refresh, because friends loading doesn't mean they can see me.
    private(set) var setupProblem: String?
    var problem: String? { lastError ?? setupProblem }
    /// A friend's invite that arrived before this person set up a profile.
    var pendingInvite: CKShare.Metadata?
    /// The outcome of opening an invite link, shown as an alert so it's
    /// never silent: who you're now friends with, or exactly what failed.
    var inviteResult: String?

    var unreadCount: Int {
        inbox.filter { $0.sentAt > seenInboxAt }.count
    }
    /// Stored here, not read from defaults, so the unread badge clears the
    /// moment it changes.
    private var seenInboxAt = Date.distantPast

    private(set) var name = ""

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private lazy var container = CKContainer(identifier: Self.containerID)
    @ObservationIgnored private var publicDB: CKDatabase { container.publicCloudDatabase }
    @ObservationIgnored private var privateDB: CKDatabase { container.privateCloudDatabase }
    @ObservationIgnored private var sharedDB: CKDatabase { container.sharedCloudDatabase }
    @ObservationIgnored private var setUpDone = false
    /// Hosting that just failed (iCloud full, say) isn't retried on every
    /// publish and refresh.
    @ObservationIgnored private var retryHostingAt = Date.distantPast
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var publishSoonTask: Task<Void, Never>?
    /// What we last uploaded, so an unchanged day isn't re-sent.
    @ObservationIgnored private var lastPublished: FriendStatus?
    @ObservationIgnored private var cacheOwnerID: String?
    @ObservationIgnored private var photoDirty = false
    /// Friends whose invite we accepted but who don't have our link yet.
    @ObservationIgnored private var pendingHandshakes: Set<String> {
        get { Set(defaults.stringArray(forKey: "social.handshakes.pending") ?? []) }
        set { defaults.set(Array(newValue), forKey: "social.handshakes.pending") }
    }

    private init() {
        defaults.register(defaults: [
            Keys.shareGoals: true,
            Keys.shareStreak: true,
            Keys.notifyClosed: true,
            Keys.notifyStreak: true,
            Keys.notifyCheers: true,
            Keys.notifyNudges: true
        ])
        enabled = defaults.bool(forKey: Keys.enabled)
        name = defaults.string(forKey: Keys.name) ?? ""
        seenInboxAt = defaults.object(forKey: Keys.seenInbox) as? Date ?? .distantPast
        #if DEBUG
        if Self.demo { seedDemo(); return }
        #endif
        loadCache()
    }

    #if DEBUG
    /// `-seedFriends`: made-up friends and no iCloud, for UI tests and for
    /// working on the screen. Saves nothing.
    static let demo = ProcessInfo.processInfo.arguments.contains("-seedFriends")

    private func seedDemo() {
        enabled = true
        name = "Sam"
        myID = "me"
        shareURL = URL(string: "https://www.icloud.com/share/demo")
        let cal = Calendar.current
        let people: [(String, [Double], Int, Double)] = [("Riley", [1, 1, 1, 1], 21, 0.95), ("Jo", [1, 0.6, 1, 0.2], 4, 0.7),
                                                         ("Casey", [0.4, 0.3, 0.5, 0], 0, 0.45), ("Alex", [], 9, 0.6)]
        friends = people.enumerated().map { i, p in
            let goals = zip([DailyGoal.calories, .protein, .water, .workout], p.1).map { GoalProgress(goal: $0, progress: $1, met: $1 >= 1) }
            let history = Dictionary(uniqueKeysWithValues: (0..<35).map { d in
                (DayKey.string(cal.date(byAdding: .day, value: -d, to: Date())!), max(0, min(1, p.3 - Double((d * 7 + i) % 5) * 0.12)))
            })
            let day = p.1.isEmpty ? "" : DayKey.string(Date())
            return Friend(id: "f\(i)", status: FriendStatus(name: p.0, day: day, goals: goals, streak: p.2, history: history,
                                                           updatedAt: Date().addingTimeInterval(-600)), photo: nil, zoneName: "Social")
        }
        inbox = [CheerMessage(id: "c1", fromID: "f0", fromName: "Riley", kind: .cheer, text: "Crushing it 👏",
                              sentAt: Date().addingTimeInterval(-3000)),
                 CheerMessage(id: "c2", fromID: "f1", fromName: "Jo", kind: .nudge, text: "Water. Now. 💧",
                              sentAt: Date().addingTimeInterval(-9000))]
        challenges = [Challenge(id: "ch", creatorID: "me", participantIDs: ["me", "f0", "f1"], kind: .points,
                                start: DayKey.string(cal.date(byAdding: .day, value: -3, to: Date())!),
                                end: DayKey.string(cal.date(byAdding: .day, value: 4, to: Date())!), createdAt: Date())]
        seenInboxAt = .distantPast
    }
    #else
    static let demo = false
    #endif

    // MARK: Setup

    /// First run: profile in, zone and invite link created, subscriptions on.
    func enable(name: String, photo: Data?) async {
        setName(name)
        if let photo { setPhoto(photo) }
        defaults.set(true, forKey: Keys.enabled)
        enabled = true
        await setUp(retry: true)
        if let invite = pendingInvite {
            pendingInvite = nil
            await accept(invite)
        }
    }

    func setName(_ newName: String) {
        name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.demo else { return }
        defaults.set(name, forKey: Keys.name)
    }

    func setPhoto(_ data: Data?) {
        myPhoto = data.flatMap(Self.avatarJPEG)
        photoDirty = true
        saveCache()
    }

    /// Idempotent: safe to call on every launch. Three independent stages,
    /// so a problem in one never blocks the others:
    /// 1. **Identity** (signed into iCloud) — all that's needed to accept
    ///    invites, see friends, and send cheers.
    /// 2. **Hosting** (your zone + invite link) — writes to *your* iCloud, so
    ///    it fails when your storage is full; friends just can't see you yet.
    /// 3. **Subscriptions** (push) — without them, friends update on refresh.
    func setUp(retry: Bool = false) async {
        guard enabled, !Self.demo else { return }
        var problem: String?
        if myID == nil {
            do {
                let status = try await container.accountStatus()
                accountAvailable = status == .available
                guard status == .available else {
                    lastError = "Sign in to iCloud in Settings to use Friends."
                    return
                }
                let id = try await container.userRecordID().recordName
                myID = id
                // A different iCloud identity than the cache was written for
                // (another account, or Development ↔ Production): start clean.
                if let previous = cacheOwnerID, previous != id {
                    print("[Friends] iCloud identity changed — clearing cached friends")
                    friends = []; challenges = []; inbox = []
                    lastPublished = nil
                    setUpDone = false
                    shareURL = nil
                    defaults.removeObject(forKey: Keys.processedHandshakes)
                    defaults.removeObject(forKey: "social.handshakes.pending")
                    defaults.removeObject(forKey: Keys.subscriptionsVersion)
                }
                cacheOwnerID = id
                saveCache()
            } catch {
                lastError = Self.describe(error, during: "connecting to iCloud")
                return
            }
        }
        if !setUpDone {
            guard retry || Date() >= retryHostingAt else { return }
            do {
                let (zones, _) = try await privateDB.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.zoneID)], deleting: [])
                try zones.values.forEach { _ = try $0.get() }
                shareURL = try await ensureShare().url
                setUpDone = true
            } catch {
                retryHostingAt = Date().addingTimeInterval(300)
                problem = Self.describe(error, during: "setting up your invite link")
            }
        }
        do {
            try await ensureSubscriptions()
        } catch {
            problem = problem ?? Self.describe(error, during: "turning on friend notifications")
        }
        setupProblem = problem
    }

    private func ensureShare() async throws -> CKShare {
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: Self.zoneID)
        do {
            if let existing = try await privateDB.record(for: shareID) as? CKShare {
                return existing
            }
        } catch let error as CKError where error.code == .unknownItem {
            // No share yet — make one below.
        }
        let share = CKShare(recordZoneID: Self.zoneID)
        share[CKShare.SystemFieldKey.title] = "Be my Steady friend" as CKRecordValue
        // Anyone with the link can join — it's an invite you hand to someone,
        // like Fitness sharing. Read-only: friends see, they don't edit.
        share.publicPermission = .readOnly
        let (results, _) = try await privateDB.modifyRecords(saving: [share], deleting: [])
        switch results[share.recordID] {
        case .success(let saved as CKShare):
            return saved
        case .failure(let error as CKError) where error.code == .serverRecordChanged:
            // Already made on an earlier launch: use that one.
            if let server = error.serverRecord as? CKShare { return server }
            throw error
        case .failure(let error):
            throw error
        default:
            throw CKError(.internalError)
        }
    }

    private func ensureSubscriptions() async throws {
        guard let myID else { return }
        let version = defaults.integer(forKey: Keys.subscriptionsVersion)

        // Friends' zones changing: wake up quietly and diff.
        if version < Self.subscriptionsVersionCurrent {
            let shared = CKDatabaseSubscription(subscriptionID: "shared-db")
            let info = CKSubscription.NotificationInfo()
            info.shouldSendContentAvailable = true
            shared.notificationInfo = info
            try await Self.subscribe([shared], in: sharedDB)

            // Someone accepted my invite and sent theirs back.
            let handshake = CKQuerySubscription(recordType: RecordType.handshake,
                                                predicate: NSPredicate(format: "to == %@", myID),
                                                subscriptionID: "handshakes",
                                                options: [.firesOnRecordCreation, .firesOnRecordUpdate])
            let hsInfo = CKSubscription.NotificationInfo()
            hsInfo.alertLocalizationKey = "%1$@ is now your friend on Steady"
            hsInfo.alertLocalizationArgs = ["fromName"]
            hsInfo.shouldSendContentAvailable = true
            hsInfo.soundName = "default"
            handshake.notificationInfo = hsInfo
            try await Self.subscribe([handshake], in: publicDB)
            defaults.set(Self.subscriptionsVersionCurrent, forKey: Keys.subscriptionsVersion)
        }
        try await updateCheerSubscription()
    }

    /// Cheers arrive as pushes only while the person wants them.
    /// Cheers (and challenge invites) and nudges are separate pushes, each
    /// on its own switch in Friends settings. Filtering by `kind` needs a
    /// QUERYABLE index on `Cheer.kind` in the CloudKit schema.
    func updateCheerSubscription() async throws {
        guard !Self.demo, let myID else { return }
        var saving: [CKSubscription] = []
        var deleting: [CKSubscription.ID] = []

        if defaults.bool(forKey: Keys.notifyCheers) {
            saving.append(messageSubscription(
                id: "cheers",
                predicate: NSPredicate(format: "to == %@ AND kind IN %@", myID,
                                       [CheerMessage.Kind.cheer.rawValue, CheerMessage.Kind.challenge.rawValue])))
        } else {
            deleting.append("cheers")
        }
        if defaults.bool(forKey: Keys.notifyNudges) {
            saving.append(messageSubscription(
                id: "nudges",
                predicate: NSPredicate(format: "to == %@ AND kind == %@", myID, CheerMessage.Kind.nudge.rawValue)))
        } else {
            deleting.append("nudges")
        }
        try await Self.subscribe(saving, deleting: deleting, in: publicDB)
    }

    // CloudKit's batch calls only throw when the whole request fails. One
    // record refused comes back inside the results, so ignoring those counted
    // failures as successes. Everything that writes goes through these.

    private static func save(_ records: [CKRecord], deleting: [CKRecord.ID] = [], in db: CKDatabase,
                             savePolicy: CKModifyRecordsOperation.RecordSavePolicy = .ifServerRecordUnchanged) async throws {
        let (saved, deleted) = try await db.modifyRecords(saving: records, deleting: deleting, savePolicy: savePolicy)
        for result in saved.values { _ = try result.get() }
        for result in deleted.values { try ignoringMissing { try result.get() } }
    }

    private static func subscribe(_ subs: [CKSubscription], deleting: [CKSubscription.ID] = [], in db: CKDatabase) async throws {
        let (saved, deleted) = try await db.modifySubscriptions(saving: subs, deleting: deleting)
        for result in saved.values { _ = try result.get() }
        for result in deleted.values { try ignoringMissing { try result.get() } }
    }

    private static func deleteZones(_ ids: [CKRecordZone.ID], in db: CKDatabase) async throws {
        try await ignoringMissing {
            let (_, deleted) = try await db.modifyRecordZones(saving: [], deleting: ids)
            for result in deleted.values { try ignoringMissing { try result.get() } }
        }
    }

    /// Deleting something already gone is a success.
    private static func isMissing(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        return [.unknownItem, .zoneNotFound, .userDeletedZone].contains(code)
    }
    private static func ignoringMissing(_ work: () throws -> Void) throws {
        do { try work() } catch where isMissing(error) {}
    }
    private static func ignoringMissing(_ work: () async throws -> Void) async throws {
        do { try await work() } catch where isMissing(error) {}
    }

    private func messageSubscription(id: CKSubscription.ID, predicate: NSPredicate) -> CKQuerySubscription {
        let sub = CKQuerySubscription(recordType: RecordType.cheer, predicate: predicate,
                                      subscriptionID: id, options: [.firesOnRecordCreation])
        let info = CKSubscription.NotificationInfo()
        info.titleLocalizationKey = "%1$@"
        info.titleLocalizationArgs = ["fromName"]
        info.alertLocalizationKey = "%1$@"
        info.alertLocalizationArgs = ["text"]
        info.soundName = "default"
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info
        return sub
    }

    // MARK: Publishing my status

    /// Upload today's status if it changed. Cheap to call often.
    func publish(plan: Plan, profile: UserProfile) async {
        guard enabled, !Self.demo else { return }
        if !setUpDone { await setUp() }
        guard setUpDone, let myID else { return }   // can't host (e.g. storage full)
        let status = FriendStatus.build(plan: plan, profile: profile, name: name,
                                        shareGoals: defaults.bool(forKey: Keys.shareGoals),
                                        shareStreak: defaults.bool(forKey: Keys.shareStreak),
                                        challenges: challenges, myID: myID)
        myStatus = status
        guard !status.sameContent(as: lastPublished) || photoDirty else { return }
        let photo = myPhoto

        let record = CKRecord(recordType: RecordType.status,
                              recordID: CKRecord.ID(recordName: Self.statusRecordName, zoneID: Self.zoneID))
        record["ownerID"] = myID as CKRecordValue
        record["payload"] = (try? JSONEncoder().encode(status)) as CKRecordValue?
        var photoFile: URL?
        if let photo {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("social-avatar-\(UUID().uuidString).jpg")
            try? photo.write(to: url)
            photoFile = url
            record["photo"] = CKAsset(fileURL: url)
        } else {
            record["photo"] = nil
        }
        defer { if let photoFile { try? FileManager.default.removeItem(at: photoFile) } }

        do {
            try await Self.save([record], in: privateDB, savePolicy: .allKeys)
            lastPublished = status
            // Unless a newer photo was picked while this one uploaded.
            if myPhoto == photo { photoDirty = false }
            saveCache()
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// For settings that save as they change: one upload after the last edit,
    /// and it finishes even if the screen closes first.
    func publishSoon(plan: Plan, profile: UserProfile) {
        publishSoonTask?.cancel()
        publishSoonTask = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            // Its own task, so another edit cancels the wait, never the upload.
            Task { await publish(plan: plan, profile: profile) }
        }
    }

    /// Called as the app backgrounds: finish the upload before iOS suspends us.
    func publishInBackground(plan: Plan, profile: UserProfile) {
        guard enabled else { return }
        let app = UIApplication.shared
        var task: UIBackgroundTaskIdentifier = .invalid
        task = app.beginBackgroundTask(withName: "social.publish") { app.endBackgroundTask(task) }
        Task {
            await publish(plan: plan, profile: profile)
            app.endBackgroundTask(task)
        }
    }

    // MARK: Fetching

    /// Pull friends, challenges, handshakes, and the inbox. Posts local
    /// notifications for anything worth one.
    ///
    /// Runs in its own task: SwiftUI cancels the one belonging to a pull or a
    /// screen when either goes away, which used to stop a sync halfway. Callers
    /// arriving mid-refresh join it; `fresh` waits it out and goes again, for
    /// when something changed after it began.
    func refresh(fresh: Bool = false, retrySetup: Bool = false) async {
        guard enabled, !Self.demo else { return }
        if let refreshTask {
            await refreshTask.value
            if !fresh { return }
        }
        if let refreshTask { return await refreshTask.value }
        let task = Task {
            refreshing = true
            await performRefresh(retrySetup: retrySetup)
            refreshing = false
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// Everything the Friends screen needs, both ways.
    func sync(plan: Plan, profile: UserProfile, retrySetup: Bool = false) async {
        await Task {
            if retrySetup { await setUp(retry: true) }
            await publish(plan: plan, profile: profile)
            await refresh()
            // A workout challenge that just arrived means sharing those
            // numbers now; unchanged, this second publish is a no-op.
            await publish(plan: plan, profile: profile)
        }.value
    }

    private func performRefresh(retrySetup: Bool) async {
        // Seeing friends needs only an iCloud identity, not a working invite
        // link of your own. A step that failed is tried again here, or its
        // message would outlive the problem until the next launch.
        if myID == nil || !setUpDone || setupProblem != nil { await setUp(retry: retrySetup) }
        guard let myID else { return }

        do {
            await processHandshakes(myID: myID)
            if let shareURL {
                for ownerID in pendingHandshakes {
                    if (try? await sendHandshake(to: ownerID, myID: myID, shareURL: shareURL)) != nil {
                        pendingHandshakes.remove(ownerID)
                    }
                }
            }

            var fetched: [Friend] = []
            var allChallenges: [Challenge] = []
            let previous = Dictionary(friends.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let zones = try await sharedDB.allRecordZones().filter { $0.zoneID.ownerName != myID }
            // All at once: ten friends take as long as the slowest one.
            var loaded: [CKRecordZone.ID: Result<[CKRecord], Error>] = [:]
            await withTaskGroup(of: (CKRecordZone.ID, Result<[CKRecord], Error>).self) { group in
                for zone in zones {
                    let id = zone.zoneID
                    group.addTask { [self] in
                        do { return (id, .success(try await allRecords(in: id, of: sharedDB))) }
                        catch { return (id, .failure(error)) }
                    }
                }
                for await (id, result) in group { loaded[id] = result }
            }
            for zone in zones {
                // One friend's zone failing must not take everyone else's
                // with it: keep what we last saw for them and carry on.
                let records: [CKRecord]
                do {
                    records = try loaded[zone.zoneID]?.get() ?? []
                } catch {
                    print("[Friends] couldn't load \(zone.zoneID.ownerName): \(error)")
                    if let kept = previous[zone.zoneID.ownerName] { fetched.append(kept) }
                    continue
                }
                // A friend who hasn't published yet still shows up — by the
                // name on their iCloud share if we can read it — rather than
                // not at all.
                let hasStatus = records.contains { record in
                    record.recordType == RecordType.status && (record["payload"] as? Data)
                        .flatMap { try? JSONDecoder().decode(FriendStatus.self, from: $0) } != nil
                }
                if !hasStatus {
                    var share = records.compactMap { $0 as? CKShare }.first
                    if share == nil {
                        share = try? await sharedDB.record(
                            for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone.zoneID)) as? CKShare
                    }
                    let name = share?.owner.userIdentity.nameComponents
                        .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }
                        .flatMap { $0.isEmpty ? nil : $0 }
                    fetched.append(previous[zone.zoneID.ownerName] ?? Friend(
                        id: zone.zoneID.ownerName,
                        status: FriendStatus(name: name ?? "Friend", day: "", goals: [], streak: nil,
                                             history: [:], updatedAt: .distantPast),
                        photo: nil, zoneName: zone.zoneID.zoneName))
                }
                for record in records {
                    switch record.recordType {
                    case RecordType.status:
                        guard let data = record["payload"] as? Data,
                              let status = try? JSONDecoder().decode(FriendStatus.self, from: data) else { continue }
                        let photo = (record["photo"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
                        fetched.append(Friend(id: zone.zoneID.ownerName, status: status,
                                              photo: photo, zoneName: zone.zoneID.zoneName))
                    case RecordType.challenge:
                        if let c = Self.decodeChallenge(record), c.participantIDs.contains(myID) {
                            allChallenges.append(c)
                        }
                    default: break
                    }
                }
            }
            // With no zone of my own yet there are no challenges in it, and
            // that must not stop friends from showing.
            for record in setUpDone ? try await allRecords(in: Self.zoneID, of: privateDB) : []
            where record.recordType == RecordType.challenge {
                if let c = Self.decodeChallenge(record) { allChallenges.append(c) }
            }

            // Who has joined my share but isn't in my list yet?
            if setUpDone, let share = try? await ensureShare() {
                let friendIDs = Set(fetched.map(\.id))
                waitingOn = share.participants
                    .filter { $0.role != .owner && $0.acceptanceStatus == .accepted }
                    .filter { $0.userIdentity.userRecordID.map { !friendIDs.contains($0.recordName) } ?? true }
                    .map { p in
                        p.userIdentity.nameComponents
                            .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }
                            .flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
                    }
            }

            postEvents(old: friends, new: fetched)
            friends = fetched.sorted { $0.status.name.localizedCaseInsensitiveCompare($1.status.name) == .orderedAscending }
            challenges = allChallenges.sorted { $0.start > $1.start }
            let before = Set(inbox.map(\.id))
            inbox = try await fetchInbox(myID: myID)
            // Something new while the app is open: banner it in the app.
            let bannered = defaults.object(forKey: "social.banner.last") as? Date ?? .distantPast
            if UIApplication.shared.applicationState == .active,
               let newest = inbox.first(where: { !before.contains($0.id) && $0.sentAt > bannered }),
               !before.isEmpty || Date().timeIntervalSince(newest.sentAt) < 120 {
                banner = newest
                defaults.set(newest.sentAt, forKey: "social.banner.last")
            }
            lastError = nil
            saveCache()
        } catch {
            lastError = Self.describe(error)
        }
    }

    private func allRecords(in zoneID: CKRecordZone.ID, of db: CKDatabase) async throws -> [CKRecord] {
        var records: [CKRecord] = []
        var token: CKServerChangeToken?
        var more = true
        while more {
            let changes = try await db.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, result) in changes.modificationResultsByID {
                if case .success(let mod) = result { records.append(mod.record) }
            }
            token = changes.changeToken
            more = changes.moreComing
        }
        return records
    }

    private func fetchInbox(myID: String) async throws -> [CheerMessage] {
        let query = CKQuery(recordType: RecordType.cheer, predicate: NSPredicate(format: "to == %@", myID))
        // Page to the end before sorting. One page of 50 arrives in no
        // promised order, so past 50 messages new ones could go missing.
        var (results, cursor) = try await publicDB.records(matching: query, resultsLimit: 200)
        var pages = 1
        while let next = cursor, pages < 10 {
            let more = try await publicDB.records(continuingMatchFrom: next, resultsLimit: 200)
            results += more.matchResults
            cursor = more.queryCursor
            pages += 1
        }
        let friendIDs = Set(friends.map(\.id))
        return results.compactMap { _, result -> CheerMessage? in
            guard case .success(let r) = result,
                  let from = r["fromID"] as? String, friendIDs.contains(from) else { return nil }
            return CheerMessage(id: r.recordID.recordName,
                                fromID: from,
                                fromName: r["fromName"] as? String ?? "A friend",
                                kind: CheerMessage.Kind(rawValue: r["kind"] as? String ?? "") ?? .cheer,
                                text: r["text"] as? String ?? "",
                                sentAt: r.creationDate ?? .distantPast)
        }
        .sorted { $0.sentAt > $1.sentAt }
        .prefix(50).map { $0 }
    }

    func markInboxRead() {
        guard latestUnread != nil else { return }
        seenInboxAt = Date()
        guard !Self.demo else { return }
        defaults.set(seenInboxAt, forKey: Keys.seenInbox)
    }

    private func postEvents(old: [Friend], new: [Friend]) {
        let today = DayKey.string(Date())
        let notifyClosed = defaults.bool(forKey: Keys.notifyClosed)
        let notifyStreak = defaults.bool(forKey: Keys.notifyStreak)
        let previous = Dictionary(old.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        for friend in new {
            for event in SocialEvent.diff(old: previous[friend.id], new: friend.status, today: today) {
                // Named, not hashed: `hashValue` differs on every launch, so
                // the same event could notify twice.
                let key: String
                switch event {
                case .closedAllGoals:
                    guard notifyClosed else { continue }
                    key = "closed"
                case .streakMilestone(_, let days):
                    guard notifyStreak else { continue }
                    key = "streak-\(days)"
                }
                let content = UNMutableNotificationContent()
                content.title = event.title
                content.body = event.body
                content.sound = .default
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "social-\(friend.id)-\(today)-\(key)",
                                          content: content, trigger: nil))
            }
        }
    }

    // MARK: Invites

    /// Someone opened my friend's invite link on this device.
    func accept(_ metadata: CKShare.Metadata) async {
        guard enabled else {
            pendingInvite = metadata   // Friends shows the profile setup first
            return
        }
        print("[Friends] invite opened: participantStatus=\(metadata.participantStatus.rawValue)")
        if myID == nil || !setUpDone { await setUp(retry: true) }
        guard let myID else {
            inviteResult = lastError ?? "Couldn't reach iCloud to accept this invite. Try opening the link again."
            return
        }
        let ownerID = metadata.ownerIdentity.userRecordID?.recordName
        let ownerName = metadata.ownerIdentity.nameComponents
            .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }
            .flatMap { $0.isEmpty ? nil : $0 } ?? "your friend"
        guard ownerID != myID else {
            inviteResult = "That's your own invite link — send it to a friend to add them."
            return
        }
        do {
            // Accepting needs nothing of ours — not even a working invite
            // link — so it always happens first.
            if metadata.participantStatus != .accepted {
                _ = try await container.accept(metadata)
            }
        } catch {
            let message = Self.describe(error, during: "accepting the invite")
            lastError = message
            inviteResult = message
            return
        }
        // The mutual half: send them our link so they see us too. Without a
        // link (storage full, say) they'll get it on a later refresh.
        if let ownerID {
            if let shareURL {
                do {
                    try await sendHandshake(to: ownerID, myID: myID, shareURL: shareURL)
                    pendingHandshakes.remove(ownerID)
                } catch {
                    pendingHandshakes.insert(ownerID)
                    lastError = Self.describe(error, during: "sharing back with your friend")
                }
            } else {
                pendingHandshakes.insert(ownerID)
            }
        }
        await refresh(fresh: true)
        inviteResult = friends.contains { $0.id == ownerID }
            ? "You and \(ownerName) are now friends. 🎉"
            : "Invite accepted — \(ownerName) will show up in Friends as soon as their app syncs."
    }

    private func sendHandshake(to ownerID: String, myID: String, shareURL: URL) async throws {
        let record = CKRecord(recordType: RecordType.handshake,
                              recordID: CKRecord.ID(recordName: "hs-\(myID)-\(ownerID)"))
        record["to"] = ownerID as CKRecordValue
        record["fromID"] = myID as CKRecordValue
        record["fromName"] = name as CKRecordValue
        record["shareURL"] = shareURL.absoluteString as CKRecordValue
        try await Self.save([record], in: publicDB, savePolicy: .allKeys)
    }

    /// Accept the links of people who accepted mine — the mutual half.
    private func processHandshakes(myID: String) async {
        let query = CKQuery(recordType: RecordType.handshake, predicate: NSPredicate(format: "to == %@", myID))
        guard let (results, _) = try? await publicDB.records(matching: query, resultsLimit: 100) else { return }
        var processed = Set(defaults.stringArray(forKey: Keys.processedHandshakes) ?? [])
        for (_, result) in results {
            guard case .success(let r) = result,
                  let raw = r["shareURL"] as? String, let url = URL(string: raw) else { continue }
            let key = "\(r.recordID.recordName)@\(r.modificationDate?.timeIntervalSince1970 ?? 0)"
            guard !processed.contains(key) else { continue }
            do {
                let metadatas = try await container.shareMetadatas(for: [url])
                guard let result = metadatas[url] else { continue }
                let metadata = try result.get()
                if metadata.participantStatus != .accepted {
                    _ = try await container.accept(metadata)
                }
                // Only now: a failure above leaves it to try again next refresh.
                processed.insert(key)
            } catch {
                print("[Friends] couldn't join \(r["fromName"] as? String ?? "a friend")'s share yet: \(error)")
            }
        }
        defaults.set(Array(processed), forKey: Keys.processedHandshakes)
    }

    // MARK: Cheers & nudges

    /// Cheers and nudges together, per friend per day — plenty for a real
    /// conversation, a ceiling on spam.
    static let dailyMessageLimit = 30

    /// Messages sent to this friend today.
    func messagesSentToday(to friendID: String) -> Int {
        let key = "\(friendID)|\(DayKey.string(Date()))"
        return (defaults.stringArray(forKey: Keys.nudged) ?? []).filter { $0 == key }.count
    }

    func canMessage(_ friend: Friend) -> Bool {
        messagesSentToday(to: friend.id) < Self.dailyMessageLimit
    }

    /// nil when it went; otherwise what to tell the person.
    @discardableResult
    func send(_ kind: CheerMessage.Kind, text: String, to friendID: String) async -> String? {
        if Self.demo {
            try? await Task.sleep(for: .seconds(0.3))
            return nil
        }
        if myID == nil { await setUp() }
        guard let myID else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        guard messagesSentToday(to: friendID) < Self.dailyMessageLimit else {
            return "That's \(Self.dailyMessageLimit) messages to them today — save some for tomorrow."
        }
        let record = CKRecord(recordType: RecordType.cheer)
        record["to"] = friendID as CKRecordValue
        record["fromID"] = myID as CKRecordValue
        record["fromName"] = name as CKRecordValue
        record["kind"] = kind.rawValue as CKRecordValue
        record["text"] = text as CKRecordValue
        do {
            try await Self.save([record], in: publicDB)
            // Count it toward today's limit; older days' counts are dropped.
            let today = DayKey.string(Date())
            let kept = (defaults.stringArray(forKey: Keys.nudged) ?? []).filter { $0.hasSuffix(today) }
            defaults.set(kept + ["\(friendID)|\(today)"], forKey: Keys.nudged)
            return nil
        } catch {
            return Self.describe(error, during: "sending that")
        }
    }

    // MARK: Challenges

    /// nil when it started; otherwise what went wrong.
    func createChallenge(kind: Challenge.Kind, exercise: String? = nil, with friendIDs: [String],
                         start: Date, end: Date) async -> String? {
        if !setUpDone { await setUp(retry: true) }
        guard let myID, setUpDone else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        let challenge = Challenge(id: UUID().uuidString, creatorID: myID,
                                  participantIDs: [myID] + friendIDs, kind: kind,
                                  start: DayKey.string(start), end: DayKey.string(end), createdAt: Date(),
                                  exercise: kind == .liftPR ? exercise : nil)
        let record = CKRecord(recordType: RecordType.challenge,
                              recordID: CKRecord.ID(recordName: challenge.id, zoneID: Self.zoneID))
        record["payload"] = (try? JSONEncoder().encode(challenge)) as CKRecordValue?
        do {
            try await Self.save([record], in: privateDB)
            challenges.insert(challenge, at: 0)
            let span = "\(start.formatted(.dateTime.month(.abbreviated).day()))–\(end.formatted(.dateTime.month(.abbreviated).day()))"
            for id in friendIDs {
                // The challenge exists either way; they'll see it on their
                // next sync even if this push doesn't go.
                await send(.challenge, text: "Challenge: \(challenge.title), \(span). You in? 🏆", to: id)
            }
            saveCache()
            return nil
        } catch {
            return Self.describe(error, during: "starting the challenge")
        }
    }

    func deleteChallenge(_ challenge: Challenge) async -> String? {
        guard challenge.creatorID == myID else { return "Only whoever started a challenge can delete it." }
        do {
            try await Self.save([], deleting: [CKRecord.ID(recordName: challenge.id, zoneID: Self.zoneID)], in: privateDB)
            challenges.removeAll { $0.id == challenge.id }
            saveCache()
            return nil
        } catch {
            return Self.describe(error, during: "deleting the challenge")
        }
    }

    private static func decodeChallenge(_ record: CKRecord) -> Challenge? {
        (record["payload"] as? Data).flatMap { try? JSONDecoder().decode(Challenge.self, from: $0) }
    }

    // MARK: Removing

    /// Unfriend both ways: leave their share, and take them off mine.
    /// nil when done; otherwise what went wrong, and they stay on the list.
    func remove(_ friend: Friend) async -> String? {
        do {
            let theirZone = CKRecordZone.ID(zoneName: friend.zoneName, ownerName: friend.id)
            // Mine first: that's the half that stops them seeing you. Done the
            // other way round, a failure here left them watching unseen.
            if setUpDone {
                let share = try await ensureShare()
                let them = share.participants.filter { $0.userIdentity.userRecordID?.recordName == friend.id }
                if !them.isEmpty {
                    them.forEach(share.removeParticipant)
                    try await Self.save([share], in: privateDB)
                }
            }
            try await Self.deleteZones([theirZone], in: sharedDB)
            pendingHandshakes.remove(friend.id)
            friends.removeAll { $0.id == friend.id }
            saveCache()
            return nil
        } catch {
            return Self.describe(error, during: "removing \(friend.status.name)")
        }
    }

    /// Turn Friends off entirely: deleting the zone deletes the share, so
    /// every friend loses access at once.
    ///
    /// Returns what went wrong, if that couldn't be done. Friends then stays
    /// on: saying "off" while your goals were still shared would be a lie.
    func disable() async -> String? {
        guard !Self.demo else { return "Demo friends can't be turned off." }
        await refreshTask?.value
        do {
            try await Self.deleteZones([Self.zoneID], in: privateDB)
            for zone in (try? await sharedDB.allRecordZones()) ?? [] {
                _ = try? await sharedDB.modifyRecordZones(saving: [], deleting: [zone.zoneID])
            }
            _ = try? await publicDB.modifySubscriptions(saving: [], deleting: ["handshakes", "cheers", "nudges"])
            _ = try? await sharedDB.modifySubscriptions(saving: [], deleting: ["shared-db"])
        } catch {
            return "Friends is still on. " + Self.describe(error, during: "removing your profile from iCloud")
        }
        defaults.set(false, forKey: Keys.enabled)
        enabled = false
        defaults.removeObject(forKey: Keys.subscriptionsVersion)
        friends = []; challenges = []; inbox = []
        shareURL = nil; myStatus = nil; lastPublished = nil
        waitingOn = []; lastError = nil; setupProblem = nil
        setUpDone = false
        saveCache()
        return nil
    }

    // MARK: Remote notifications

    /// A CloudKit push (friend changed, handshake, cheer): refresh.
    static func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return false }
        await shared.refresh(fresh: true)
        return true
    }

    // MARK: Cache

    private struct Cache: Codable {
        var friends: [Friend]
        var challenges: [Challenge]
        var lastPublished: FriendStatus?
        var photo: Data?
        /// The iCloud user this cache belongs to. Development and Production
        /// give the same person different IDs, so a TestFlight build installed
        /// over an Xcode one sees a different ID — and must not reuse the
        /// other environment's friends or "already uploaded" state.
        var ownerID: String? = nil
    }

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("social-cache.json")
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        friends = cache.friends
        challenges = cache.challenges
        // For display only. Whether today is on the server is decided per
        // launch (`lastPublished` starts empty), so the first publish after
        // any launch — or any switch of environment — always uploads.
        myStatus = cache.lastPublished
        myPhoto = cache.photo
        cacheOwnerID = cache.ownerID
    }

    private func saveCache() {
        guard !Self.demo else { return }
        let cache = Cache(friends: friends, challenges: challenges, lastPublished: lastPublished,
                          photo: myPhoto, ownerID: myID ?? cacheOwnerID)
        try? JSONEncoder().encode(cache).write(to: Self.cacheURL, options: .atomic)
    }

    // MARK: Helpers

    /// Square-cropped 256 pt JPEG — small enough to sync on every change.
    static func avatarJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let side = min(image.size.width, image.size.height)
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2,
                          width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { _ in
            image.draw(in: CGRect(x: -crop.minX * 256 / side, y: -crop.minY * 256 / side,
                                  width: image.size.width * 256 / side, height: image.size.height * 256 / side))
        }
        return out.jpegData(compressionQuality: 0.8)
    }

    /// A readable message, plus the full error in the Xcode console — the
    /// bare "CKErrorDomain error N" is useless for figuring out what broke.
    private static func describe(_ error: Error, during step: String? = nil) -> String {
        print("[Friends] \(step ?? "error"): \(error)")
        guard let ck = error as? CKError else { return error.localizedDescription }
        switch ck.code {
        case .notAuthenticated: return "Sign in to iCloud in Settings to use Friends."
        case .networkUnavailable, .networkFailure: return "You're offline — friends will update when you're back."
        case .quotaExceeded:
            return "Your iCloud storage is full, so friends can't see your goals yet. You can still see friends who invite you — free up some iCloud space to share yours."
        default:
            // Partial failures hide the real reason one level down.
            let inner = (ck.partialErrorsByItemID?.values.first as? CKError) ?? ck
            let server = inner.userInfo[NSLocalizedDescriptionKey] as? String
                ?? (inner.userInfo["ServerErrorDescription"] as? String)
            let detail = server ?? "CloudKit error \(inner.code.rawValue)"
            return step.map { "Problem \($0): \(detail)" } ?? detail
        }
    }
}
