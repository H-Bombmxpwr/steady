import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// One row of the grocery list as the Lock Screen and Home Screen see it.
struct ShoppingItem: Codable, Hashable, Identifiable {
    var id: String { key }
    let key: String
    let name: String
    let amount: String
    let store: String
}

/// The grocery list for widgets: small, already ordered, already worded.
/// The widget never loads recipes, runs the planner, or fetches anything.
///
/// The app is the only writer of `items`. A check from a widget is recorded
/// as a command in a separate journal (`ShoppingCommands`) and shown
/// optimistically in `checked`; the app applies the journal when it next
/// runs, against the list revision the check was made on, so neither side
/// overwrites the other's changes.
struct ShoppingSnapshot: Codable, Equatable {
    var revision: Int = 0
    var items: [ShoppingItem] = []
    /// Oldest first, so undo takes back the latest.
    var checked: [String] = []

    var remaining: [ShoppingItem] { items.filter { !checked.contains($0.key) } }
    var currentStore: String? { remaining.first?.store }
    var isDone: Bool { !items.isEmpty && remaining.isEmpty }

    func next(_ limit: Int) -> [ShoppingItem] {
        guard let store = currentStore else { return [] }
        return Array(remaining.filter { $0.store == store }.prefix(limit))
    }
}

struct ShoppingCommand: Codable, Hashable {
    enum Action: String, Codable { case check, undo }
    var id: String = UUID().uuidString
    var action: Action
    var key: String?
    var revision: Int
    var date: Date = Date()
}

enum ShoppingFile {
    private static var folder: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.temporaryDirectory
    }
    static var snapshotURL: URL { folder.appendingPathComponent("shopping.json") }
    static var commandsURL: URL { folder.appendingPathComponent("shopping-commands.json") }

    static func load() -> ShoppingSnapshot {
        coordinatedRead(snapshotURL).flatMap { try? JSONDecoder().decode(ShoppingSnapshot.self, from: $0) } ?? ShoppingSnapshot()
    }

    static func save(_ snapshot: ShoppingSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        coordinatedWrite(snapshotURL, data)
    }

    /// Widget side: record a check and reflect it right away.
    static func append(_ command: ShoppingCommand) {
        var snapshot = load()
        switch command.action {
        case .check:
            if let key = command.key, snapshot.items.contains(where: { $0.key == key }), !snapshot.checked.contains(key) {
                snapshot.checked.append(key)
            }
        case .undo:
            if !snapshot.checked.isEmpty { snapshot.checked.removeLast() }
        }
        save(snapshot)
        var commands = pendingCommands()
        commands.append(command)
        if let data = try? JSONEncoder().encode(commands) { coordinatedWrite(commandsURL, data) }
    }

    static func pendingCommands() -> [ShoppingCommand] {
        coordinatedRead(commandsURL).flatMap { try? JSONDecoder().decode([ShoppingCommand].self, from: $0) } ?? []
    }

    /// App side: take every pending command and clear the journal in one
    /// coordinated step, so a check landing mid-sync isn't lost.
    static func drainCommands() -> [ShoppingCommand] {
        var taken: [ShoppingCommand] = []
        let coordinator = NSFileCoordinator()
        var error: NSError?
        coordinator.coordinate(writingItemAt: commandsURL, options: .forMerging, error: &error) { url in
            if let data = try? Data(contentsOf: url),
               let commands = try? JSONDecoder().decode([ShoppingCommand].self, from: data) {
                taken = commands
            }
            try? Data("[]".utf8).write(to: url, options: .atomic)
        }
        return taken
    }

    private static func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { url in
            result = try? Data(contentsOf: url)
        }
        return result
    }

    private static func coordinatedWrite(_ url: URL, _ data: Data) {
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Live Activity

/// The list on the Lock Screen while you're in the store. Started by hand for
/// a shopping trip and ended when it's done — never left running beside the
/// day's main activity.
struct ShoppingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Row: Codable, Hashable, Identifiable {
            var id: String { key }
            let key: String
            let name: String
            let amount: String
        }
        var store: String
        var remaining: Int
        var total: Int
        var rows: [Row]
        var canUndo: Bool
    }
}

enum ShoppingLive {
    static func state(from snapshot: ShoppingSnapshot, rows: Int = 3) -> ShoppingAttributes.ContentState {
        ShoppingAttributes.ContentState(
            store: snapshot.currentStore ?? "",
            remaining: snapshot.remaining.count,
            total: snapshot.items.count,
            rows: snapshot.next(rows).map { .init(key: $0.key, name: String($0.name.prefix(40)), amount: String($0.amount.prefix(18))) },
            canUndo: !snapshot.checked.isEmpty)
    }

    static func refresh() async {
        let snapshot = ShoppingFile.load()
        let content = ActivityContent(state: state(from: snapshot), staleDate: nil)
        for activity in Activity<ShoppingAttributes>.activities {
            if snapshot.isDone || snapshot.items.isEmpty {
                await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(15 * 60)))
            } else {
                await activity.update(content)
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "ShoppingList")
    }
}

/// `LiveActivityIntent` runs from the Lock Screen while it's locked.
struct CheckGroceryItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Check off grocery item"
    static let isDiscoverable = false

    @Parameter(title: "Item") var key: String

    init() {}
    init(key: String) { self.key = key }

    func perform() async throws -> some IntentResult {
        let revision = ShoppingFile.load().revision
        ShoppingFile.append(ShoppingCommand(action: .check, key: key, revision: revision))
        await ShoppingLive.refresh()
        return .result()
    }
}

struct UndoGroceryCheckIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Undo last grocery check"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        let revision = ShoppingFile.load().revision
        ShoppingFile.append(ShoppingCommand(action: .undo, key: nil, revision: revision))
        await ShoppingLive.refresh()
        return .result()
    }
}
