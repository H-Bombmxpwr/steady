import SwiftData
import XCTest
@testable import _5

final class BackupTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default
    private let header = BackupArchive.Header(createdAt: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "2.1", schemaVersion: 8)

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("BackupTests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }
    private func noise(_ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }) }

    /// Several chunks, an exact chunk, and an empty file.
    private func archive(_ password: String?) throws -> (url: URL, files: [String: Data]) {
        let files = ["big": noise(2_600_000), "Photos/one.jpg": noise(1 << 20), "empty": Data(), "small": Data("the needle".utf8)]
        let out = root.appendingPathComponent("a.steadybackup")
        try BackupArchive.write(try files.sorted { $0.key < $1.key }.map { ($0.key, try file("in/" + $0.key, $0.value)) },
                                header: header, password: password, to: out, rounds: 1000)
        return (out, files)
    }

    func testAnArchiveComesBackTheSame() throws {
        for password in [nil, "correct horse"] {
            let made = try archive(password)
            let to = root.appendingPathComponent("out-\(password ?? "open")")
            let read = try BackupArchive.read(made.url, password: password, into: to)
            XCTAssertEqual(read.createdAt, header.createdAt)
            XCTAssertEqual(read.isLocked, password != nil)
            for (name, data) in made.files { XCTAssertEqual(try Data(contentsOf: to.appendingPathComponent(name)), data, name) }
        }
    }

    func testAPasswordHidesWhatsInside() throws {
        XCTAssertNotNil(try Data(contentsOf: archive(nil).url).range(of: Data("the needle".utf8)))
        let locked = try archive("correct horse")
        let bytes = try Data(contentsOf: locked.url)
        XCTAssertNil(bytes.range(of: Data("the needle".utf8)))
        XCTAssertNil(bytes.range(of: Data("one.jpg".utf8)), "even the file names are sealed")
        let to = root.appendingPathComponent("out")
        XCTAssertThrowsError(try BackupArchive.read(locked.url, password: "wrong", into: to)) { XCTAssertEqual($0 as? BackupArchive.Problem, .wrongPassword) }
        XCTAssertThrowsError(try BackupArchive.read(locked.url, password: nil, into: to)) { XCTAssertEqual($0 as? BackupArchive.Problem, .needsPassword) }
    }

    func testADamagedOrCutShortArchiveIsRefused() throws {
        for password in [nil, "correct horse"] {
            let whole = try Data(contentsOf: archive(password).url)
            for cut in [whole.count - 1, whole.count / 2, 40, 9] {
                let url = try file("cut", whole.prefix(cut))
                XCTAssertThrowsError(try BackupArchive.read(url, password: password, into: root.appendingPathComponent("cut-out")), "\(cut)")
            }
        }
        var changed = try Data(contentsOf: archive("correct horse").url)
        changed[changed.count - 100] ^= 1
        XCTAssertThrowsError(try BackupArchive.read(try file("changed", changed), password: "correct horse", into: root.appendingPathComponent("c"))) {
            XCTAssertEqual($0 as? BackupArchive.Problem, .damaged)
        }
        XCTAssertThrowsError(try BackupArchive.header(of: try file("other", Data("just some text".utf8)))) {
            XCTAssertEqual($0 as? BackupArchive.Problem, .notABackup)
        }
    }

    func testNothingLandsOutsideTheFolder() throws {
        let inside = try file("in/x", Data("x".utf8))
        for path in ["../escaped", "a/../../escaped", "/escaped", ""] {
            let out = root.appendingPathComponent("evil")
            try BackupArchive.write([(path, inside)], header: header, password: nil, to: out)
            XCTAssertThrowsError(try BackupArchive.read(out, password: nil, into: root.appendingPathComponent("deep/er")), path)
        }
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("escaped").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("deep/escaped").path))
    }

    @MainActor private func store(at url: URL, _ fill: (ModelContext, Plan) -> Void) throws -> ModelContainer {
        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let plan = Plan(startDate: Date(timeIntervalSince1970: 1_790_000_000), startingWeight: 230, goalWeight: 200, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        container.mainContext.insert(plan)
        fill(container.mainContext, plan)
        try container.mainContext.save()
        return container
    }

    /// The old export lost the sets, measurements and labs, among others.
    @MainActor func testEverythingIsRestoredAndTheOldDataIsKept() throws {
        let from = root.appendingPathComponent("old/Fitness.store"), to = root.appendingPathComponent("new/Fitness.store")
        try fm.createDirectory(at: from.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        let picture = noise(400_000), race = Date(timeIntervalSince1970: 1_900_000_000)
        let source = try store(at: from) { _, plan in
            let day = DayLog(date: plan.startDate)
            let workout = WorkoutLog(name: "Lower", minutes: 50)
            workout.sets = [SetLog(exerciseName: "Squat", setIndex: 0, reps: 5, weightLbs: 225)]
            workout.effort = 8
            day.workouts = [workout]
            plan.days = [day]
            let exercise = CustomExercise(name: "Sled")
            exercise.photo = picture
            plan.customExercises = [exercise]
            plan.raceGoal = RaceGoal(distance: .half, date: race, weeklyMiles: 12, start: plan.startDate, broughtAlong: ["x"])
            plan.plannedWorkouts = [PlannedWorkout(date: race, name: "Easy Run", source: PlannedWorkout.raceSource, externalID: "race-1")]
        }
        let settings = try PropertyListSerialization.data(fromPropertyList: ["app": ["theme.mode": "dark", "ai.gemini.key": "secret"], "group": ["theme.palette": "sunset"]], format: .binary, options: 0)
        _ = try file("old/Photos/day1.jpg", Data("photo".utf8))
        let made = try Backups.build(store: from, photos: root.appendingPathComponent("old/Photos"), settings: settings, password: nil)
        defer { try? fm.removeItem(at: made) }
        withExtendedLifetime(source) {}

        _ = try file("new/Photos/mine.jpg", Data("mine".utf8))
        do { _ = try store(at: to) { _, plan in plan.startingWeight = 111 } }
        let pending = root.appendingPathComponent("pending")
        try BackupArchive.read(made, password: nil, into: pending)
        let name = "BackupTests.\(UUID().uuidString)"
        let app = UserDefaults(suiteName: name)!, group = UserDefaults(suiteName: name + ".group")!
        defer { app.removePersistentDomain(forName: name); group.removePersistentDomain(forName: name + ".group") }
        let photos = root.appendingPathComponent("new/Photos")
        Backups.finishRestore(from: pending, store: to, photos: photos, defaults: app, group: group)

        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(url: to, cloudKitDatabase: .none))
        let plans = try container.mainContext.fetch(FetchDescriptor<Plan>())
        XCTAssertEqual(plans.map(\.startingWeight), [230])
        let workout = plans.first?.days.first?.workouts.first
        XCTAssertEqual(workout?.sets.first?.weightLbs, 225)
        XCTAssertEqual(workout?.effort, 8)
        XCTAssertEqual(plans.first?.raceGoal, RaceGoal(distance: .half, date: race, weeklyMiles: 12, start: try XCTUnwrap(plans.first).startDate, broughtAlong: ["x"]))
        XCTAssertEqual(plans.first?.plannedWorkouts.map(\.isFromRace), [true])
        XCTAssertEqual(plans.first?.plannedWorkouts.first?.externalID, "race-1")
        XCTAssertEqual(plans.first?.customExercises.first?.photo, picture, "larger pictures live outside the database")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: photos.path), ["day1.jpg"])
        XCTAssertEqual(app.string(forKey: "theme.mode"), "dark")
        XCTAssertNil(app.string(forKey: "ai.gemini.key"), "a key in a file isn't put into the app")
        XCTAssertEqual(group.string(forKey: "theme.palette"), "sunset")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("new/BeforeRestore/Fitness.store").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("new/BeforeRestore/Photos/mine.jpg").path))
        XCTAssertFalse(fm.fileExists(atPath: pending.path), "it would be restored again at the next launch")
    }

    func testKeysAndSignInsStayOutOfBackups() {
        for key in ["ai.gemini.key", "social.name", "intervals.connected", "backup.folder", "calendar.identifier", "persistence.schemaVersion"] {
            XCTAssertFalse(Backups.belongsInBackup(key), key)
        }
        for key in ["theme.mode", "notify.weighIn", "labs.enabled", "sweat.saltLoss"] { XCTAssertTrue(Backups.belongsInBackup(key), key) }
    }

    /// Five of ours stay, and nothing else in the folder is touched.
    func testOldDailyBackupsGoAndOtherFilesStay() throws {
        let folder = root.appendingPathComponent("folder")
        for day in 10...16 { _ = try file("folder/Steady 2026-12-\(day).steadybackup", Data()) }
        for name in ["Steady 2020-01-01 copy.steadybackup", "taxes.pdf"] { _ = try file("folder/" + name, Data()) }
        try Backups.deliver(try file("Steady 2026-12-17.steadybackup", Data("new".utf8)), to: folder)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(),
                       ["Steady 2020-01-01 copy.steadybackup"] + (13...17).map { "Steady 2026-12-\($0).steadybackup" } + ["taxes.pdf"])
    }

    @MainActor func testDailyBackupsNeedAPassword() {
        XCTAssertThrowsError(try Backups.shared.choose(root, password: ""))
    }

    @MainActor func testEraseLeavesNothingBehind() throws {
        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        context.insert(plan)
        let day = DayLog(date: Date())
        plan.days.append(day)
        day.appendFoods([FoodLog(name: "Eggs", calories: 200, proteinGrams: 18)], meal: .breakfast)
        plan.customExercises.append(CustomExercise(name: "Mine"))
        context.insert(FoodLog(name: "Belongs to nothing", calories: 1, proteinGrams: 1))
        try context.save()
        PersistenceController.eraseEverything(context)
        func count<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? -1 }
        for type in PersistenceController.models { XCTAssertEqual(count(type), 0, "\(type)") }

        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let group = root.appendingPathComponent("group"), documents = root.appendingPathComponent("documents"), pending = root.appendingPathComponent("restore")
        for folder in [group.appendingPathComponent("BeforeRestore"), group.appendingPathComponent("PreMigration-v8"), documents, pending] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let store = group.appendingPathComponent("Fitness.store")
        try Data([1]).write(to: store)
        try Data([1]).write(to: documents.appendingPathComponent("Fitness.store"))
        Backups.eraseOldCopies(beside: store, pending: pending, documents: documents)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: group.path), ["Fitness.store"], "the one in use stays")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: documents.path), [])
        XCTAssertFalse(fm.fileExists(atPath: pending.path))
    }
}
