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

/// Friends. Opt-in: nothing leaves the phone until the person sets up a
/// profile under Friends.
///
/// Two ways of reaching people, shown as one list:
/// - **Steady's server** (`FriendServer`), for everyone on a version that has
///   it, iPhone or Android. Everything it carries is sealed on the phone.
/// - **iCloud**, for friends whose iPhone hasn't updated. It goes away in a
///   later release, and nobody new starts on it.
///
/// People have a different ID in each. Everything outside the iCloud code uses
/// the server's once there is one: `aliases` turns one into the other, and
/// `here`/`inCloud` do it for whole payloads. A friend moves over by
/// themselves: each iPhone puts its server ID in the status its friends read
/// in iCloud, and `moveOver` asks the server to make them friends there.
///
/// How the iCloud side fits together:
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
        static let usesCloud = "social.cloud"
        /// Whose records were copied from my iCloud zone to the server.
        static let mirrored = "social.mirrored"
        /// Goals closed and streaks friends have been told about.
        static let told = "social.told"
        static let hideText = "social.notify.hideText"
        static let pushToken = "social.push.token"
        /// Off on a phone that only reads and writes, so two phones don't
        /// both say how the day's going.
        static let sharesHere = "social.sharesHere"
        static let seenNews = "social.news.seen"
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
    /// Who I am to my friends: on the server, or in iCloud until I'm there.
    var myID: String? { Self.demo ? "me" : server.state.me ?? cloudID ?? cacheOwnerID.map(here) }
    private(set) var cloudID: String?
    let server: FriendServer
    /// iCloud ID to server ID, for me and friends who have moved over.
    private var aliases: [String: String] = [:]
    /// Friends reachable only through iCloud.
    private(set) var onlyInCloud: Set<String> = []
    /// Another iPhone with this Apple ID has moved Friends to the server, and
    /// its keys aren't on this one.
    private(set) var movedElsewhere = false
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
    @ObservationIgnored var reading: Chat?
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
        /// From the server: the conversation it was in, and what it was.
        var chat: Chat?
        var category: String?
    }
    var tapped: Tapped?

    /// Ignores notifications that aren't about friends.
    func opened(_ request: UNNotificationRequest) {
        if let push = FriendPush(request.content.userInfo) {
            tapped = Tapped(messageID: push.item, chat: push.group.map(Chat.inGroup) ?? push.from.map(Chat.with), category: push.category)
        } else if let note = CKNotification(fromRemoteNotificationDictionary: request.content.userInfo) {
            tapped = Tapped(messageID: (note as? CKQueryNotification)?.recordID?.recordName)
        } else if request.identifier.hasPrefix("social-") {
            tapped = Tapped()
        }
    }

    /// The newest message not yet seen on the Friends screen — the dashboard
    /// card previews it.
    var latestUnread: CheerMessage? {
        inbox.first { $0.sentAt > seenInboxAt && !isMuted($0.fromID) }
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
    var isCreator: Bool { Creator.isCreator(Self.demo ? "me" : cloudID ?? cacheOwnerID) }
    /// Whether a friend made Steady. That's known by an iCloud ID, which the
    /// server's friends give with their status.
    func isCreator(_ id: String?) -> Bool {
        guard let id else { return false }
        if id == myID { return isCreator }
        return Creator.isCreator(inCloud(id)) || server.record(id, "status", StatusRecord.self)?.cloudID.map(Creator.isCreator) == true
    }
    /// A friend's invite that arrived before this person set up a profile.
    var pendingInvite: CKShare.Metadata?
    /// The same, for an invite through the server.
    var pendingLink: InviteLink?
    var isInvited: Bool { pendingInvite != nil || pendingLink != nil }
    /// The outcome of opening an invite link, shown as an alert so it's
    /// never silent: who you're now friends with, or exactly what failed.
    var inviteResult: String?

    var unreadCount: Int {
        inbox.filter { $0.sentAt > seenInboxAt && !isMuted($0.fromID) }.count
    }
    /// Stored here, not read from defaults, so the unread badge clears the
    /// moment it changes.
    private var seenInboxAt = Date.distantPast
    /// What `seenInboxAt` was before Friends was opened, so the conversations
    /// that are new stay marked while you're looking at the list.
    private var seenOnOpening = Date.distantPast

    private(set) var name = ""

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// Whether I have, or ever had, friends in iCloud. Nobody new does.
    private(set) var usesCloud = false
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
    /// Messages friends sent through iCloud. They stay here after that's over.
    @ObservationIgnored private var cloudInbox: [CheerMessage] = []
    private struct CloudFace: Codable { var name: String; var tag: String?; var photo: Data? }
    /// By iCloud ID: a name and photo, and the zone they share with me.
    @ObservationIgnored private var cloudFaces: [String: CloudFace] = [:]
    @ObservationIgnored private var cloudZones: [String: String] = [:]
    /// What the last sync with iCloud found, by person.
    @ObservationIgnored private var cloudFound: [String: Found] = [:]
    @ObservationIgnored private var avatars: [String: Data] = [:]
    @ObservationIgnored private var fetchingAvatars: Set<String> = []
    @ObservationIgnored private var combining = false
    @ObservationIgnored private var cacheTask: Task<Void, Never>?
    /// Friends I've removed. Their iCloud profile, if it's still there, mustn't
    /// bring them back.
    @ObservationIgnored private var removedIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: "social.removed") ?? []) }
        set { defaults.set(Array(newValue), forKey: "social.removed") }
    }
    /// Friends whose invite we accepted but who don't have our link yet.
    @ObservationIgnored private var pendingHandshakes: Set<String> {
        get { Set(defaults.stringArray(forKey: "social.handshakes.pending") ?? []) }
        set { defaults.set(Array(newValue), forKey: "social.handshakes.pending") }
    }

    /// Where Friends lives. A build run from Xcode can use a server on this Mac.
    private static var origin: String {
        #if DEBUG
        if let local = ProcessInfo.processInfo.environment["FRIENDS_SERVER"] { return local }
        #endif
        return "https://steady.hxr.life"
    }

    private init() {
        server = FriendServer(origin: Self.origin, folder: Self.cacheURL.deletingLastPathComponent().appendingPathComponent("friends"))
        defaults.register(defaults: [
            Keys.shareGoals: true,
            Keys.shareStreak: true,
            Keys.notifyClosed: true,
            Keys.notifyStreak: true,
            Keys.notifyCheers: true,
            Keys.notifyNudges: true,
            Keys.sharesHere: true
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
        // Everyone who had Friends before the server did had it in iCloud.
        usesCloud = defaults.object(forKey: Keys.usesCloud) as? Bool ?? enabled
        server.load()
        server.changed = { [weak self] in self?.combineSoon() }
        server.came = { [weak self] in self?.arrived($0) }
        loadCache()
        // Not `combine()`: the feed and coaching it fills ask for `shared`,
        // which doesn't exist until this returns. Asking crashes the app.
        combineSoon()
    }

    #if DEBUG
    /// `-seedFriends`: made-up friends and no iCloud, for UI tests and for
    /// working on the screen. Saves nothing.
    static let demo = ProcessInfo.processInfo.arguments.contains("-seedFriends")

    /// `-seedSavedFriends`: what a phone that already uses Friends has on it
    /// when the app opens, which is before this class exists.
    static func seedSaved() {
        try? JSONEncoder().encode(Cache(friends: [], challenges: [], ownerID: "_me")).write(to: cacheURL, options: .atomic)
        UserDefaults.standard.register(defaults: [Keys.enabled: true, Keys.usesCloud: false])
        if CommandLine.arguments.contains("-seedSavedCoach") { CoachDesk.seedSaved() } else { FriendFeed.seedSaved(me: "_me") }
    }

    private func seedDemo() {
        enabled = true
        name = "Sam"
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
        cloudInbox = inbox
        sent[0].sealedFor = Data()
        theirReactions = ["f0": ["s1": "🔥"]]
        // `-seedLongChat`: weeks of messages with Casey, some a word and some a
        // paragraph, for checking where a conversation opens.
        if ProcessInfo.processInfo.arguments.contains("-seedLongChat") {
            for i in 1...150 {
                let words = String(repeating: "Legs are still sore from that one. ", count: [1, 9, 2, 14, 1, 1, 5][i % 7]) + "(\(i))"
                let at = Date().addingTimeInterval(-Double(151 - i) * 9000)
                if i % 3 == 0 { sent.append(SentMessage(id: "long\(i)", to: "f2", kind: .cheer, text: words, sentAt: at)) }
                else { inbox.append(CheerMessage(id: "long\(i)", fromID: "f2", fromName: "Casey", kind: .cheer, text: words, sentAt: at)) }
            }
        }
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

    /// First run: this phone's keys made, and profile in.
    func enable(name: String, photo: Data?) async {
        setName(name)
        if let photo { setPhoto(photo) }
        defaults.set(usesCloud, forKey: Keys.usesCloud)
        if !server.state.on, let problem = await startServer() {
            lastError = problem
            return
        }
        lastError = nil
        defaults.set(true, forKey: Keys.enabled)
        enabled = true
        combine()
        if UIApplication.shared.applicationState == .active { server.connect() }
        await setUp(retry: true)
        if let link = pendingLink {
            pendingLink = nil
            await accept(link)
        }
        if let invite = pendingInvite {
            pendingInvite = nil
            await accept(invite)
        }
    }

    /// Signs up, or in, on the server. nil when it worked.
    private func startServer() async -> String? {
        do {
            try await server.turnOn()
            server.setProfile(name: name, avatar: myPhoto)
            movedElsewhere = false
            tellServerAboutPhone()
            return nil
        } catch { return Self.describe(error) }
    }

    /// After another phone gave this one its keys.
    func joinedOtherPhone() async {
        if let them = server.state.me, let status = server.status(of: them) { setName(status.name) }
        movedElsewhere = false
        defaults.set(usesCloud, forKey: Keys.usesCloud)
        defaults.set(true, forKey: Keys.enabled)
        enabled = true
        if let me = server.state.me, let ref = server.avatar(of: me), let photo = await server.photo(ref) { myPhoto = photo }
        server.setProfile(name: name, avatar: myPhoto)
        tellServerAboutPhone()
        server.connect()
        await refresh(fresh: true)
    }

    /// The keys on another phone are gone for good: be someone new here.
    func startAgainHere() async {
        movedElsewhere = false
        lastError = await startServer()
        await refresh(fresh: true)
    }

    func setName(_ newName: String) {
        name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.demo else { return }
        defaults.set(name, forKey: Keys.name)
        if server.state.on, !name.isEmpty { server.setProfile(name: name, avatar: myPhoto) }
    }

    func setPhoto(_ data: Data?) {
        myPhoto = data.flatMap(Self.avatarJPEG)
        photoDirty = true
        if server.state.on { server.setProfile(name: name, avatar: myPhoto) }
        saveCache()
    }

    /// Idempotent: safe to call on every launch.
    func setUp(retry: Bool = false) async {
        guard enabled, !Self.demo else { return }
        if usesCloud { await setUpCloud(retry: retry) }
        guard server.load(), !server.state.on, !server.state.removed, !name.isEmpty else { return }
        // Someone who had Friends before it had a server. Nothing to ask: the
        // same people see the same things.
        if usesCloud, !server.hasKeys {
            // Without a look at my own iCloud there's no telling whether
            // another phone of mine got here first.
            guard cloudID != nil else { return }
            do { movedElsewhere = try await myCloudCard() != nil } catch { return }
        }
        if !movedElsewhere, let problem = await startServer() { print("[Friends] server: \(problem)") }
    }

    /// Who my own status in iCloud says I am on the server.
    private func myCloudCard() async throws -> FriendStatus.ServerCard? {
        do {
            let record = try await privateDB.record(for: CKRecord.ID(recordName: Self.statusRecordName, zoneID: Self.zoneID))
            return (record["payload"] as? Data).flatMap { try? JSONDecoder().decode(FriendStatus.self, from: $0) }?.server
        } catch where Self.isMissing(error) { return nil }
    }

    /// Whether anyone needs the iCloud side. Trouble there is only worth
    /// mentioning when someone does.
    var cloudMatters: Bool { usesCloud && (!server.state.on || !onlyInCloud.isEmpty) }

    /// Three independent stages, so a problem in one never blocks the others:
    /// 1. **Identity** (signed into iCloud) — all that's needed to accept
    ///    invites, see friends, and send cheers.
    /// 2. **Hosting** (your zone + invite link) — writes to *your* iCloud, so
    ///    it fails when your storage is full; friends just can't see you yet.
    /// 3. **Subscriptions** (push) — without them, friends update on refresh.
    private func setUpCloud(retry: Bool) async {
        var problem: String?
        if cloudID == nil {
            do {
                let status = try await container.accountStatus()
                accountAvailable = status == .available
                guard status == .available else {
                    if cloudMatters { setupProblem = "Sign in to iCloud in Settings to reach friends who haven't updated Steady." }
                    return
                }
                let id = try await container.userRecordID().recordName
                cloudID = id
                // A different iCloud identity than the cache was written for
                // (another account, or Development ↔ Production): start clean.
                if let previous = cacheOwnerID, previous != id {
                    print("[Friends] iCloud identity changed — clearing cached friends")
                    cloudInbox = []
                    aliases = [:]
                    if !server.state.on {
                        friends = []; challenges = []
                        offers = []; answers = [:]; pairStreaks = [:]; results = []
                        forgetMessages()
                        CoachDesk.shared.reset()
                        FriendFeed.shared.reset()
                    }
                    zones = ZoneCopies()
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
                if cloudMatters { setupProblem = Self.describe(error, during: "connecting to iCloud") }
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
        setupProblem = cloudMatters ? problem : nil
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
        guard let myID = cloudID else { return }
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
        tellServerAboutPhone()
        guard !Self.demo, usesCloud, let myID = cloudID else { return }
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
        if !server.state.on || usesCloud && !setUpDone { await setUp() }
        guard let myID, server.state.on || setUpDone else { return }
        await loadSteps()
        var status = FriendStatus.build(plan: plan, profile: profile, name: name,
                                        shareGoals: defaults.bool(forKey: Keys.shareGoals),
                                        shareStreak: defaults.bool(forKey: Keys.shareStreak),
                                        challenges: joinedChallenges, myID: myID,
                                        steps: steps, milestones: sharedMilestones, badgeDates: BadgeBook.dates,
                                        workoutsSince: workoutsSince)
        // The other phone's day is the one friends see.
        guard defaults.bool(forKey: Keys.sharesHere) else {
            myStatus = server.status(of: myID) ?? status
            return
        }
        myStatus = status
        if server.state.on { keepStatus(status) }
        await CoachDesk.shared.publishReport(plan: plan)

        // The rest is for friends still on iCloud, and for telling them where
        // I've gone.
        guard usesCloud, setUpDone, let cloudID, CoachKey.ready else { return }
        status.coachKey = CoachKey.mine.publicKey.rawRepresentation
        status.chat = defaults.bool(forKey: Keys.announcesSealed) ? FriendStatus.chatAnnounces : FriendStatus.chatOpens
        status.photoTag = myPhoto.map { SHA256.hash(data: $0).prefix(8).map { String(format: "%02x", $0) }.joined() }
        if let me = server.state.me, server.state.on, let keys = server.firstKeys() { status.server = .init(id: me, sign: keys.sign, box: keys.box) }
        guard cloudMatters || status.server != lastPublished?.server else { return }
        guard !status.sameContent(as: lastPublished) || photoDirty else { return }
        let photo = myPhoto

        let record = CKRecord(recordType: RecordType.status,
                              recordID: CKRecord.ID(recordName: Self.statusRecordName, zoneID: Self.zoneID))
        record["ownerID"] = cloudID as CKRecordValue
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
            if cloudMatters { lastError = Self.describe(error) }
        }
    }

    /// My status on the server, and news in it that friends hear about.
    private func keepStatus(_ status: FriendStatus) {
        guard let me = server.state.me else { return }
        let before = server.status(of: me)
        guard !status.sameContent(as: before) else { return }
        server.keep("status", StatusRecord(status: status, cloudID: cloudID ?? cacheOwnerID))
        let today = DayKey.string(Date())
        var told = defaults.stringArray(forKey: Keys.told) ?? []
        for event in SocialEvent.diff(old: before, new: status, today: today) {
            let news: NewsBody, key: String
            switch event {
            case .closedAllGoals: news = NewsBody(name: name, event: NewsBody.closed); key = "closed-\(today)"
            case .streakMilestone(_, let days): news = NewsBody(name: name, event: NewsBody.streak, days: days); key = "streak-\(days)"
            }
            // Once each, even when a goal is opened and closed again.
            guard !told.contains(key) else { continue }
            told.append(key)
            server.tell(news)
        }
        defaults.set(Array(told.suffix(60)), forKey: Keys.told)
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
        guard let id = myID else { return nil }
        if server.state.on {
            // What's sealed for friends is what's kept here, once it's gone.
            let live = (try? await server.refresh()) != nil
            return server.status(of: id).map { (Friend(id: id, status: $0, photo: myPhoto, zoneName: ""), live) }
        }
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
        // The server says when there's something new; iCloud has to be asked.
        guard cloudMatters || !server.connected else { return }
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
        // A step that failed is tried again here, or its message would
        // outlive the problem until the next launch.
        if !server.state.on || usesCloud && (cloudID == nil || (!quiet && (!setUpDone || setupProblem != nil))) { await setUp(retry: retrySetup) }
        var problem: String?
        if server.state.on {
            do { try await server.refresh() } catch { problem = Self.describe(error) }
        }
        if usesCloud {
            if let trouble = await refreshCloud(quiet: quiet), cloudMatters { problem = problem ?? trouble }
            await moveOver()
        }
        combine()
        // One that fails while nobody asked is tried again before long.
        if problem == nil || !quiet { lastError = problem }
        if !quiet, server.state.on { server.tidyPhotos() }
    }

    // MARK: Fetching from iCloud

    /// Everything friends in iCloud share, into `zones`. nil when it worked.
    private func refreshCloud(quiet: Bool) async -> String? {
        guard let cloudID else { return nil }
        do {
            if !quiet { await processHandshakes(myID: cloudID) }
            if !quiet, let shareURL {
                for ownerID in pendingHandshakes {
                    if (try? await sendHandshake(to: ownerID, myID: cloudID, shareURL: shareURL)) != nil {
                        pendingHandshakes.remove(ownerID)
                    }
                }
            }
            let copiesBefore = self.zones
            let zones = try await sharedDB.allRecordZones().filter { $0.zoneID.ownerName != cloudID }
            self.zones.ownerID = cloudID
            self.zones.keepOnly(zones.map(\.zoneID) + [Self.zoneID])
            cloudZones = Dictionary(zones.map { ($0.zoneID.ownerName, $0.zoneID.zoneName) }, uniquingKeysWith: { a, _ in a })
            // All at once: ten friends take as long as the slowest one. One
            // friend's zone failing keeps what was last seen of it.
            await withTaskGroup(of: Void.self) { group in
                for zone in zones {
                    let id = zone.zoneID
                    group.addTask { [self] in
                        do { _ = try await allRecords(in: id, of: sharedDB) } catch { print("[Friends] couldn't load \(id.ownerName): \(error)") }
                    }
                }
            }
            // With no zone of my own yet there's nothing in it, and that must
            // not stop friends from showing.
            if setUpDone { _ = try await allRecords(in: Self.zoneID, of: privateDB) }
            for zone in zones { await fetchFace(zone.zoneID) }
            if self.zones != copiesBefore { self.zones.save(to: Self.zonesURL) }
            readCloud()
            if setUpDone { await tidy() }

            // Who has joined my share but isn't in my list yet?
            if !quiet, setUpDone, let share = try? await ensureShare() {
                waitingOn = share.participants
                    .filter { $0.role != .owner && $0.acceptanceStatus == .accepted }
                    .filter { $0.userIdentity.userRecordID.map { cloudZones[$0.recordName] == nil } ?? true }
                    .map { p in
                        p.userIdentity.nameComponents
                            .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }
                            .flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
                    }
            }
            noteKeys()
            // Extras: messages show whether or not these came.
            async let reactions = try? fetchReactions(myID: cloudID)
            let before = Set(cloudInbox.map(\.id))
            let found = try await fetchInbox(myID: cloudID)
            let ids = Set(found.map(\.id))
            // What's no longer in iCloud stays here.
            cloudInbox = (found + cloudInbox.filter { !ids.contains($0.id) }).sorted { $0.sentAt > $1.sentAt }
            if let found = await reactions { theirReactions = found }
            if let newest = found.first(where: { !before.contains($0.id) }), !before.isEmpty || Date().timeIntervalSince(newest.sentAt) < 120 { show(newest) }
            if !quiet { await sealAgain(myID: cloudID) }
            return nil
        } catch { return Self.describe(error) }
    }

    /// A name and photo for a zone's owner, when there's a new one to fetch.
    private func fetchFace(_ zone: CKRecordZone.ID) async {
        let owner = zone.ownerName
        guard let record = zones[zone]?.all.first(where: { $0.name == Self.statusRecordName }),
              let status = record.payload.flatMap({ try? JSONDecoder().decode(FriendStatus.self, from: $0) }) else {
            // Not published yet: by the name on their iCloud share.
            guard cloudFaces[owner] == nil else { return }
            let share = try? await sharedDB.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)) as? CKShare
            let name = share?.owner.userIdentity.nameComponents
                .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .short) }.flatMap { $0.isEmpty ? nil : $0 }
            if let name { cloudFaces[owner] = CloudFace(name: name) }
            return
        }
        let had = cloudFaces[owner]
        guard had?.tag != status.photoTag || had?.photo == nil && status.photoTag != nil else { return }
        let photo = status.photoTag == nil ? nil : await photo(of: CKRecord.ID(recordName: Self.statusRecordName, zoneID: zone), in: sharedDB)
        if photo != nil || status.photoTag == nil { cloudFaces[owner] = CloudFace(name: status.name, tag: status.photoTag, photo: photo) }
    }

    /// What people share, from either place, in the server's IDs.
    private struct Found {
        var friends: [Friend] = []
        var challenges: [Challenge] = []
        var offers: [FriendOffer] = []
        var answers: [String: [String: FriendReply.Answer]] = [:]
        var coaching = CoachDesk.Fetched()
        var feed = FriendFeed.Fetched()

        /// What's here already wins.
        mutating func fill(from other: Found) {
            friends += other.friends.filter { f in !friends.contains { $0.id == f.id } }
            challenges += other.challenges.filter { c in !challenges.contains { $0.id == c.id } }
            offers += other.offers.filter { o in !offers.contains { $0.id == o.id } }
            for (id, given) in other.answers { answers[id, default: [:]].merge(given) { a, _ in a } }
            coaching.merge(other.coaching)
            feed.merge(other.feed)
        }
    }

    /// Sorts out `zones`: one part per person.
    private func readCloud() {
        cloudFound = [:]
        guard let cloudID = cloudID ?? cacheOwnerID else { return }
        for (owner, records) in zones.byOwner {
            let mine = owner == CKCurrentUserDefaultName || owner == cloudID
            let person = here(mine ? cloudID : owner)
            var found = Found()
            var status: FriendStatus?
            for record in records {
                guard let raw = record.payload else { continue }
                let data = here(raw)
                switch record.type {
                case RecordType.status:
                    if record.name == Self.statusRecordName { status = try? JSONDecoder().decode(FriendStatus.self, from: data) } else { found.feed.readPost(data, from: person) }
                case RecordType.challenge:
                    if let c: Challenge = Self.read(data) { found.challenges.append(c) }
                    else if let offer: FriendOffer = Self.read(data) { if offer.fromID == person { found.offers.append(offer) } }
                    else if let reply: FriendReply = Self.read(data) { found.answers[reply.about, default: [:]][person] = reply.answer }
                    else {
                        // Sealed with the iCloud IDs, so it's opened with them.
                        if mine { found.coaching.readMine(data) } else { found.coaching.read(data, from: person) }
                        found.feed.readAnswers(data, from: person)
                    }
                default: break
                }
            }
            if !mine {
                let face = cloudFaces[owner]
                found.friends = [Friend(id: person, status: status ?? FriendStatus(name: face?.name ?? "Friend", day: "", goals: [], streak: nil, history: [:], updatedAt: .distantPast),
                                        photo: face?.photo, zoneName: cloudZones[owner] ?? "Social")]
            }
            cloudFound[person] = found
        }
    }

    private static func read<T: Decodable>(_ data: Data) -> T? { try? JSONDecoder().decode(T.self, from: data) }

    /// The same from the server, for everyone on it and me.
    private func readServer() -> [String: Found] {
        guard let me = server.state.me, server.state.on else { return [:] }
        // What friends wrote before they'd met everyone here names some people
        // by their iCloud ID.
        var known = Dictionary(server.friendIDs.compactMap { id in server.record(id, "status", StatusRecord.self)?.cloudID.map { ($0, id) } }, uniquingKeysWith: { a, _ in a })
        known.merge(aliases) { _, mine in mine }
        server.others = known
        var all: [String: Found] = [:]
        for id in server.friendIDs {
            var found = Found()
            let status = server.status(of: id)
            let photo = server.avatar(of: id).flatMap { avatar($0) }
            found.friends = [Friend(id: id, status: status ?? FriendStatus(name: server.name(of: id), day: "", goals: [], streak: nil, history: [:], updatedAt: .distantPast),
                                    photo: photo ?? friends.first { $0.id == id }?.photo, zoneName: "")]
            all[id] = found
        }
        all[me] = Found()
        for (owner, c) in server.records("challenge-", Challenge.self) where c.creatorID == owner { all[owner]?.challenges.append(c) }
        for (owner, o) in server.records("offer-", FriendOffer.self) where o.fromID == owner { all[owner]?.offers.append(o) }
        for (owner, r) in server.records("reply-", FriendReply.self) { all[owner]?.answers[r.about, default: [:]][owner] = r.answer }
        for (owner, p) in server.records("coachplan-", CoachPlan.self) {
            if owner == me { all[me]?.coaching.myPlans[p.coaching] = p } else if p.coaching == me { all[owner]?.coaching.plans[owner] = p }
        }
        for (owner, g) in server.records("coachgrant", CoachGrant.self) {
            if owner == me { all[me]?.coaching.myGrant = g } else if g.grantedTo == me { all[owner]?.coaching.grants[owner] = g }
        }
        for (owner, p) in server.records("post-", PostRecord.self) { all[owner]?.feed.posts[owner, default: []].append(p.post) }
        for (owner, a) in server.records("feed", FeedAnswers.self) { all[owner]?.feed.answers[owner] = a }
        return all
    }

    /// A small photo from the server, fetched the first time it's asked for.
    private func avatar(_ ref: PhotoRef) -> Data? {
        if let data = avatars[ref.id] { return data }
        guard fetchingAvatars.insert(ref.id).inserted else { return nil }
        Task {
            avatars[ref.id] = await server.photo(ref)
            fetchingAvatars.remove(ref.id)
            if avatars[ref.id] != nil { combineSoon() }
        }
        return nil
    }

    /// Once for a run of changes.
    private func combineSoon() {
        guard !combining else { return }
        combining = true
        Task { combining = false; combine() }
    }

    /// Puts the two together into what the screens show.
    private func combine() {
        guard enabled, !Self.demo, let myID else { return }
        let there = readServer()
        // My own things come from the server once they've been copied to it.
        let moved = server.state.on && (!usesCloud || defaults.string(forKey: Keys.mirrored) == myID)
        var parts: [String: Found] = there
        var cloudOnly: Set<String> = []
        for (person, found) in cloudFound {
            if person == myID { if !moved { parts[person, default: Found()].fill(from: found) }; continue }
            if there[person] == nil { cloudOnly.insert(person); parts[person] = found; continue }
            // They've moved, but their first records haven't arrived.
            if server.status(of: person) == nil { parts[person] = found }
        }
        onlyInCloud = cloudOnly
        if there[myID] == nil, parts[myID] == nil { parts[myID] = Found() }

        var all = Found()
        for (person, found) in parts {
            var found = found
            found.challenges.removeAll { !$0.participantIDs.contains(myID) }
            found.offers.removeAll { person != myID && !$0.to.contains(myID) }
            all.fill(from: found)
        }
        // Whoever left a challenge is out of it for everyone.
        var seen: Set<String> = []
        all.challenges = all.challenges.compactMap { challenge in
            var c = challenge
            c.participantIDs.removeAll { all.answers[c.id]?[$0] == .no && $0 != c.creatorID }
            return c.participantIDs.contains(myID) && seen.insert(c.id).inserted ? c : nil
        }

        // Friends on the server say so themselves when they close a goal.
        postEvents(old: friends.filter { cloudOnly.contains($0.id) }, new: all.friends.filter { cloudOnly.contains($0.id) })
        let sorted = all.friends.sorted { $0.status.name.localizedCaseInsensitiveCompare($1.status.name) == .orderedAscending }
        if sorted != friends { friends = sorted }
        let challenges = all.challenges.sorted { ($0.start, $0.id) > ($1.start, $1.id) }
        if challenges != self.challenges { self.challenges = challenges }
        let offers = all.offers.filter { $0.isCurrent() }.sorted { $0.createdAt > $1.createdAt }
        if offers != self.offers { self.offers = offers }
        if all.answers != answers { answers = all.answers }
        updateTogether(myID: myID)
        applyAcceptedSessions(myID: myID)
        // A part that isn't known yet isn't the same as an empty one.
        let known = server.state.on && moved ? server.state.lists.me != nil : cloudFound[myID] != nil && setUpDone
        all.coaching.hasMine = known
        all.feed.hasMine = known
        CoachDesk.shared.take(all.coaching, myID: myID)
        FriendFeed.shared.take(all.feed, myID: myID)

        let fromServer = server.friendIDs.flatMap { id in
            server.messages(in: .with(id)).filter { $0.owner == id }.map { line -> CheerMessage in
                let body = server.body(of: line)
                return CheerMessage(id: line.id, fromID: id, fromName: server.name(of: id), kind: CheerMessage.Kind(rawValue: body?.kind ?? "") ?? .cheer,
                                    text: body?.shown ?? Self.unreadable(line), sentAt: line.at, sealed: true, unreadable: body == nil,
                                    about: body?.topic.flatMap(CheerMessage.Topic.init))
            }
        }
        let people = Set(friends.map(\.id))
        let inbox = (cloudInbox.filter { people.contains($0.fromID) } + fromServer).sorted { ($0.sentAt, $0.id) > ($1.sentAt, $1.id) }
        if inbox != self.inbox { self.inbox = inbox }
        saveCacheSoon()
    }

    static func unreadable(_ item: FriendItem) -> String {
        item.why == SealProblem.newer.rawValue ? "Update Steady to see this" : MessageSeal.unreadable
    }

    /// Something from the server that this phone hadn't seen.
    private func arrived(_ fresh: FriendServer.Fresh) {
        combine()
        guard UIApplication.shared.applicationState == .active else { return }
        for id in fresh.newFriends where !(aliases.values.contains(id)) { inviteResult = "You and \(server.name(of: id)) are now friends. 🎉" }
        let day = Date().addingTimeInterval(-86400)
        guard let item = fresh.items.filter({ $0.at > day }).max(by: { $0.at < $1.at }) else { return }
        let name = server.name(of: item.owner)
        if item.category == "update" {
            guard let news = item.read(NewsBody.self), !isMuted(item.owner), defaults.bool(forKey: news.event == NewsBody.streak ? Keys.notifyStreak : Keys.notifyClosed) else { return }
            return show(CheerMessage(id: item.id, fromID: item.owner, fromName: name, kind: .cheer, text: news.title, sentAt: item.at))
        }
        guard let body = server.body(of: item) else { return }
        let who = item.group.flatMap { server.groupName($0) }.map { "\(name) in \($0)" } ?? name
        show(CheerMessage(id: item.id, fromID: item.owner, fromName: who, kind: CheerMessage.Kind(rawValue: body.kind) ?? .cheer, text: body.shown, sentAt: item.at,
                          sealed: true, about: body.topic.flatMap(CheerMessage.Topic.init)), in: item.group.map(Chat.inGroup))
    }

    /// Something new while the app is open: banner it in the app.
    private func show(_ message: CheerMessage, in chat: Chat? = nil) {
        let chat = chat ?? .with(message.fromID)
        let last = defaults.object(forKey: "social.banner.last") as? Date ?? .distantPast
        guard UIApplication.shared.applicationState == .active, message.sentAt > last, chat != reading,
              chat.group != nil ? !server.isMuted(chat) : !isMuted(message.fromID) else { return }
        banner = message
        defaults.set(message.sentAt, forKey: "social.banner.last")
    }

    // MARK: Moving to the server

    /// The server's ID for someone's iCloud one, once there is one.
    func here(_ cloudID: String) -> String { aliases[cloudID] ?? cloudID }
    func inCloud(_ id: String) -> String { aliases.first { $0.value == id }?.key ?? id }
    /// The same for everything in a payload. IDs are long random strings, so
    /// they can't turn up as anything else.
    private func here(_ data: Data) -> Data { Self.swap(data, aliases) }
    private func inCloud(_ data: Data) -> Data { Self.swap(data, Dictionary(aliases.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })) }
    static func swap(_ data: Data, _ ids: [String: String]) -> Data {
        guard !ids.isEmpty, var text = String(data: data, encoding: .utf8) else { return data }
        var changed = false
        for (from, to) in ids where text.contains(from) { text = text.replacingOccurrences(of: from, with: to); changed = true }
        return changed ? Data(text.utf8) : data
    }

    /// Me, and every friend whose iCloud status says who they are here.
    private func moveOver() async {
        guard server.state.on, let me = server.state.me, let cloudID else { return }
        if aliases[cloudID] != me { rename([cloudID: me]) }
        await mirror()
        for (owner, records) in zones.byOwner where owner != CKCurrentUserDefaultName && owner != cloudID {
            guard let data = records.first(where: { $0.name == Self.statusRecordName })?.payload,
                  let status = try? JSONDecoder().decode(FriendStatus.self, from: data), let card = status.server, !removedIDs.contains(owner), !removedIDs.contains(card.id),
                  aliases[owner] != card.id || !server.isFriend(card.id) else { continue }
            if !server.isFriend(card.id) {
                guard (try? await server.link(card.id, sign: card.sign, box: card.box, name: status.name)) == true else { continue }
                _ = try? await server.refresh()
            }
            guard server.isFriend(card.id) else { continue }
            let old = aliases[owner]
            rename([old ?? owner: card.id], cloud: owner)
            // They started again on a new phone, so who they were is gone.
            if let old, old != card.id, server.isFriend(old) { try? await server.remove(old) }
            if muted.remove(owner) != nil || muted.remove(card.id) != nil {
                defaults.set(muted.sorted(), forKey: Keys.muted)
                try? await server.mute(.with(card.id), true)
            }
        }
    }

    static func renamed<T: Codable>(_ value: T, _ ids: [String: String]) -> T {
        guard let data = try? JSONEncoder().encode(value) else { return value }
        return (try? JSONDecoder().decode(T.self, from: swap(data, ids))) ?? value
    }

    /// Everything kept under the old ID goes under the new one.
    private func rename(_ ids: [String: String], cloud: String? = nil) {
        for (old, new) in ids { aliases[cloud ?? old] = new }
        func moved<T: Codable>(_ value: T) -> T { Self.renamed(value, ids) }
        friends = moved(friends); challenges = moved(challenges); offers = moved(offers); answers = moved(answers)
        pairStreaks = moved(pairStreaks); results = moved(results); sent = moved(sent); myReactions = moved(myReactions)
        theirReactions = moved(theirReactions); friendKeys = moved(friendKeys); cloudInbox = moved(cloudInbox)
        readAt = moved(readAt); muted = moved(muted)
        defaults.set(readAt, forKey: Keys.readAt)
        defaults.set(muted.sorted(), forKey: Keys.muted)
        CoachDesk.shared.rename(ids)
        FriendFeed.shared.rename(ids)
        server.renameMine { Self.swap($0, ids) }
        readCloud()
        saveCache()
    }

    /// Copies what I keep in iCloud to the server, once.
    private func mirror() async {
        guard let me = server.state.me, setUpDone, defaults.string(forKey: Keys.mirrored) != me, let records = zones[Self.zoneID]?.all else { return }
        for record in records {
            guard let raw = record.payload else { continue }
            let data = here(raw)
            if record.type == RecordType.status {
                guard record.name != Self.statusRecordName, let post: FeedPost = Self.read(data) else { continue }
                let photo = post.hasPhoto ? await photo(of: CKRecord.ID(recordName: record.name, zoneID: Self.zoneID), in: privateDB) : nil
                keepPost(post, photo: photo)
            } else if let c: Challenge = Self.read(data) { server.keep("challenge-\(c.id)", c) }
            else if let o: FriendOffer = Self.read(data) { server.keep("offer-\(o.id)", o) }
            else if let r: FriendReply = Self.read(data) { server.keep("reply-\(r.about)", r) }
            else if let a: FeedAnswers = Self.read(data) { server.keep("feed", a) }
        }
        CoachDesk.shared.mirror()
        defaults.set(me, forKey: Keys.mirrored)
    }

    private func keepPost(_ post: FeedPost, photo: Data?) {
        let size = photo.flatMap(UIImage.init)?.size ?? .zero
        let ref = photo.map { server.newPhoto($0, width: Int(size.width), height: Int(size.height)) }
        server.keep("post-\(post.id)", PostRecord(post: post, photo: ref), photo: ref)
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
    private func tidy() async {
        let now = Date(), records = zones[Self.zoneID]?.all ?? []
        let live = Set(challenges.map { inCloud($0.id) })
        let stale = records.filter { record in
            guard let data = record.payload else { return false }
            if let o: FriendOffer = Self.read(data) { return (o.endsAt ?? o.createdAt).addingTimeInterval(FriendOffer.keepDays * 86400) < now }
            if let r: FriendReply = Self.read(data) { return !live.contains(r.about) && r.at.addingTimeInterval(90 * 86400) < now }
            return false
        }.map { CKRecord.ID(recordName: $0.name, zoneID: Self.zoneID) }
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
        if let ref = server.record(owner, "post-\(post.id)", PostRecord.self)?.photo { return await server.photo(ref) }
        let mine = owner == myID, cloudOwner = inCloud(owner)
        guard usesCloud, mine || cloudZones[cloudOwner] != nil else { return nil }
        let zone = mine ? Self.zoneID : CKRecordZone.ID(zoneName: cloudZones[cloudOwner] ?? "Social", ownerName: cloudOwner)
        return await photo(of: CKRecord.ID(recordName: "post-\(post.id)", zoneID: zone), in: mine ? privateDB : sharedDB)
    }

    /// In iCloud a post is a `Status` record under its own name, the one type
    /// here that can hold a photo. Older versions skip what isn't a status.
    func save(_ post: FeedPost, photo: Data?) async throws {
        if server.state.on { keepPost(post, photo: photo) }
        guard cloudMatters else { return }
        let record = CKRecord(recordType: RecordType.status, recordID: CKRecord.ID(recordName: "post-\(post.id)", zoneID: Self.zoneID))
        record["ownerID"] = (cloudID ?? "") as CKRecordValue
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
        let friendIDs = Set(cloudZones.keys)
        // Opening costs a little each, so only the ones that will show.
        return try await cheers(to: myID)
            .filter { friendIDs.contains($0["fromID"] as? String ?? "") }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            .prefix(300)
            .map { r in
                let from = r["fromID"] as? String ?? ""
                // Sealed with the iCloud IDs; kept with the ones used here.
                let m = CheerMessage.read(id: r.recordID.recordName, from: from, name: r["fromName"] as? String ?? "A friend",
                                          kind: r["kind"] as? String ?? "", text: r["text"] as? String ?? "",
                                          sentAt: r.creationDate ?? .distantPast, to: myID,
                                          mine: CoachKey.mine, trusted: friendKeys[here(from)] ?? [])
                return CheerMessage(id: m.id, fromID: here(from), fromName: m.fromName, kind: m.kind, text: m.text, sentAt: m.sentAt, sealed: m.sealed, unreadable: m.unreadable)
            }
    }

    private func fetchReactions(myID: String) async throws -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        for r in try await cheers(to: MessageReaction.address(myID)) {
            let id = r.recordID.recordName
            guard let from = r["fromID"] as? String, let about = MessageReaction.message(in: id, by: from),
                  let body = MessageSeal.open(r["text"] as? String ?? "", from: from, to: myID, id: id,
                                              mine: CoachKey.mine, trusted: friendKeys[here(from)] ?? []),
                  MessageReaction.valid(body.text) else { continue }
            out[here(from), default: [:]][about] = body.text
        }
        return out
    }

    /// What someone's iCloud profile says, which is also what says how to seal
    /// for them there.
    private func cloudStatus(_ id: String) -> FriendStatus? { cloudFound[id]?.friends.first?.status ?? (server.isFriend(id) ? nil : friends.first { $0.id == id }?.status) }

    /// Remember each friend's key, and the few before it.
    private func noteKeys() {
        for friend in cloudFound.values.flatMap(\.friends) {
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
        for friend in cloudFound.values.flatMap(\.friends) where friend.status.canReact && !server.isFriend(friend.id) {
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
                record["text"] = try MessageSeal.seal(.init(kind: message.kind.rawValue, text: message.text), from: myID, to: inCloud(friendID),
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
            if let push = FriendPush(request.content.userInfo) { return push.category == "update" || push.category == "friend" }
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
        for friend in new where !isMuted(friend.id) {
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

    /// A link that adds one friend, good for a week.
    func invite() async -> Result<URL, Unready> {
        if Self.demo { return .success(URL(string: "https://steady.hxr.life/i/demo")!) }
        if !server.state.on { await setUp(retry: true) }
        do { return .success(try await server.invite()) } catch { return .failure(Unready(reason: Self.describe(error))) }
    }

    /// A link into Steady: an invite, or a code for adding a phone. False when
    /// it's neither.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard let link = InviteLink.parse(url.absoluteString) else { return false }
        Task { await accept(link) }
        return true
    }

    /// An invite through the server, from a link or a code.
    func accept(_ link: InviteLink) async {
        guard enabled else { return pendingLink = link }
        if !server.state.on { await setUp(retry: true) }
        guard server.state.on else {
            inviteResult = problem ?? "Couldn't reach Steady's server to accept this invite. Open the link again in a moment."
            return
        }
        do {
            let person = try await server.accept(link)
            removedIDs.remove(person)
            removedIDs.remove(inCloud(person))
            combine()
            inviteResult = "You and \(server.name(of: person)) are now friends. 🎉"
        } catch { inviteResult = Self.describe(error, during: "accepting the invite") }
    }

    /// Someone opened my friend's iCloud invite link on this device.
    func accept(_ metadata: CKShare.Metadata) async {
        guard enabled else {
            pendingInvite = metadata   // Friends shows the profile setup first
            return
        }
        // Someone who hasn't updated, so this needs iCloud after all.
        if !usesCloud { usesCloud = true; defaults.set(true, forKey: Keys.usesCloud) }
        print("[Friends] invite opened: participantStatus=\(metadata.participantStatus.rawValue)")
        if cloudID == nil || !setUpDone { await setUp(retry: true) }
        guard let myID = cloudID else {
            inviteResult = problem ?? "Couldn't reach iCloud to accept this invite. Try opening the link again."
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
                    removedIDs.remove(ownerID)
                } catch {
                    pendingHandshakes.insert(ownerID)
                    lastError = Self.describe(error, during: "sharing back with your friend")
                }
            } else {
                pendingHandshakes.insert(ownerID)
            }
        }
        await refresh(fresh: true)
        inviteResult = friends.contains { $0.id == ownerID.map(here) }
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

    /// Messages to a friend on iCloud, per day. Through the server there's no
    /// limit on messages, and five nudges.
    static let dailyMessageLimit = 30

    /// Messages sent to this friend today.
    func messagesSentToday(to friendID: String) -> Int {
        let key = "\(friendID)|\(DayKey.string(Date()))"
        return (defaults.stringArray(forKey: Keys.nudged) ?? []).filter { $0 == key }.count
    }

    func canMessage(_ friend: Friend) -> Bool {
        server.isFriend(friend.id) || messagesSentToday(to: friend.id) < Self.dailyMessageLimit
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
        if server.isFriend(friendID) {
            let id = server.send(text, to: .with(friendID), kind: kind.rawValue, topic: topic?.rawValue)
            if kind != .challenge { countSent() }
            // A message shows in the conversation while it's on its way, and
            // says so if it can't go. A nudge has nowhere to say it.
            guard kind == .nudge else { return nil }
            _ = try? await server.refresh()
            guard let failed = server.state.outbox.first(where: { $0.id == id })?.failed else { return nil }
            server.discard(id)
            return failed
        }
        if cloudID == nil { await setUp() }
        guard let myID = cloudID else { return problem ?? "Couldn't reach iCloud. Try again in a moment." }
        guard messagesSentToday(to: friendID) < Self.dailyMessageLimit else {
            return "That's \(Self.dailyMessageLimit) messages to them today — save some for tomorrow."
        }
        let address = inCloud(friendID)
        var sealedFor: Data?
        var written = (kind: kind.rawValue, text: text)
        if let status = cloudStatus(friendID), status.canSeal, let key = status.coachKey {
            // Never as plain text instead: the conversation says it's encrypted.
            guard CoachKey.ready, let sealed = try? MessageSeal.seal(.init(kind: kind.rawValue, text: text), from: myID, to: address,
                                                                     id: id, mine: CoachKey.mine, theirs: key) else {
                return "Couldn't encrypt that, so it wasn't sent. Try again in a moment."
            }
            written = (MessageSeal.kind(for: kind), sealed)
            sealedFor = MessageSeal.pair(mine: CoachKey.mine, theirs: key)
        }
        let record = CKRecord(recordType: RecordType.cheer, recordID: CKRecord.ID(recordName: id))
        record["to"] = address as CKRecordValue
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
        if message.kind != .challenge { countSent() }
        guard !Self.demo else { return }
        saveCache()
    }
    private func countSent() {
        sentCount += 1
        if !Self.demo { defaults.set(sentCount, forKey: Keys.sentCount) }
    }

    /// Write to a friend on the server or a group. It shows in the
    /// conversation at once and goes when it can.
    func write(_ text: String, to chat: Chat, answering: Bool = false, photo: UIImage? = nil, at: Date? = nil) -> String? {
        var ref: PhotoRef?
        if let photo {
            // Drawn again, which leaves behind where and when it was taken.
            guard let jpeg = FriendFeed.jpeg(photo), let size = UIImage(data: jpeg)?.size else { return "That photo couldn't be read. Try another one." }
            ref = server.newPhoto(jpeg, width: Int(size.width), height: Int(size.height))
        }
        server.send(text, to: chat, topic: answering ? CheerMessage.Topic.reply.rawValue : nil, photo: ref, at: at)
        countSent()
        return nil
    }

    // MARK: Conversations

    func conversation(with friendID: String) -> [ThreadLine] { conversation(in: .with(friendID)) }

    /// Everything said: through iCloud, then through the server.
    func conversation(in chat: Chat) -> [ThreadLine] {
        var lines: [ThreadLine] = []
        if let person = chat.person {
            lines = ThreadLine.between(person, received: Self.demo ? inbox : cloudInbox, sent: sent, mine: myReactions.mapValues(\.emoji), theirs: theirReactions[person] ?? [:])
        }
        guard let me = server.state.me else { return lines }
        lines += server.messages(in: chat).map { item in
            let body = server.body(of: item), given = server.reactions(to: item.id)
            var line = ThreadLine(id: item.id, mine: item.owner == me, kind: CheerMessage.Kind(rawValue: body?.kind ?? "") ?? .cheer, topic: body?.topic.flatMap(CheerMessage.Topic.init),
                                  text: body?.text ?? Self.unreadable(item), sentAt: item.at, sealed: true, unreadable: body == nil, myReaction: given[me], server: true)
            line.from = chat.group != nil && item.owner != me ? item.owner : nil
            line.photo = body?.photo
            line.edited = item.edited != nil
            line.goesAt = item.scheduled && item.at > Date() ? item.at : nil
            if chat.group != nil { line.reactions = given.filter { $0.key != me }.map(\.value).sorted() } else { line.theirReaction = given.first { $0.key != me }?.value }
            return line
        }
        lines += server.state.outbox.filter { $0.chat == chat && $0.category != "update" }.map { o in
            let body = try? JSONDecoder().decode(MessageBody.self, from: o.content)
            var line = ThreadLine(id: o.id, mine: true, kind: CheerMessage.Kind(rawValue: body?.kind ?? "") ?? .cheer, topic: body?.topic.flatMap(CheerMessage.Topic.init),
                                  text: body?.text ?? "", sentAt: max(o.at ?? o.made, o.made), sealed: true, server: true)
            line.photo = body?.photo
            line.goesAt = o.at
            line.sending = o.failed == nil
            line.failed = o.failed
            return line
        }
        return lines.sorted { ($0.sentAt, $0.id) < ($1.sentAt, $1.id) }
    }

    /// Put an emoji on a message, or take mine off. nil when it went.
    func react(_ emoji: String?, to line: ThreadLine, in chat: Chat) async -> String? {
        let message = line.id
        if line.server { server.react(emoji, to: message); return nil }
        guard let friendID = chat.person else { return nil }
        let before = myReactions[message]
        if Self.demo {
            myReactions[message] = emoji.map { SentReaction(to: friendID, emoji: $0) }
            return nil
        }
        guard let myID = cloudID, CoachKey.ready, let status = cloudStatus(friendID),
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
    /// Whether a message can be reacted to: its writer's version has to show it.
    func canReact(to line: ThreadLine, in chat: Chat) -> Bool {
        line.server ? !line.sending && line.failed == nil && line.goesAt == nil : chat.person.flatMap(cloudStatus)?.canReact == true
    }

    private func saveReaction(_ emoji: String?, on message: String, to friendID: String, theirs: Data, myID: String) async throws {
        let id = CKRecord.ID(recordName: MessageReaction.recordName(by: myID, on: message))
        guard let emoji else { return try await Self.save([], deleting: [id], in: publicDB) }
        let record = CKRecord(recordType: RecordType.cheer, recordID: id)
        let address = inCloud(friendID)
        record["to"] = MessageReaction.address(address) as CKRecordValue
        record["fromID"] = myID as CKRecordValue
        record["kind"] = MessageReaction.kind as CKRecordValue
        record["text"] = try MessageSeal.seal(.init(kind: MessageReaction.kind, text: emoji), from: myID, to: address,
                                              id: id.recordName, mine: CoachKey.mine, theirs: theirs) as CKRecordValue
        try await Self.save([record], in: publicDB, savePolicy: .allKeys)
    }

    private func forgetMessages() {
        inbox = []; cloudInbox = []; sent = []
        myReactions = [:]; theirReactions = [:]; friendKeys = [:]
    }

    /// Every group, and everyone there's something said with, the latest first.
    var threads: [MessageThread] {
        let people = friends.compactMap { friend -> MessageThread? in
            let lines = conversation(with: friend.id).filter { $0.goesAt == nil }
            guard let last = lines.last else { return nil }
            // Never opened: new if it came since Friends was last looked at.
            let read = readAt[friend.id] ?? seenOnOpening, chat = Chat.with(friend.id)
            let old = lines.filter { !$0.mine && !$0.server && $0.sentAt > read }.count
            return MessageThread(chat: chat, name: friend.status.name, friend: friend, last: last, unreadCount: old + server.unread(in: chat))
        }
        let groups = server.state.lists.groups.map { g -> MessageThread in
            let chat = Chat.inGroup(g.id)
            return MessageThread(chat: chat, name: server.groupName(g.id) ?? "Group", last: conversation(in: chat).last { $0.goesAt == nil }, unreadCount: server.unread(in: chat))
        }
        return (people + groups).sorted { ($0.last?.sentAt ?? .distantFuture) > ($1.last?.sentAt ?? .distantFuture) }
    }
    func chatName(_ chat: Chat) -> String {
        if let group = chat.group { return server.groupName(group) ?? "Group" }
        return friends.first { $0.id == chat.person }?.status.name ?? chat.person.map(server.name) ?? "Friend"
    }

    /// For the Messages button. Muted friends don't ask for attention.
    var unreadMessages: Int { threads.filter { !isMuted($0.chat) }.map(\.unreadCount).reduce(0, +) }

    func markRead(_ chat: Chat) {
        let theirs = Set(inbox.filter { $0.fromID == chat.person }.map(\.id))
        clearNotifications { note, request in
            if let push = FriendPush(request.content.userInfo) {
                return push.category != "update" && push.group == chat.group && (chat.group != nil || push.from == chat.person)
            }
            return (note as? CKQueryNotification)?.recordID.map { theirs.contains($0.recordName) } ?? false
        }
        server.markRead(chat)
        guard let friendID = chat.person, let newest = (Self.demo ? inbox : cloudInbox).first(where: { $0.fromID == friendID })?.sentAt, newest > readAt[friendID] ?? .distantPast else { return }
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

    func isMuted(_ friendID: String) -> Bool { muted.contains(friendID) || server.isMuted(.with(friendID)) }
    func isMuted(_ chat: Chat) -> Bool { chat.group != nil ? server.isMuted(chat) : isMuted(chat.person ?? "") }

    /// Their messages still arrive; nothing announces them. nil when it's set.
    func setMuted(_ chat: Chat, _ on: Bool) async -> String? {
        if chat.group != nil || server.isFriend(chat.person ?? "") {
            do { try await server.mute(chat, on); return nil } catch { return Self.describe(error) }
        }
        if let person = chat.person { await setMuted(person, on) }
        return nil
    }
    private func setMuted(_ friendID: String, _ on: Bool) async {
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
        let myID: String
        switch await readyToShare() {
        case .failure(let unready): return unready.reason
        case .success(let id): myID = id
        }
        let challenge = Challenge(id: UUID().uuidString, creatorID: myID,
                                  participantIDs: [myID] + friendIDs, kind: kind,
                                  start: DayKey.string(start), end: DayKey.string(end), createdAt: Date(),
                                  exercise: kind == .liftPR ? exercise : nil, repeats: repeats)
        do {
            try await savePayload(challenge, named: "challenge-\(challenge.id)")
            if !challenges.contains(where: { $0.id == challenge.id }) { challenges.insert(challenge, at: 0) }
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
            try await deletePayload(named: "challenge-\(challenge.id)")
            challenges.removeAll { $0.id == challenge.id }
            saveCache()
            return nil
        } catch {
            return Self.describe(error, during: "deleting the challenge")
        }
    }

    /// Something for friends to read: on the server, in iCloud for anyone
    /// still there, or both. `cloud` is iCloud's version when it isn't the
    /// same. See the note at the top on why everything there shares one
    /// record type.
    func savePayload(_ value: some Encodable, named name: String) async throws { try await savePayload(value, cloud: value, named: name) }
    func savePayload(_ value: some Encodable, cloud: (any Encodable)?, named name: String) async throws {
        if server.state.on { server.keep(name, value) }
        guard cloudMatters, let cloud else { return }
        let record = CKRecord(recordType: RecordType.challenge, recordID: cloudRecord(name))
        record["payload"] = inCloud(try JSONEncoder().encode(cloud)) as CKRecordValue
        try await Self.save([record], in: privateDB, savePolicy: .allKeys)
    }

    func deletePayload(named name: String) async throws {
        server.drop(name)
        guard usesCloud, setUpDone else { return }
        do { try await Self.save([], deleting: [cloudRecord(name)], in: privateDB) } catch { if cloudMatters { throw error } }
    }
    /// Challenges came first there, and are named by their ID alone.
    private func cloudRecord(_ name: String) -> CKRecord.ID {
        let name = name.hasPrefix("challenge-") ? String(name.dropFirst(10)) : name
        return CKRecord.ID(recordName: String(decoding: inCloud(Data(name.utf8)), as: UTF8.self), zoneID: Self.zoneID)
    }

    /// Who I am to friends, once there's somewhere to write; otherwise what's
    /// wrong.
    func readyToShare() async -> Result<String, Unready> {
        if Self.demo { return .success("me") }
        if !server.state.on && !setUpDone || cloudMatters && !setUpDone { await setUp(retry: true) }
        guard let myID, server.state.on || setUpDone else {
            return .failure(Unready(reason: problem ?? "Couldn't reach Steady's server. Try again in a moment."))
        }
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
        let myID: String
        switch await readyToShare() {
        case .failure(let unready): return unready.reason
        case .success(let id): myID = id
        }
        offer.fromID = myID
        offer.fromName = name
        do {
            try await savePayload(offer, named: "offer-\(offer.id)")
        } catch {
            return Self.describe(error, during: "sending that")
        }
        if !offers.contains(where: { $0.id == offer.id }) { offers.insert(offer, at: 0) }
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
        let myID: String
        switch await readyToShare() {
        case .failure(let unready): return unready.reason
        case .success(let id): myID = id
        }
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
                try await deletePayload(named: "offer-\(offer.id)")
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
        if let push = FriendPush(userInfo) {
            guard let chat = push.group.map(Chat.inGroup) ?? push.from.map(Chat.with) else { return "Open Friends to reply." }
            let id = server.send(text, to: chat, topic: CheerMessage.Topic.reply.rawValue)
            do { try await server.refresh() } catch { return "Your reply will go when Steady can reach its server." }
            return server.state.outbox.first { $0.id == id }?.failed
        }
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

    /// Unfriend both ways. nil when done; otherwise what went wrong, and they
    /// stay on the list.
    func remove(_ friend: Friend) async -> String? {
        let owner = inCloud(friend.id), onServer = server.isFriend(friend.id)
        if let zone = cloudZones[owner] {
            // Leave their share, and take them off mine.
            do { try await removeFromCloud(CKRecordZone.ID(zoneName: zone, ownerName: owner)) } catch {
                // The server is where they'd be reached, so iCloud being out
                // of reach doesn't keep them.
                if !onServer { return Self.describe(error, during: "removing \(friend.status.name)") }
            }
        }
        removedIDs.formUnion([owner, friend.id])
        if onServer {
            do { try await server.remove(friend.id) } catch {
                removedIDs.subtract([owner, friend.id])
                return Self.describe(error, during: "removing \(friend.status.name)")
            }
        }
        await forget(friend.id, owner: owner)
        return nil
    }

    /// Unfriend them, and nothing of theirs gets here again. They aren't told.
    func block(_ person: String) async -> String? {
        do { try await server.block(person) } catch { return Self.describe(error, during: "blocking them") }
        let owner = inCloud(person)
        if let zone = cloudZones[owner] { try? await removeFromCloud(CKRecordZone.ID(zoneName: zone, ownerName: owner)) }
        removedIDs.formUnion([owner, person])
        await forget(person, owner: owner)
        return nil
    }
    func unblock(_ person: String) async -> String? {
        do { try await server.unblock(person) } catch { return Self.describe(error) }
        removedIDs.subtract([inCloud(person), person])
        return nil
    }

    private func removeFromCloud(_ theirZone: CKRecordZone.ID) async throws {
        // Mine first: that's the half that stops them seeing you. Done the
        // other way round, a failure here left them watching unseen.
        if setUpDone {
            let share = try await ensureShare()
            let them = share.participants.filter { $0.userIdentity.userRecordID?.recordName == theirZone.ownerName }
            if !them.isEmpty {
                them.forEach(share.removeParticipant)
                try await Self.save([share], in: privateDB)
            }
        }
        try await Self.deleteZones([theirZone], in: sharedDB)
        pendingHandshakes.remove(theirZone.ownerName)
        zones[theirZone] = nil
        zones.save(to: Self.zonesURL)
        cloudZones[theirZone.ownerName] = nil
    }

    private func forget(_ id: String, owner: String) async {
        await CoachDesk.shared.forget(id)
        FriendFeed.shared.forget(id)
        friends.removeAll { $0.id == id }
        aliases[owner] = nil
        cloudFound[id] = nil
        cloudFaces[owner] = nil
        combine()
        saveCache()
    }

    /// Turn Friends off entirely: what's on the server and in iCloud goes,
    /// so every friend loses access at once.
    ///
    /// Returns what went wrong, if that couldn't be done. Friends then stays
    /// on: saying "off" while your goals were still shared would be a lie.
    func disable() async -> String? {
        guard !Self.demo else { return "Demo friends can't be turned off." }
        await refreshTask?.value
        if usesCloud {
            do {
                try await Self.ignoringMissing { try await Self.deleteZones([Self.zoneID], in: privateDB) }
                for zone in (try? await sharedDB.allRecordZones()) ?? [] {
                    _ = try? await sharedDB.modifyRecordZones(saving: [], deleting: [zone.zoneID])
                }
                _ = try? await publicDB.modifySubscriptions(saving: [], deleting: ["handshakes"] + (Self.plainPushes + Self.sealedPushes).map(\.id))
                _ = try? await sharedDB.modifySubscriptions(saving: [], deleting: ["shared-db"])
            } catch where server.state.on && (error as? CKError)?.code == .notAuthenticated {
                // Signed out of iCloud since: nothing there to reach.
            } catch {
                return "Friends is still on. " + Self.describe(error, during: "removing your profile from iCloud")
            }
        }
        if server.state.me != nil {
            do { try await server.turnOff() } catch { return "Friends is still on. " + Self.describe(error) }
        }
        turnedOff()
        return nil
    }

    /// Off on this iPhone. My other phones, and my friends, stay as they are.
    func leaveHere() async -> String? {
        do { try await server.leave() } catch { return Self.describe(error) }
        turnedOff()
        return nil
    }

    private func turnedOff() {
        server.disconnect()
        for key in [Keys.enabled, Keys.usesCloud, Keys.mirrored, Keys.subscriptionsVersion, Keys.announcesSealed, "social.removed"] { defaults.removeObject(forKey: key) }
        enabled = false
        usesCloud = false
        friends = []; challenges = []
        offers = []; answers = [:]; pairStreaks = [:]; results = []
        forgetMessages()
        aliases = [:]; onlyInCloud = []; movedElsewhere = false
        cloudFound = [:]; cloudFaces = [:]; cloudZones = [:]; avatars = [:]
        zones = ZoneCopies()
        zones.save(to: Self.zonesURL)
        CoachDesk.shared.reset()
        FriendFeed.shared.reset()
        shareURL = nil; myStatus = nil; lastPublished = nil; cachedProfile = nil
        waitingOn = []; lastError = nil; setupProblem = nil
        setUpDone = false
        saveCache()
    }

    // MARK: News

    /// The newest thing Steady has to say, until it's been opened.
    private(set) var unseenNews: Announcement?
    @ObservationIgnored private var newsAt = Date.distantPast
    func checkNews() async {
        guard server.state.on, newsAt < Date().addingTimeInterval(-3600), let newest = try? await server.announcements().first else { return }
        newsAt = Date()
        unseenNews = Int(newest.id) > defaults.integer(forKey: Keys.seenNews) ? newest : nil
    }
    func sawNews(_ newest: Announcement?) {
        unseenNews = nil
        if let newest { defaults.set(Int(newest.id), forKey: Keys.seenNews) }
    }

    // MARK: Settings the server needs

    /// Where to send this phone's notifications, and which. The rest is for
    /// the notification extension.
    func tellServerAboutPhone() {
        guard !Self.demo, server.state.on else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        let closed = defaults.bool(forKey: Keys.notifyClosed), streaks = defaults.bool(forKey: Keys.notifyStreak)
        server.setDevice(token: defaults.string(forKey: Keys.pushToken), sandbox: sandbox, messages: defaults.bool(forKey: Keys.notifyCheers),
                         nudges: defaults.bool(forKey: Keys.notifyNudges), updates: closed || streaks)
        var handoff = FriendsHandoff.load()
        let was = handoff
        handoff.hideText = defaults.bool(forKey: Keys.hideText)
        handoff.closed = closed
        handoff.streaks = streaks
        if handoff != was { handoff.save() }
    }
    func gotPushToken(_ token: Data) {
        defaults.set(token.map { String(format: "%02x", $0) }.joined(), forKey: Keys.pushToken)
        tellServerAboutPhone()
    }

    /// Steady came to the front, or went away. While it's connected the server
    /// sends it no notifications.
    func appeared() { if enabled, !Self.demo { server.connect() } }
    func disappeared() { server.disconnect() }

    // MARK: Remote notifications

    /// A CloudKit push (friend changed, handshake, cheer): refresh.
    static func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) async -> Bool {
        if FriendPush(userInfo) != nil {
            guard shared.enabled else { return false }
            return (try? await shared.server.refresh()) != nil
        }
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
        var inbox: [CheerMessage]? = nil
        var aliases: [String: String]? = nil
        var faces: [String: CloudFace]? = nil
        var zoneNames: [String: String]? = nil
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
        cloudInbox = cache.inbox ?? []
        inbox = cloudInbox
        aliases = cache.aliases ?? [:]
        cloudZones = cache.zoneNames ?? Dictionary(friends.filter { !$0.zoneName.isEmpty }.map { ($0.id, $0.zoneName) }, uniquingKeysWith: { a, _ in a })
        cloudFaces = cache.faces ?? Dictionary(friends.map { ($0.id, CloudFace(name: $0.status.name, tag: $0.status.photoTag, photo: $0.photo)) }, uniquingKeysWith: { a, _ in a })
        readCloud()
    }

    /// Once for a run of changes: it's the whole file each time.
    private func saveCacheSoon() {
        guard cacheTask == nil else { return }
        cacheTask = Task {
            try? await Task.sleep(for: .seconds(2))
            cacheTask = nil
            saveCache()
        }
    }

    private func saveCache() {
        guard !Self.demo else { return }
        // Before the first upload of a launch, what's up there is still the last one.
        let cache = Cache(friends: friends, challenges: challenges, lastPublished: lastPublished ?? cachedProfile,
                          photo: myPhoto, ownerID: cloudID ?? cacheOwnerID,
                          offers: offers, answers: answers, pairStreaks: pairStreaks, results: results, sent: sent, reactions: myReactions, friendKeys: friendKeys,
                          inbox: cloudInbox, aliases: aliases, faces: cloudFaces, zoneNames: cloudZones)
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
        if let problem = error as? ServerProblem { return problem.words }
        if error is URLError { return "You're offline, or Steady's server can't be reached. Friends will update when it can." }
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

/// A friend or a group, and the last thing said.
struct MessageThread: Identifiable {
    let chat: Chat
    let name: String
    /// nil for a group.
    var friend: Friend?
    /// nil for a group nobody has written in.
    var last: ThreadLine?
    let unreadCount: Int
    var unread: Bool { unreadCount > 0 }
    var id: String { chat.key }
}
