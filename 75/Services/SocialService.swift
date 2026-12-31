import CloudKit
import CryptoKit
import Foundation
import Observation
import SwiftData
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
///   Anyone using the app could fetch one, so the text is sealed for the
///   friend's key whenever their version can open it (`MessageSeal`).
/// - **Reactions** are `Cheer` records too, at an address of their own.
/// - **Challenges** live as `Challenge` records in the creator's zone, so
///   every participant can read them; scores come from everyone's history.
/// - **Sent workouts, training invites, and answers** are `Challenge` records
///   too. That type is just an opaque payload in a zone friends can read, so
///   these need no new record type or index; older versions skip a payload
///   they can't decode. Answers sit in the answerer's zone, because nobody
///   can write to anyone else's.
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
        /// When sharing finished workouts was turned on; 0 while it's off.
        static let shareWorkoutsSince = "social.shareWorkouts.since"
        static let notifyClosed = "social.notify.closed"
        static let notifyStreak = "social.notify.streak"
        static let notifyCheers = "social.notify.cheers"
        static let notifyNudges = "social.notify.nudges"
        static let subscriptionsVersion = "social.subscriptions.version"
        static let processedHandshakes = "social.handshakes.processed"
        static let nudged = "social.nudged"            // "friendID|dayKey"
        static let seenInbox = "social.inbox.seen"
        static let milestones = "social.milestones"
        static let sentCount = "social.sentCount"
        static let muted = "social.muted"
        static let muteCoversPushes = "social.muted.pushes"
        static let readAt = "social.threads.read"
        static let announcesSealed = "social.sealed.pushes"
        /// Offers already acted on here, so a workout you've since deleted
        /// from your plan or library doesn't come back.
        static let handledOffers = "social.offers.handled"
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
    /// Workouts and training invites, mine and the ones sent to me.
    private(set) var offers: [FriendOffer] = []
    /// Answers by offer or challenge ID, then by who gave them (me included).
    private(set) var answers: [String: [String: FriendReply.Answer]] = [:]
    /// Perfect days in a row with each friend.
    private(set) var pairStreaks: [String: PairStreak] = [:]
    /// Finished challenges and rounds, newest first.
    private(set) var results: [ChallengeResult] = []
    /// What I've sent, newest last.
    private(set) var sent: [SentMessage] = []
    /// Reactions I've given, by message, and the ones friends gave, by friend
    /// and then message.
    private(set) var myReactions: [String: SentReaction] = [:]
    private(set) var theirReactions: [String: [String: String]] = [:]
    /// Keys each friend has published, newest last. A sealed message has to
    /// come from one of them.
    private var friendKeys: [String: [Data]] = [:]
    /// The conversation on screen, which needs no banner.
    @ObservationIgnored var reading: String?
    /// Messages sent since this was counted, for the badge.
    private(set) var sentCount = 0
    /// Friends whose notifications are off.
    private(set) var muted: Set<String> = []
    /// Whether iCloud agreed to leave muted friends' messages out of what it
    /// pushes. Everything else is quiet either way.
    private(set) var muteCoversPushes = true
    /// When each conversation was last opened.
    private var readAt: [String: Date] = [:]
    /// Badges I've chosen to share, by `Milestone.id`.
    private(set) var sharedMilestones: [String] = []
    /// A cheer or nudge that just arrived while the app is open, shown as an
    /// in-app banner instead of a system notification.
    var banner: CheerMessage?

    /// A friend's notification that was just tapped. The tab view opens
    /// Friends for it, and Friends opens the message and clears it.
    struct Tapped: Equatable {
        let id = UUID()
        /// The `Cheer` record, when the notification was for a message.
        var messageID: String?
    }
    var tapped: Tapped?

    /// Ignores notifications that aren't about friends.
    func opened(_ request: UNNotificationRequest) {
        if let note = CKNotification(fromRemoteNotificationDictionary: request.content.userInfo) {
            tapped = Tapped(messageID: (note as? CKQueryNotification)?.recordID?.recordName)
        } else if request.identifier.hasPrefix("social-") {
            tapped = Tapped()
        }
    }

    /// The newest message not yet seen on the Friends screen — the dashboard
    /// card previews it.
    var latestUnread: CheerMessage? {
        inbox.first { $0.sentAt > seenInboxAt && !muted.contains($0.fromID) }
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
    /// Whether this phone belongs to whoever made Steady. Remembered from the
    /// last sign-in, so it holds with no signal.
    var isCreator: Bool { Creator.isCreator(myID ?? cacheOwnerID) }
    /// A friend's invite that arrived before this person set up a profile.
    var pendingInvite: CKShare.Metadata?
    /// The outcome of opening an invite link, shown as an alert so it's
    /// never silent: who you're now friends with, or exactly what failed.
    var inviteResult: String?

    var unreadCount: Int {
        inbox.filter { $0.sentAt > seenInboxAt && !muted.contains($0.fromID) }.count
    }
    /// Stored here, not read from defaults, so the unread badge clears the
    /// moment it changes.
    private var seenInboxAt = Date.distantPast
    /// What `seenInboxAt` was before Friends was opened, so the conversations
    /// that are new stay marked while you're looking at the list.
    private var seenOnOpening = Date.distantPast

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
    @ObservationIgnored private var publishWait = Debounce(most: 10)
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private var reactTask: Task<String?, Never>?
    @ObservationIgnored private var refreshedAt = Date.distantPast
    @ObservationIgnored private var refreshIsQuiet = false
    /// What's in each zone, so a sync only downloads what's new.
    @ObservationIgnored private var zones = ZoneCopies()
    /// What we last uploaded, so an unchanged day isn't re-sent.
    @ObservationIgnored private var lastPublished: FriendStatus?
    /// The same from before this launch.
    @ObservationIgnored private var cachedProfile: FriendStatus?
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
        seenOnOpening = seenInboxAt
        sharedMilestones = defaults.stringArray(forKey: Keys.milestones) ?? []
        sentCount = defaults.integer(forKey: Keys.sentCount)
        muted = Set(defaults.stringArray(forKey: Keys.muted) ?? [])
        muteCoversPushes = defaults.object(forKey: Keys.muteCoversPushes) as? Bool ?? true
        readAt = defaults.dictionary(forKey: Keys.readAt) as? [String: Date] ?? [:]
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
        challenges.append(Challenge(id: "steps", creatorID: "f0", participantIDs: ["me", "f0"], kind: .steps,
                                    start: DayKey.string(cal.date(byAdding: .day, value: -9, to: Date())!),
                                    end: DayKey.string(cal.date(byAdding: .day, value: -3, to: Date())!), createdAt: Date(),
                                    repeats: .weekly))
        friends[0].status.steps = Dictionary(uniqueKeysWithValues: (0..<14).map {
            (DayKey.string(cal.date(byAdding: .day, value: -$0, to: Date())!), 8200)
        })
        friends[0].status.milestones = ["streak14", "tracked30", "workouts50", "lifted100000", "perfect7", "recipes5"]
        sent = [SentMessage(id: "s1", to: "f0", kind: .cheer, text: "Nice ride this morning!", sentAt: Date().addingTimeInterval(-4000))]
        let push = WorkoutPreset(name: "Riley's Push Day", defaultMinutes: 50, category: .strength)
        push.exercises = [PresetExercise(name: "Bench Press", sets: 4, reps: 6), PresetExercise(name: "Overhead Press", orderIndex: 1)]
        offers = [FriendOffer(id: "o1", fromID: "f0", fromName: "Riley", to: ["me"], createdAt: Date(), name: push.name, minutes: 50,
                              category: "strength", intensity: "moderate", workout: SharedWorkout(push, weights: false, notes: false)),
                  FriendOffer(id: "o2", fromID: "f1", fromName: "Jo", to: ["me"], createdAt: Date(), name: "Easy Run", minutes: 40,
                              category: "cardio", intensity: "easy", startsAt: Date().addingTimeInterval(86400))]
        results = [ChallengeResult(challengeID: "steps", title: "Most steps",
                                   start: DayKey.string(cal.date(byAdding: .day, value: -9, to: Date())!),
                                   end: DayKey.string(cal.date(byAdding: .day, value: -3, to: Date())!),
                                   winnerIDs: ["f0"], winnerNames: ["Riley"], score: "57,400 steps", participantIDs: ["me", "f0"], kind: .steps),
                   ChallengeResult(challengeID: "old", title: "Most workouts", start: DayKey.string(cal.date(byAdding: .day, value: -20, to: Date())!),
                                   end: DayKey.string(cal.date(byAdding: .day, value: -14, to: Date())!),
                                   winnerIDs: ["me"], winnerNames: ["Sam"], score: "5 workouts", participantIDs: ["me", "f0"], kind: .workoutCount)]
        pairStreaks = ["f0": PairStreak(start: DayKey.string(cal.date(byAdding: .day, value: -4, to: Date())!),
                                        through: DayKey.string(Date()))]
        seenInboxAt = .distantPast
        for i in friends.indices { friends[i].status.coachKey = Data(repeating: UInt8(i), count: 32) }
        // Riley's up to date; everyone else is on the version before.
        friends[0].status.chat = FriendStatus.chatAnnounces
        inbox[0].sealed = true
        sent[0].sealedFor = Data()
        theirReactions = ["f0": ["s1": "🔥"]]
        friends[0].status.moments = [
            FeedMoment(id: "workout-1", kind: FeedMoment.workout, at: Date().addingTimeInterval(-5400), name: "Push Day", number: 52, category: "strength"),
            FeedMoment(id: "streak-21", kind: FeedMoment.streak, at: Date().addingTimeInterval(-90000), number: 21)]
        friends[2].status.moments = [
            FeedMoment(id: "workout-2", kind: FeedMoment.workout, at: Date().addingTimeInterval(-100_000), name: "Easy Ride", number: 65, category: "cardio")]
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
                    friends = []; challenges = []
                    offers = []; answers = [:]; pairStreaks = [:]; results = []
                    forgetMessages()
                    zones = ZoneCopies()
                    CoachDesk.shared.reset()
                    FriendFeed.shared.reset()
                    lastPublished = nil
                    cachedProfile = nil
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
        var covered = try await subscribe(to: Self.plainPushes, myID: myID)
        // Until iCloud takes these, friends aren't told to seal what they
        // send here: it would arrive without a sound.
        var announces = true
        do {
            let sealed = try await subscribe(to: Self.sealedPushes, myID: myID)
            covered = covered && sealed
        } catch where Self.isRefusal(error) { announces = false }
        defaults.set(announces, forKey: Keys.announcesSealed)
        muteCoversPushes = covered
        defaults.set(covered, forKey: Keys.muteCoversPushes)
    }

    /// One push subscription for messages.
    private struct MessagePush {
        let id: String
        /// The switch in Friends settings that it goes by.
        let setting: String
        let kinds: [String]
        /// nil to show the message itself.
        var alert: String?
    }
    private static let plainPushes = [
        MessagePush(id: "cheers", setting: Keys.notifyCheers, kinds: [CheerMessage.Kind.cheer.rawValue, CheerMessage.Kind.challenge.rawValue]),
        MessagePush(id: "nudges", setting: Keys.notifyNudges, kinds: [CheerMessage.Kind.nudge.rawValue])]
    /// iCloud can't open these, so the notification only says one came.
    private static let sealedPushes = [
        MessagePush(id: "sealed", setting: Keys.notifyCheers, kinds: [MessageSeal.kind(for: .cheer)], alert: "New message"),
        MessagePush(id: "sealed-nudges", setting: Keys.notifyNudges, kinds: [MessageSeal.kind(for: .nudge)], alert: "New nudge")]

    /// iCloud saying no, rather than not being reached.
    private static func isRefusal(_ error: Error) -> Bool {
        guard let code = (error as? CKError)?.code else { return false }
        return ![.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy,
                 .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled].contains(code)
    }

    /// Whether muted friends were left out as asked.
    private func subscribe(to pushes: [MessagePush], myID: String) async throws -> Bool {
        /// What to save, asking for as much as `mute` and `replies` say.
        func wanted(mute: Bool, replies: Bool) -> [CKSubscription] {
            pushes.filter { defaults.bool(forKey: $0.setting) }.map { push in
                var parts = [NSPredicate(format: "to == %@", myID), NSPredicate(format: "kind IN %@", push.kinds)]
                if push.kinds.count == 1 { parts[1] = NSPredicate(format: "kind == %@", push.kinds[0]) }
                if mute { parts.append(NSPredicate(format: "NOT (fromID IN %@)", muted.sorted())) }
                let sub = messageSubscription(id: push.id, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: parts), alert: push.alert)
                if replies { sub.notificationInfo?.category = NotificationManager.friendCategory }
                return sub
            }
        }
        let deleting = pushes.filter { !defaults.bool(forKey: $0.setting) }.map(\.id)

        // Production may refuse a subscription shaped differently from the
        // ones deployed to it: leaving someone out needs a QUERYABLE index on
        // `Cheer.fromID`. Muting and reply buttons are extras: without them
        // the messages still have to arrive.
        var attempts = [(mute: false, replies: true), (mute: false, replies: false)]
        if !muted.isEmpty { attempts = [(true, true), (true, false)] + attempts }
        for (i, attempt) in attempts.enumerated() {
            do {
                try await Self.subscribe(wanted(mute: attempt.mute, replies: attempt.replies), deleting: deleting, in: publicDB)
                return attempt.mute || muted.isEmpty
            } catch {
                print("[Friends] subscription refused (mute \(attempt.mute), replies \(attempt.replies)): \(error)")
                if i == attempts.count - 1 { throw error }
            }
        }
        return false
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

    private func messageSubscription(id: CKSubscription.ID, predicate: NSPredicate, alert: String?) -> CKQuerySubscription {
        let sub = CKQuerySubscription(recordType: RecordType.cheer, predicate: predicate,
                                      subscriptionID: id, options: [.firesOnRecordCreation])
        let info = CKSubscription.NotificationInfo()
        info.titleLocalizationKey = "%1$@"
        info.titleLocalizationArgs = ["fromName"]
        if let alert {
            info.alertBody = alert
        } else {
            info.alertLocalizationKey = "%1$@"
            info.alertLocalizationArgs = ["text"]
        }
        info.soundName = "default"
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info
        return sub
    }

    // MARK: Publishing my status

    /// Upload today's status if it changed. Cheap to call often.
    ///
    /// One at a time: two at once could land in the wrong order and leave
    /// friends looking at the older one.
    func publish(plan: Plan, profile: UserProfile) async {
        guard enabled, !Self.demo else { return }
        let previous = publishTask
        let task = Task {
            await previous?.value
            await performPublish(plan: plan, profile: profile)
        }
        publishTask = task
        await task.value
    }

    private func performPublish(plan: Plan, profile: UserProfile) async {
        if !setUpDone { await setUp() }
        guard setUpDone, let myID, CoachKey.ready else { return }   // can't host (e.g. storage full)
        await loadSteps()
        var status = FriendStatus.build(plan: plan, profile: profile, name: name,
                                        shareGoals: defaults.bool(forKey: Keys.shareGoals),
                                        shareStreak: defaults.bool(forKey: Keys.shareStreak),
                                        challenges: joinedChallenges, myID: myID,
                                        steps: steps, milestones: sharedMilestones, badgeDates: BadgeBook.dates,
                                        coachKey: CoachKey.mine.publicKey.rawRepresentation, workoutsSince: workoutsSince)
        status.chat = defaults.bool(forKey: Keys.announcesSealed) ? FriendStatus.chatAnnounces : FriendStatus.chatOpens
        status.photoTag = myPhoto.map { SHA256.hash(data: $0).prefix(8).map { String(format: "%02x", $0) }.joined() }
        myStatus = status
        await CoachDesk.shared.publishReport(plan: plan)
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

    /// Finished workouts friends may see are the ones from here on.
    var workoutsSince: Date? {
        let since = defaults.double(forKey: Keys.shareWorkoutsSince)
        return since > 0 ? Date(timeIntervalSince1970: since) : nil
    }

    /// Challenges my numbers may go into: a steps or miles one someone else
    /// started shares nothing until I join it.
    var joinedChallenges: [Challenge] {
        challenges.filter { !needsMyAnswer($0) }
    }

    func needsMyAnswer(_ challenge: Challenge) -> Bool {
        guard challenge.kind.asksToJoin, let myID, challenge.creatorID != myID else { return false }
        return answers[challenge.id]?[myID] != .yes
    }

    /// Steps by `DayKey`, only read while a steps challenge wants them.
    /// Health can't be read while the phone is locked, so days it doesn't
    /// return keep the number they had.
    private(set) var steps: [String: Int] = [:]
    private func loadSteps() async {
        guard joinedChallenges.contains(where: { $0.kind == .steps }) else { return }
        if steps.isEmpty { steps = myStatus?.steps ?? [:] }
        let read = await HealthKitService.shared.dailySteps(days: FriendStatus.historyDays)
        for (date, count) in read { steps[DayKey.string(date)] = count }
    }

    func setMilestone(_ id: String, shared: Bool) {
        sharedMilestones.removeAll { $0 == id }
        if shared { sharedMilestones.append(id) }
        guard !Self.demo else { return }
        defaults.set(sharedMilestones, forKey: Keys.milestones)
    }

    static let shareNewBadgesKey = "social.shareNewBadges"
    /// Badges just earned go to friends too, if that's what they chose.
    func shareNew(_ badges: [Milestone]) {
        guard enabled, defaults.bool(forKey: Self.shareNewBadgesKey) else { return }
        for badge in badges where badge.canShare { setMilestone(badge.id, shared: true) }
    }

    /// Something was saved. Friends see it a few seconds after the last
    /// change, or after ten if the changes keep coming.
    func logChanged(plan: Plan, profile: UserProfile) { publishSoon(plan: plan, profile: profile, after: 3) }

    /// For settings that save as they change: one upload after the last edit,
    /// and it finishes even if the screen closes first.
    func publishSoon(plan: Plan, profile: UserProfile, after wait: TimeInterval = 0.8) {
        guard enabled, !Self.demo else { return }
        publishSoonTask?.cancel()
        let due = publishWait.due(after: wait)
        publishSoonTask = Task {
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            publishWait.ran()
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

    /// My profile as a friend's phone would load it: read back from iCloud,
    /// or the last upload when iCloud can't be reached.
    func publishedProfile(plan: Plan, profile: UserProfile) async -> (friend: Friend, live: Bool)? {
        if Self.demo {
            let status = FriendStatus.build(plan: plan, profile: profile, name: name, shareGoals: defaults.bool(forKey: Keys.shareGoals),
                                            shareStreak: defaults.bool(forKey: Keys.shareStreak),
                                            milestones: ["streak14", "workouts50"], workoutsSince: .distantPast)
            return (Friend(id: "me", status: status, photo: nil, zoneName: "Social"), true)
        }
        await publish(plan: plan, profile: profile)
        guard let id = myID ?? cacheOwnerID else { return nil }
        let recordID = CKRecord.ID(recordName: Self.statusRecordName, zoneID: Self.zoneID)
        if let record = try? await privateDB.record(for: recordID),
           let status = (record["payload"] as? Data).flatMap({ try? JSONDecoder().decode(FriendStatus.self, from: $0) }) {
            let photo = (record["photo"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
            return (Friend(id: id, status: status, photo: photo, zoneName: "Social"), true)
        }
        return (lastPublished ?? cachedProfile).map { (Friend(id: id, status: $0, photo: myPhoto, zoneName: "Social"), false) }
    }

    // MARK: Fetching

    /// Pull friends, challenges, handshakes, and the inbox. Posts local
    /// notifications for anything worth one.
    ///
    /// Runs in its own task: SwiftUI cancels the one belonging to a pull or a
    /// screen when either goes away, which used to stop a sync halfway. Callers
    /// arriving mid-refresh join it; `fresh` waits it out and goes again, for
    /// when something changed after it began.
    ///
    /// `quiet` is for checking every few seconds: no spinner, no message when
    /// one fails, and only what's likely to have changed.
    func refresh(fresh: Bool = false, retrySetup: Bool = false, quiet: Bool = false) async {
        guard enabled, !Self.demo else { return }
        if let refreshTask {
            // A quiet one looks at less, so it doesn't stand in for a full one.
            let enough = !fresh && (quiet || !refreshIsQuiet)
            await refreshTask.value
            if enough { return }
        }
        if let refreshTask { return await refreshTask.value }
        refreshIsQuiet = quiet
        let task = Task {
            refreshing = !quiet
            await performRefresh(retrySetup: retrySetup, quiet: quiet)
            refreshing = false
            refreshedAt = Date()
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// How often to look while Friends or a conversation is open.
    static let pollEvery: TimeInterval = 15

    /// Look again if nothing has since `pollEvery` ago. Two screens asking at
    /// once is still one look.
    func poll() async {
        guard Date().timeIntervalSince(refreshedAt) >= Self.pollEvery - 1 else { return }
        await refresh(quiet: true)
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

    private func performRefresh(retrySetup: Bool, quiet: Bool) async {
        // Seeing friends needs only an iCloud identity, not a working invite
        // link of your own. A step that failed is tried again here, or its
        // message would outlive the problem until the next launch.
        if myID == nil || (!quiet && (!setUpDone || setupProblem != nil)) { await setUp(retry: retrySetup) }
        guard let myID else { return }

        do {
            if !quiet { await processHandshakes(myID: myID) }
            if !quiet, let shareURL {
                for ownerID in pendingHandshakes {
                    if (try? await sendHandshake(to: ownerID, myID: myID, shareURL: shareURL)) != nil {
                        pendingHandshakes.remove(ownerID)
                    }
                }
            }

            var fetched: [Friend] = []
            var allChallenges: [Challenge] = []
            var allOffers: [FriendOffer] = []
            var allAnswers: [String: [String: FriendReply.Answer]] = [:]
            var coaching = CoachDesk.Fetched()
            var feed = FriendFeed.Fetched()
            let previous = Dictionary(friends.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let copiesBefore = self.zones
            let zones = try await sharedDB.allRecordZones().filter { $0.zoneID.ownerName != myID }
            self.zones.ownerID = myID
            self.zones.keepOnly(zones.map(\.zoneID) + [Self.zoneID])
            // All at once: ten friends take as long as the slowest one.
            var loaded: [CKRecordZone.ID: Result<[ZoneRecord], Error>] = [:]
            await withTaskGroup(of: (CKRecordZone.ID, Result<[ZoneRecord], Error>).self) { group in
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
                let records: [ZoneRecord]
                do {
                    records = try loaded[zone.zoneID]?.get() ?? []
                } catch {
                    print("[Friends] couldn't load \(zone.zoneID.ownerName): \(error)")
                    let owner = zone.zoneID.ownerName
                    if let kept = previous[owner] { fetched.append(kept) }
                    allOffers += offers.filter { $0.fromID == owner }
                    coaching.failed.insert(owner)
                    feed.failed.insert(owner)
                    for (id, given) in answers { if let a = given[owner] { allAnswers[id, default: [:]][owner] = a } }
                    continue
                }
                // A friend who hasn't published yet still shows up — by the
                // name on their iCloud share if we can read it — rather than
                // not at all.
                let hasStatus = records.contains { record in
                    record.type == RecordType.status && record.payload
                        .flatMap { try? JSONDecoder().decode(FriendStatus.self, from: $0) } != nil
                }
                if !hasStatus {
                    let share = try? await sharedDB.record(
                        for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone.zoneID)) as? CKShare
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
                    switch record.type {
                    case RecordType.status:
                        guard let data = record.payload else { continue }
                        guard let status = try? JSONDecoder().decode(FriendStatus.self, from: data) else {
                            feed.readPost(data, from: zone.zoneID.ownerName)
                            continue
                        }
                        let before = previous[zone.zoneID.ownerName]
                        var photo = before?.photo
                        if status.photoTag == nil || photo == nil || status.photoTag != before?.status.photoTag {
                            photo = await self.photo(of: CKRecord.ID(recordName: record.name, zoneID: zone.zoneID), in: sharedDB) ?? (status.photoTag == nil ? nil : photo)
                        }
                        fetched.append(Friend(id: zone.zoneID.ownerName, status: status,
                                              photo: photo, zoneName: zone.zoneID.zoneName))
                    case RecordType.challenge:
                        if let c = Self.decodeChallenge(record), c.participantIDs.contains(myID) {
                            allChallenges.append(c)
                        } else if let offer: FriendOffer = Self.payload(record), offer.fromID == zone.zoneID.ownerName,
                                  offer.to.contains(myID) {
                            allOffers.append(offer)
                        } else if let reply: FriendReply = Self.payload(record) {
                            allAnswers[reply.about, default: [:]][zone.zoneID.ownerName] = reply.answer
                        } else {
                            coaching.read(record.payload, from: zone.zoneID.ownerName)
                            feed.readAnswers(record.payload, from: zone.zoneID.ownerName)
                        }
                    default: break
                    }
                }
            }
            var mine: [(CKRecord.ID, FriendReply)] = []
            // With no zone of my own yet there are no challenges in it, and
            // that must not stop friends from showing.
            for record in setUpDone ? try await allRecords(in: Self.zoneID, of: privateDB) : [] {
                guard record.type == RecordType.challenge else {
                    if record.type == RecordType.status, let data = record.payload { feed.readPost(data, from: myID) }
                    continue
                }
                if let c = Self.decodeChallenge(record) { allChallenges.append(c) }
                else if let offer: FriendOffer = Self.payload(record) { allOffers.append(offer) }
                else if let reply: FriendReply = Self.payload(record) {
                    allAnswers[reply.about, default: [:]][myID] = reply.answer
                    mine.append((CKRecord.ID(recordName: record.name, zoneID: Self.zoneID), reply))
                } else {
                    coaching.readMine(record.payload)
                    feed.readAnswers(record.payload, from: myID)
                }
            }
            if self.zones != copiesBefore { self.zones.save(to: Self.zonesURL) }
            if setUpDone { await tidy(offers: allOffers.filter { $0.fromID == myID }, replies: mine, challenges: allChallenges) }
            // Whoever left a challenge is out of it for everyone.
            allChallenges = allChallenges.compactMap { challenge in
                var c = challenge
                c.participantIDs.removeAll { allAnswers[c.id]?[$0] == .no }
                return c.participantIDs.contains(myID) ? c : nil
            }

            // Who has joined my share but isn't in my list yet?
            if !quiet, setUpDone, let share = try? await ensureShare() {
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
            offers = allOffers.filter { $0.isCurrent() }.sorted { $0.createdAt > $1.createdAt }
            answers = allAnswers
            updateTogether(myID: myID)
            applyAcceptedSessions(myID: myID)
            coaching.hasMine = setUpDone
            await CoachDesk.shared.take(coaching, myID: myID)
            feed.hasMine = setUpDone
            await FriendFeed.shared.take(feed, myID: myID)
            noteKeys()
            let before = Set(inbox.map(\.id))
            // Extras: messages show whether or not these came.
            async let reactions = try? fetchReactions(myID: myID)
            inbox = try await fetchInbox(myID: myID)
            if let found = await reactions { theirReactions = found }
            // Something new while the app is open: banner it in the app.
            let bannered = defaults.object(forKey: "social.banner.last") as? Date ?? .distantPast
            if UIApplication.shared.applicationState == .active,
               let newest = inbox.first(where: { !before.contains($0.id) && $0.sentAt > bannered && !muted.contains($0.fromID) && $0.fromID != reading }),
               !before.isEmpty || Date().timeIntervalSince(newest.sentAt) < 120 {
                banner = newest
                defaults.set(newest.sentAt, forKey: "social.banner.last")
            }
            lastError = nil
            saveCache()
            if !quiet { await sealAgain(myID: myID) }
        } catch {
            let words = Self.describe(error)
            if !quiet { lastError = words }
        }
    }

    /// Streaks with friends, and challenges that have finished.
    private func updateTogether(myID: String) {
        guard let me = myStatus else { return }
        pairStreaks = Dictionary(uniqueKeysWithValues: friends.compactMap { friend in
            PairStreak.update(pairStreaks[friend.id], mine: me.history, theirs: friend.status.history).map { (friend.id, $0) }
        })
        let today = DayKey.string(Date())
        let people = [(id: myID, status: me)] + friends.map { (id: $0.id, status: $0.status) }
        // Replaced while the numbers are still there, since a friend's last
        // day can sync late; after that, what was recorded stands.
        for round in challenges.flatMap({ $0.recentRounds(today: today) }) {
            guard let result = ChallengeResult.of(round, people: people, today: today) else { continue }
            results.removeAll { $0.id == result.id }
            results.append(result)
        }
        results = Array(results.sorted { $0.end > $1.end }.prefix(60))
    }

    /// My own old offers and answers, once nobody needs them.
    private func tidy(offers: [FriendOffer], replies: [(CKRecord.ID, FriendReply)], challenges: [Challenge]) async {
        let now = Date()
        let live = Set(challenges.map(\.id))
        let stale = offers.filter { ($0.endsAt ?? $0.createdAt).addingTimeInterval(FriendOffer.keepDays * 86400) < now }
            .map { CKRecord.ID(recordName: "offer-\($0.id)", zoneID: Self.zoneID) }
            + replies.filter { !live.contains($0.1.about) && $0.1.at.addingTimeInterval(90 * 86400) < now }.map(\.0)
        guard !stale.isEmpty else { return }
        try? await Self.save([], deleting: stale, in: privateDB)
    }

    /// Everything in a zone, downloading only what changed since last time.
    private func allRecords(in zoneID: CKRecordZone.ID, of db: CKDatabase) async throws -> [ZoneRecord] {
        do {
            return try await catchUp(zones[zoneID] ?? ZoneCopy(), in: zoneID, of: db)
        } catch let error as CKError where error.code == .changeTokenExpired {
            // Away too long for iCloud to say what's new: from the start.
            zones[zoneID] = nil
            return try await catchUp(ZoneCopy(), in: zoneID, of: db)
        } catch where Self.isMissing(error) {
            zones[zoneID] = nil
            throw error
        }
    }

    private func catchUp(_ start: ZoneCopy, in zoneID: CKRecordZone.ID, of db: CKDatabase) async throws -> [ZoneRecord] {
        var copy = start
        var token = CKServerChangeToken.unarchived(copy.token)
        // A marker that can't be read back: what's here can't be built on.
        if token == nil { copy = ZoneCopy() }
        var complete = true
        var more = true
        while more {
            // Without the photos, which are fetched when they're needed.
            let changes = try await db.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: ["payload", "ownerID"])
            var changed: [ZoneRecord] = []
            for result in changes.modificationResultsByID.values {
                switch result {
                case .success(let mod):
                    changed.append(ZoneRecord(name: mod.record.recordID.recordName, type: mod.record.recordType, payload: mod.record["payload"] as? Data))
                case .failure: complete = false
                }
            }
            token = changes.changeToken
            copy.apply(changed: changed, deleted: changes.deletions.map(\.recordID.recordName), token: token?.archived, complete: complete)
            more = changes.moreComing
        }
        zones[zoneID] = copy
        return copy.all
    }

    /// The photo on a record, on its own.
    private func photo(of id: CKRecord.ID, in db: CKDatabase) async -> Data? {
        guard case .success(let record)? = try? await db.records(for: [id], desiredKeys: ["photo"])[id] else { return nil }
        return (record["photo"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
    }

    /// The photo on someone's post, or mine.
    func postPhoto(_ post: FeedPost, from owner: String) async -> Data? {
        let mine = owner == myID
        guard mine || friends.contains(where: { $0.id == owner }) else { return nil }
        let zone = mine ? Self.zoneID
            : CKRecordZone.ID(zoneName: friends.first { $0.id == owner }?.zoneName ?? "Social", ownerName: owner)
        return await photo(of: CKRecord.ID(recordName: "post-\(post.id)", zoneID: zone), in: mine ? privateDB : sharedDB)
    }

    /// A post is a `Status` record under its own name, the one type here
    /// that can hold a photo. Older versions skip what isn't a status.
    func save(_ post: FeedPost, photo: Data?) async throws {
        let record = CKRecord(recordType: RecordType.status, recordID: CKRecord.ID(recordName: "post-\(post.id)", zoneID: Self.zoneID))
        record["ownerID"] = (myID ?? "") as CKRecordValue
        record["payload"] = try JSONEncoder().encode(post) as CKRecordValue
        var file: URL?
        if let photo {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("post-\(post.id).jpg")
            try photo.write(to: url)
            file = url
            record["photo"] = CKAsset(fileURL: url)
        }
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        try await Self.save([record], in: privateDB, savePolicy: .allKeys)
    }

    /// Every message record sent to an address.
    private func cheers(to address: String) async throws -> [CKRecord] {
        let query = CKQuery(recordType: RecordType.cheer, predicate: NSPredicate(format: "to == %@", address))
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
        return results.compactMap { try? $0.1.get() }
    }

    private func fetchInbox(myID: String) async throws -> [CheerMessage] {
        let friendIDs = Set(friends.map(\.id))
        // Opening costs a little each, so only the ones that will show.
        return try await cheers(to: myID)
            .filter { friendIDs.contains($0["fromID"] as? String ?? "") }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            .prefix(300)
            .map { r in
                let from = r["fromID"] as? String ?? ""
                return CheerMessage.read(id: r.recordID.recordName, from: from, name: r["fromName"] as? String ?? "A friend",
                                         kind: r["kind"] as? String ?? "", text: r["text"] as? String ?? "",
                                         sentAt: r.creationDate ?? .distantPast, to: myID,
                                         mine: CoachKey.mine, trusted: friendKeys[from] ?? [])
            }
    }

    private func fetchReactions(myID: String) async throws -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        for r in try await cheers(to: MessageReaction.address(myID)) {
            let id = r.recordID.recordName
            guard let from = r["fromID"] as? String, let about = MessageReaction.message(in: id, by: from),
                  let body = MessageSeal.open(r["text"] as? String ?? "", from: from, to: myID, id: id,
                                              mine: CoachKey.mine, trusted: friendKeys[from] ?? []),
                  MessageReaction.valid(body.text) else { continue }
            out[from, default: [:]][about] = body.text
        }
        return out
    }

    /// Remember each friend's key, and the few before it.
    private func noteKeys() {
        for friend in friends {
            guard let key = friend.status.coachKey, friendKeys[friend.id]?.last != key else { continue }
            friendKeys[friend.id] = Array(((friendKeys[friend.id] ?? []).filter { $0 != key } + [key]).suffix(5))
        }
    }

    /// Seal what I've already sent: messages from before a friend's version
    /// could open sealed ones, and everything when one of us has a new key.
    /// Tried again on the next sync if it doesn't work.
    private func sealAgain(myID: String) async {
        guard CoachKey.ready else { return }
        let mine = CoachKey.mine
        for friend in friends where friend.status.canReact {
            guard let key = friend.status.coachKey else { continue }
            let pair = MessageSeal.pair(mine: mine, theirs: key)
            if friend.status.canSeal {
                let old = Array(sent.filter { $0.to == friend.id && $0.sealedFor != pair }.suffix(100))
                do { try await sealAgain(old, from: myID, to: friend.id, mine: mine, theirs: key) } catch {
                    print("[Friends] couldn't seal earlier messages: \(error)")
                }
            }
            for (message, reaction) in myReactions where reaction.to == friend.id && reaction.sealedFor != pair {
                do {
                    try await saveReaction(reaction.emoji, on: message, to: friend.id, theirs: key, myID: myID)
                    if myReactions[message]?.emoji == reaction.emoji { myReactions[message]?.sealedFor = pair }
                } catch { print("[Friends] couldn't seal a reaction again: \(error)") }
            }
        }
        saveCache()
    }

    private func sealAgain(_ old: [SentMessage], from myID: String, to friendID: String,
                           mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data) async throws {
        guard !old.isEmpty else { return }
        // Changed in place. Saving a record that has since gone would make a
        // new one, and notify them of an old message.
        let found = try await publicDB.records(for: old.map { CKRecord.ID(recordName: $0.id) })
        var records: [CKRecord] = []
        var done: [String] = []
        for message in old {
            switch found[CKRecord.ID(recordName: message.id)] {
            case .success(let record):
                record["text"] = try MessageSeal.seal(.init(kind: message.kind.rawValue, text: message.text), from: myID, to: friendID,
                                                      id: message.id, mine: mine, theirs: theirs) as CKRecordValue
                record["kind"] = MessageSeal.kind(for: message.kind) as CKRecordValue
                records.append(record)
            case .failure(let error) where Self.isMissing(error): done.append(message.id)
            default: break
            }
        }
        if !records.isEmpty {
            // One that's refused doesn't hold up the rest.
            let (saved, _) = try await publicDB.modifyRecords(saving: records, deleting: [], atomically: false)
            for (id, result) in saved where (try? result.get()) != nil { done.append(id.recordName) }
        }
        for i in sent.indices where done.contains(sent[i].id) { sent[i].sealedFor = MessageSeal.pair(mine: mine, theirs: theirs) }
    }

    func markInboxRead() {
        clearNotifications { note, request in
            // Updates about friends. Messages wait for their conversation.
            if request.identifier.hasPrefix("social-") { return true }
            guard let note else { return false }
            guard let id = (note as? CKQueryNotification)?.recordID?.recordName else { return true }
            return note.subscriptionID == "handshakes" || CheerMessage.topic(of: id) == .post
        }
        guard latestUnread != nil else { return }
        seenOnOpening = max(seenOnOpening, seenInboxAt)
        seenInboxAt = Date()
        guard !Self.demo else { return }
        defaults.set(seenInboxAt, forKey: Keys.seenInbox)
    }

    private func postEvents(old: [Friend], new: [Friend]) {
        let today = DayKey.string(Date())
        let notifyClosed = defaults.bool(forKey: Keys.notifyClosed)
        let notifyStreak = defaults.bool(forKey: Keys.notifyStreak)
        let previous = Dictionary(old.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        for friend in new where !muted.contains(friend.id) {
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
    func send(_ kind: CheerMessage.Kind, text: String, to friendID: String,
              topic: CheerMessage.Topic? = nil) async -> String? {
        let id = (topic.map { $0.rawValue + "-" } ?? "") + UUID().uuidString
        if Self.demo {
            try? await Task.sleep(for: .seconds(0.3))
            let sealed = friends.first { $0.id == friendID }?.status.canSeal == true
            keep(SentMessage(id: id, to: friendID, kind: kind, text: text, sentAt: Date(), sealedFor: sealed ? Data() : nil))
            return nil
        }
        if myID == nil { await setUp() }
        guard let myID else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        guard messagesSentToday(to: friendID) < Self.dailyMessageLimit else {
            return "That's \(Self.dailyMessageLimit) messages to them today — save some for tomorrow."
        }
        var sealedFor: Data?
        var written = (kind: kind.rawValue, text: text)
        if let status = friends.first(where: { $0.id == friendID })?.status, status.canSeal, let key = status.coachKey {
            // Never as plain text instead: the conversation says it's encrypted.
            guard CoachKey.ready, let sealed = try? MessageSeal.seal(.init(kind: kind.rawValue, text: text), from: myID, to: friendID,
                                                                     id: id, mine: CoachKey.mine, theirs: key) else {
                return "Couldn't encrypt that, so it wasn't sent. Try again in a moment."
            }
            written = (MessageSeal.kind(for: kind), sealed)
            sealedFor = MessageSeal.pair(mine: CoachKey.mine, theirs: key)
        }
        let record = CKRecord(recordType: RecordType.cheer, recordID: CKRecord.ID(recordName: id))
        record["to"] = friendID as CKRecordValue
        record["fromID"] = myID as CKRecordValue
        record["fromName"] = name as CKRecordValue
        record["kind"] = written.kind as CKRecordValue
        record["text"] = written.text as CKRecordValue
        do {
            try await Self.save([record], in: publicDB)
            // Count it toward today's limit; older days' counts are dropped.
            let today = DayKey.string(Date())
            let kept = (defaults.stringArray(forKey: Keys.nudged) ?? []).filter { $0.hasSuffix(today) }
            defaults.set(kept + ["\(friendID)|\(today)"], forKey: Keys.nudged)
            keep(SentMessage(id: id, to: friendID, kind: kind, text: text, sentAt: record.creationDate ?? Date(), sealedFor: sealedFor))
            return nil
        } catch {
            return Self.describe(error, during: "sending that")
        }
    }

    private func keep(_ message: SentMessage) {
        sent = Array((sent + [message]).suffix(SentMessage.most))
        // A challenge's note is the app talking.
        if message.kind != .challenge { sentCount += 1 }
        guard !Self.demo else { return }
        defaults.set(sentCount, forKey: Keys.sentCount)
        saveCache()
    }

    // MARK: Conversations

    func conversation(with friendID: String) -> [ThreadLine] {
        ThreadLine.between(friendID, received: inbox, sent: sent, mine: myReactions.mapValues(\.emoji), theirs: theirReactions[friendID] ?? [:])
    }

    /// Put an emoji on a message, or take mine off. nil when it went.
    func react(_ emoji: String?, to message: String, with friendID: String) async -> String? {
        let before = myReactions[message]
        if Self.demo {
            myReactions[message] = emoji.map { SentReaction(to: friendID, emoji: $0) }
            return nil
        }
        guard let myID, CoachKey.ready, let status = friends.first(where: { $0.id == friendID })?.status,
              status.canReact, let key = status.coachKey else { return "Couldn't send that reaction. Try again in a moment." }
        // Shown at once, and put back if it didn't go.
        myReactions[message] = emoji.map { SentReaction(to: friendID, emoji: $0, sealedFor: MessageSeal.pair(mine: CoachKey.mine, theirs: key)) }
        // In the order they were tapped, or an earlier one could win.
        let previous = reactTask
        let task = Task { () -> String? in
            _ = await previous?.value
            do {
                try await saveReaction(emoji, on: message, to: friendID, theirs: key, myID: myID)
                return nil
            } catch { return Self.describe(error, during: "sending that reaction") }
        }
        reactTask = task
        let problem = await task.value
        if problem != nil, myReactions[message]?.emoji == emoji { myReactions[message] = before }
        saveCache()
        return problem
    }

    private func saveReaction(_ emoji: String?, on message: String, to friendID: String, theirs: Data, myID: String) async throws {
        let id = CKRecord.ID(recordName: MessageReaction.recordName(by: myID, on: message))
        guard let emoji else { return try await Self.save([], deleting: [id], in: publicDB) }
        let record = CKRecord(recordType: RecordType.cheer, recordID: id)
        record["to"] = MessageReaction.address(friendID) as CKRecordValue
        record["fromID"] = myID as CKRecordValue
        record["kind"] = MessageReaction.kind as CKRecordValue
        record["text"] = try MessageSeal.seal(.init(kind: MessageReaction.kind, text: emoji), from: myID, to: friendID,
                                              id: id.recordName, mine: CoachKey.mine, theirs: theirs) as CKRecordValue
        try await Self.save([record], in: publicDB, savePolicy: .allKeys)
    }

    private func forgetMessages() {
        inbox = []; sent = []
        myReactions = [:]; theirReactions = [:]; friendKeys = [:]
    }

    /// Everyone there's something said with, the latest first.
    var threads: [MessageThread] {
        friends.compactMap { friend in
            let lines = conversation(with: friend.id)
            guard let last = lines.last else { return nil }
            // Never opened: new if it came since Friends was last looked at.
            let read = readAt[friend.id] ?? seenOnOpening
            return MessageThread(friend: friend, last: last, unreadCount: lines.filter { !$0.mine && $0.sentAt > read }.count)
        }
        .sorted { $0.last.sentAt > $1.last.sentAt }
    }

    /// For the Messages button. Muted friends don't ask for attention.
    var unreadMessages: Int { threads.filter { !muted.contains($0.id) }.map(\.unreadCount).reduce(0, +) }

    func markRead(_ friendID: String) {
        let theirs = Set(inbox.filter { $0.fromID == friendID }.map(\.id))
        clearNotifications { note, _ in
            (note as? CKQueryNotification)?.recordID.map { theirs.contains($0.recordName) } ?? false
        }
        guard let newest = inbox.first(where: { $0.fromID == friendID })?.sentAt, newest > readAt[friendID] ?? .distantPast else { return }
        readAt[friendID] = newest
        guard !Self.demo else { return }
        defaults.set(readAt, forKey: Keys.readAt)
    }

    /// Takes notifications that have been read out of Notification Centre.
    private func clearNotifications(where read: @escaping (CKNotification?, UNNotificationRequest) -> Bool) {
        guard !Self.demo else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let done = await center.deliveredNotifications().map(\.request).filter {
                read(CKNotification(fromRemoteNotificationDictionary: $0.content.userInfo), $0)
            }
            if !done.isEmpty { center.removeDeliveredNotifications(withIdentifiers: done.map(\.identifier)) }
        }
    }

    // MARK: Muting

    func isMuted(_ friendID: String) -> Bool { muted.contains(friendID) }

    /// Their messages still arrive; nothing announces them.
    func setMuted(_ friendID: String, _ on: Bool) async {
        if on { muted.insert(friendID) } else { muted.remove(friendID) }
        guard !Self.demo else { return }
        defaults.set(muted.sorted(), forKey: Keys.muted)
        do { try await updateCheerSubscription() } catch {
            // Still quiet in the app; the switch says what isn't.
            muteCoversPushes = muted.isEmpty
            defaults.set(muteCoversPushes, forKey: Keys.muteCoversPushes)
        }
    }

    // MARK: Challenges

    /// nil when it started; otherwise what went wrong.
    func createChallenge(kind: Challenge.Kind, exercise: String? = nil, with friendIDs: [String],
                         start: Date, end: Date, repeats: Challenge.Repeat? = nil) async -> String? {
        if !setUpDone { await setUp(retry: true) }
        guard let myID, setUpDone else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        let challenge = Challenge(id: UUID().uuidString, creatorID: myID,
                                  participantIDs: [myID] + friendIDs, kind: kind,
                                  start: DayKey.string(start), end: DayKey.string(end), createdAt: Date(),
                                  exercise: kind == .liftPR ? exercise : nil, repeats: repeats)
        do {
            try await savePayload(challenge, named: challenge.id)
            challenges.insert(challenge, at: 0)
            let span = repeats.map { $0.label.lowercased() } ?? "\(start.formatted(.dateTime.month(.abbreviated).day()))–\(end.formatted(.dateTime.month(.abbreviated).day()))"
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

    private static func decodeChallenge(_ record: ZoneRecord) -> Challenge? {
        payload(record)
    }

    private static func payload<T: Decodable>(_ record: ZoneRecord) -> T? {
        record.payload.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// Put something in my zone for friends to read. See the note at the top
    /// on why everything here shares one record type.
    func savePayload(_ value: some Encodable, named name: String) async throws {
        let record = CKRecord(recordType: RecordType.challenge, recordID: CKRecord.ID(recordName: name, zoneID: Self.zoneID))
        record["payload"] = try JSONEncoder().encode(value) as CKRecordValue
        try await Self.save([record], in: privateDB, savePolicy: .allKeys)
    }

    func deletePayload(named name: String) async throws {
        try await Self.save([], deleting: [CKRecord.ID(recordName: name, zoneID: Self.zoneID)], in: privateDB)
    }

    /// My iCloud identity, once my zone is ready to write to; otherwise what's wrong.
    func readyToShare() async -> Result<String, Unready> {
        if Self.demo { return .success("me") }
        if !setUpDone { await setUp(retry: true) }
        guard let myID, setUpDone else { return .failure(Unready(reason: problem ?? "Couldn't reach iCloud. Try again in a moment.")) }
        return .success(myID)
    }
    struct Unready: Error { let reason: String }

    // MARK: Workouts and training together

    func answer(to id: String, from person: String? = nil) -> FriendReply.Answer? {
        (person ?? myID).flatMap { answers[id]?[$0] }
    }

    private var handledOffers: [String] {
        get { defaults.stringArray(forKey: Keys.handledOffers) ?? [] }
        set { defaults.set(Array(newValue.suffix(300)), forKey: Keys.handledOffers) }
    }

    /// Send a workout, or an invite when it has a start time. nil when it
    /// went; otherwise what went wrong.
    func send(offer draft: FriendOffer) async -> String? {
        var offer = draft
        if Self.demo {
            offer.fromID = "me"
            offers.insert(offer, at: 0)
            return nil
        }
        if !setUpDone { await setUp(retry: true) }
        guard let myID, setUpDone else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        offer.fromID = myID
        offer.fromName = name
        do {
            try await savePayload(offer, named: "offer-\(offer.id)")
        } catch {
            return Self.describe(error, during: "sending that")
        }
        offers.insert(offer, at: 0)
        saveCache()
        let text = offer.startsAt.map { "Train together? \(offer.name), \(Self.when($0)) 🤝" } ?? "Sent you a workout: \(offer.name) 🏋️"
        // It's already in their Friends screen if a push doesn't go.
        for id in offer.to { await send(.cheer, text: text, to: id, topic: offer.isSession ? .session : .workout) }
        return nil
    }

    /// The day and time in the reader's own words. Pushed text is written by
    /// the sender, so it says whose clock it means when that could differ.
    private static func when(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute().timeZone())
    }

    /// Answer an invite, take or pass on a workout, join or leave a challenge.
    func reply(_ answer: FriendReply.Answer, about id: String) async -> String? {
        if Self.demo {
            answers[id, default: [:]]["me"] = answer
            if answer == .no { challenges.removeAll { $0.id == id } }
            applyAcceptedSessions(myID: "me")
            return nil
        }
        if !setUpDone { await setUp(retry: true) }
        guard let myID, setUpDone else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        do {
            try await savePayload(FriendReply(about: id, answer: answer, at: Date()), named: "reply-\(id)")
        } catch {
            return Self.describe(error, during: "answering")
        }
        answers[id, default: [:]][myID] = answer
        if answer == .no { challenges.removeAll { $0.id == id } }
        if let offer = offers.first(where: { $0.id == id }), offer.isSession {
            applyAcceptedSessions(myID: myID)
            await send(.cheer, text: answer == .yes ? "I'm in for \(offer.name) 💪" : "Can't make \(offer.name) this time",
                       to: offer.fromID, topic: .session)
        }
        saveCache()
        return nil
    }

    /// Workouts sent to me that I haven't taken or passed on.
    var openWorkouts: [FriendOffer] {
        let handled = Self.demo ? [] : handledOffers
        return offers.filter { !$0.isSession && $0.fromID != myID && answer(to: $0.id) == nil && !handled.contains($0.id) }
    }

    /// Done with a sent workout. It's settled here whatever iCloud says; the
    /// sender hearing about it is a courtesy.
    func settle(_ offer: FriendOffer, _ answer: FriendReply.Answer) {
        if !Self.demo { handledOffers.append(offer.id) }
        if let myID { answers[offer.id, default: [:]][myID] = answer }
        Task { _ = await reply(answer, about: offer.id) }
    }

    /// Call off a session I set up. Friends see it as called off, rather than
    /// it vanishing from a day they'd planned around it.
    func cancel(_ offer: FriendOffer) async -> String? {
        var off = offer
        off.cancelled = true
        if !Self.demo {
            do { try await savePayload(off, named: "offer-\(offer.id)") } catch {
                return Self.describe(error, during: "calling that off")
            }
        }
        offers = offers.map { $0.id == off.id ? off : $0 }
        saveCache()
        for id in offer.to where answers[offer.id]?[id] != .no {
            await send(.cheer, text: "\(offer.name) is off, sorry!", to: id, topic: .session)
        }
        return nil
    }

    /// Take back a workout I sent.
    func withdraw(_ offer: FriendOffer) async -> String? {
        if !Self.demo {
            do {
                try await Self.save([], deleting: [CKRecord.ID(recordName: "offer-\(offer.id)", zoneID: Self.zoneID)], in: privateDB)
            } catch { return Self.describe(error, during: "taking that back") }
        }
        offers.removeAll { $0.id == offer.id }
        saveCache()
        return nil
    }

    /// Put sessions that are on into the Day Plan: ones I said yes to, and
    /// mine as soon as someone else does. Once each, so taking one off the
    /// plan sticks.
    private func applyAcceptedSessions(myID: String) {
        let context = PersistenceController.shared.container.mainContext
        guard let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first else { return }
        var handled = Self.demo ? [] : handledOffers
        var added = false
        for offer in offers where offer.isSession && offer.isCurrent() && !offer.isCancelled && !handled.contains(offer.id) {
            let given = answers[offer.id] ?? [:]
            let coming = offer.to.filter { given[$0] == .yes && $0 != myID }
                .compactMap { id in friends.first { $0.id == id }?.status.name }
            guard let start = offer.startsAt, offer.fromID == myID ? !coming.isEmpty : given[myID] == .yes else { continue }
            let company = (offer.fromID == myID ? [] : [offer.fromName]) + coming
            plan.planSession(offer, at: start, with: "With \(ListFormatter.localizedString(byJoining: company))")
            // Mine is already in my library; theirs comes along.
            if offer.fromID != myID, let workout = offer.workout, plan.preset(named: workout.name) == nil {
                plan.addSharedWorkout(workout, from: offer.fromName)
            }
            handled.append(offer.id)
            added = true
        }
        guard added else { return }
        if !Self.demo { handledOffers = handled }
        try? context.save()
        if let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first {
            PlanCopies.update(plan: plan, profile: profile)
        }
    }

    /// Saying no after yes, or the host calling it off, lets the same session
    /// be planned again if minds change.
    func unplan(_ offer: FriendOffer, from plan: Plan) {
        handledOffers.removeAll { $0 == offer.id }
        guard let planned = plan.plannedSession(for: offer.id) else { return }
        plan.plannedWorkouts.removeAll { $0 === planned }
        plan.modelContext?.delete(planned)
        try? plan.modelContext?.save()
    }

    // MARK: Replying from a notification

    /// nil when it went. The push names the message; who sent it is looked up.
    func reply(toPush userInfo: [AnyHashable: Any], text: String) async -> String? {
        guard let note = CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification,
              let id = note.recordID else { return "Open Friends to reply." }
        do {
            guard let sender = try await publicDB.record(for: id)["fromID"] as? String else { return "Open Friends to reply." }
            return await send(.cheer, text: text, to: sender, topic: .reply)
        } catch {
            return Self.describe(error, during: "sending your reply")
        }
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
            await CoachDesk.shared.forget(friend.id)
            FriendFeed.shared.forget(friend.id)
            friends.removeAll { $0.id == friend.id }
            zones[theirZone] = nil
            zones.save(to: Self.zonesURL)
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
            _ = try? await publicDB.modifySubscriptions(saving: [], deleting: ["handshakes"] + (Self.plainPushes + Self.sealedPushes).map(\.id))
            _ = try? await sharedDB.modifySubscriptions(saving: [], deleting: ["shared-db"])
        } catch {
            return "Friends is still on. " + Self.describe(error, during: "removing your profile from iCloud")
        }
        defaults.set(false, forKey: Keys.enabled)
        enabled = false
        defaults.removeObject(forKey: Keys.subscriptionsVersion)
        defaults.removeObject(forKey: Keys.announcesSealed)
        friends = []; challenges = []
        offers = []; answers = [:]; pairStreaks = [:]; results = []
        forgetMessages()
        zones = ZoneCopies()
        zones.save(to: Self.zonesURL)
        CoachDesk.shared.reset()
        FriendFeed.shared.reset()
        shareURL = nil; myStatus = nil; lastPublished = nil; cachedProfile = nil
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
        var offers: [FriendOffer]? = nil
        var answers: [String: [String: FriendReply.Answer]]? = nil
        var pairStreaks: [String: PairStreak]? = nil
        var results: [ChallengeResult]? = nil
        var sent: [SentMessage]? = nil
        var reactions: [String: SentReaction]? = nil
        var friendKeys: [String: [Data]]? = nil
    }

    private static var zonesURL: URL { cacheURL.deletingLastPathComponent().appendingPathComponent("social-zones.json") }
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
        offers = (cache.offers ?? []).filter { $0.isCurrent() }
        answers = cache.answers ?? [:]
        pairStreaks = cache.pairStreaks ?? [:]
        results = cache.results ?? []
        sent = cache.sent ?? []
        myReactions = cache.reactions ?? [:]
        friendKeys = cache.friendKeys ?? [:]
        zones = ZoneCopies.load(from: Self.zonesURL, ownerID: cache.ownerID)
        // For display only. Whether today is on the server is decided per
        // launch (`lastPublished` starts empty), so the first publish after
        // any launch — or any switch of environment — always uploads.
        myStatus = cache.lastPublished
        cachedProfile = cache.lastPublished
        myPhoto = cache.photo
        cacheOwnerID = cache.ownerID
    }

    private func saveCache() {
        guard !Self.demo else { return }
        // Before the first upload of a launch, what's up there is still the last one.
        let cache = Cache(friends: friends, challenges: challenges, lastPublished: lastPublished ?? cachedProfile,
                          photo: myPhoto, ownerID: myID ?? cacheOwnerID,
                          offers: offers, answers: answers, pairStreaks: pairStreaks, results: results, sent: sent, reactions: myReactions, friendKeys: friendKeys)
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
    static func describe(_ error: Error, during step: String? = nil) -> String {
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

/// A friend and the last thing said between you.
struct MessageThread: Identifiable {
    let friend: Friend
    let last: ThreadLine
    let unreadCount: Int
    var unread: Bool { unreadCount > 0 }
    var id: String { friend.id }
}
