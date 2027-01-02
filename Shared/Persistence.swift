import Foundation
import SwiftData

let appGroupID = "group.com.hunter.seventyfivehard"

final class PersistenceController {
    static let models: [any PersistentModel.Type] = [
        UserProfile.self,
        Plan.self,
        DayLog.self,
        WorkoutLog.self,
        FoodLog.self,
        PhotoEntry.self,
        WorkoutPreset.self,
        PresetExercise.self,
        SetLog.self,
        WorkoutScheduleEntry.self,
        Supplement.self,
        MeasurementLog.self,
        LabResult.self,
        SavedMeal.self,
        SavedMealItem.self,
        PlannedWorkout.self,
        SweatTest.self,
        CycleEntry.self,
        MealSlot.self,
        CustomExercise.self,
        // Food planning — all new tables, so existing stores migrate by
        // simply gaining them.
        MealAssignment.self,
        PrepSession.self,
        PreparedBatch.self,
        GroceryPurchase.self,
        GroceryExtra.self,
        MealPlanWindow.self
    ]

    static let shared: PersistenceController = {
        let schema = Schema(models)
        // `.none` matters: with the iCloud entitlement (for Friends), SwiftData
        // would otherwise try to mirror the whole store to CloudKit. The
        // health data stays on this device; only the Friends status is shared.
        let url = storeURL()
        backUpBeforeSchemaChange(storeAt: url)
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        do {
            let container = try ModelContainer(for: schema, configurations: [config])
            UserDefaults.standard.set(schemaVersion, forKey: schemaVersionKey)
            return PersistenceController(container: container, recoveryNote: nil)
        } catch {
            // Never "fix" a store that won't open by deleting it. The file
            // and its pre-migration copy stay exactly where they are; this
            // session runs on a scratch store and says so, and the next
            // launch (or a build that can read it) tries again.
            let scratch = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            let container = try! ModelContainer(for: schema, configurations: [scratch])
            return PersistenceController(
                container: container,
                recoveryNote: "Steady couldn't open your saved data, so nothing you do right now will be kept. Your data hasn't been touched — a copy from before this update is in the app's storage. (\(error.localizedDescription))")
        }
    }()

    let container: ModelContainer
    /// Set when the real store couldn't be opened. The app shows it rather
    /// than crashing on launch.
    let recoveryNote: String?

    private init(container: ModelContainer, recoveryNote: String?) {
        self.container = container
        self.recoveryNote = recoveryNote
    }

    /// Bump when the schema gains models or fields, so the store is copied
    /// aside once before the new build migrates it. An older build may not
    /// read a migrated store; this copy is the way back.
    static let schemaVersion = 11
    private static let schemaVersionKey = "persistence.schemaVersion"

    private static func backUpBeforeSchemaChange(storeAt url: URL) {
        let defaults = UserDefaults.standard
        let fm = FileManager.default
        guard defaults.integer(forKey: schemaVersionKey) < schemaVersion,
              fm.fileExists(atPath: url.path) else { return }
        let folder = url.deletingLastPathComponent()
            .appendingPathComponent("PreMigration-v\(schemaVersion)", isDirectory: true)
        guard !fm.fileExists(atPath: folder.path) else { return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in ["", "-shm", "-wal"] {
            let src = URL(fileURLWithPath: url.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.copyItem(at: src, to: folder.appendingPathComponent(src.lastPathComponent))
        }
    }

    /// Store lives in the App Group container so widgets can read/write it.
    /// Falls back to Documents when the group isn't provisioned. A store
    /// already in Documents is migrated (copied) into the group once.
    static func storeURL() -> URL {
        let name = "Fitness.store"
        let documentsStore = documentsURL().appendingPathComponent(name)
        guard let group = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            return documentsStore
        }
        let groupStore = group.appendingPathComponent(name)
        let fm = FileManager.default
        if !fm.fileExists(atPath: groupStore.path), fm.fileExists(atPath: documentsStore.path) {
            for suffix in ["", "-shm", "-wal"] {
                let src = documentsURL().appendingPathComponent(name + suffix)
                let dst = group.appendingPathComponent(name + suffix)
                try? fm.copyItem(at: src, to: dst)
            }
        }
        return groupStore
    }
}

extension PersistenceController {
    /// Every kind of thing Steady stores, so nothing's left out as more are
    /// added: this reads the schema's own list.
    @MainActor static func eraseEverything(_ context: ModelContext) {
        func erase<T: PersistentModel>(_ type: T.Type) {
            for item in (try? context.fetch(FetchDescriptor<T>())) ?? [] { context.delete(item) }
        }
        // Plans first: they take what belongs to them along.
        erase(Plan.self)
        for type in models where type != Plan.self { erase(type) }
        try? context.save()
    }
}
