import ActivityKit
import Foundation
import UserNotifications

/// Prep reminders, in their own namespace.
///
/// Steady's other reminders (weigh-in, water, workouts, supplements) are
/// scheduled by `NotificationManager`, which now clears only its own ids.
/// This clears and rebuilds only `food.` ids. Neither can erase the other,
/// and turning prep reminders off leaves every other reminder alone.
///
/// Restrained on purpose: at most a morning "cook today" and an evening
/// "tonight" note per day, no health details in the text, and nothing about
/// streaks — a skipped prep task is never a missed goal.
@MainActor
enum FoodNotifications {
    static let prefix = "food."

    struct Reminder: Equatable {
        let id: String
        let date: DateComponents
        let title: String
        let body: String
    }

    static func make(store: FoodPlanningStore, lines: [GroceryLine]) -> [Reminder] {
        let cal = store.calendar
        let today = cal.startOfDay(for: store.now())
        let prefs = store.prefs
        var result: [Reminder] = []

        func parts(_ day: Date, _ hour: Int, _ minute: Int) -> DateComponents {
            var c = cal.dateComponents([.year, .month, .day], from: day)
            c.hour = hour
            c.minute = minute
            return c
        }

        let sessions = store.openSessions().filter { $0.plannedDate >= today }
        let cookDays = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.plannedDate) }
        for (day, group) in cookDays {
            let names = group.map(\.title).joined(separator: ", ")
            let slow = group.contains { store.recipe($0.recipeUID)?.crockPot == true }
            result.append(Reminder(id: "\(prefix)cook.\(Int(day.timeIntervalSince1970)).\(group.map(\.uid).sorted().joined().hashValue)",
                                   date: parts(day, 9, 30),
                                   title: "Cooking today",
                                   body: (slow ? "Start the slow cooker early. " : "") + names + "."))
        }

        let upcoming = store.allAssignments().filter { $0.status == .planned && $0.date > today }
        for offset in 0..<10 {
            guard let evening = cal.date(byAdding: .day, value: offset, to: today),
                  let next = cal.date(byAdding: .day, value: 1, to: evening) else { continue }
            var tasks: [String] = []
            let thaw = upcoming.filter { cal.isDate($0.date, inSameDayAs: next) && $0.storage == .freezer }
            tasks += thaw.map { "Move \($0.title) to the fridge." }
            // Packing alone isn't worth a buzz; it rides along with a thaw.
            if !tasks.isEmpty {
                let lunch = upcoming.first {
                    cal.isDate($0.date, inSameDayAs: next) && $0.meal == .lunch && prefs.isWorkDay(next, calendar: cal)
                }
                if let lunch { tasks.append("Pack \(lunch.title) for tomorrow.") }
            }
            guard !tasks.isEmpty else { continue }
            result.append(Reminder(id: "\(prefix)evening.\(Int(evening.timeIntervalSince1970))",
                                   date: parts(evening, prefs.reminderHour, prefs.reminderMinute),
                                   title: "Tonight", body: tasks.joined(separator: " ")))
        }
        let now = store.now()
        return result.filter { (cal.date(from: $0.date) ?? .distantPast) > now }
    }

    /// Cooked, or for a day or an evening that's gone.
    static func isFinished(_ id: String, store: FoodPlanningStore) -> Bool {
        let cal = store.calendar, bits = id.split(separator: ".")
        guard id.hasPrefix(prefix), bits.count >= 3, let seconds = TimeInterval(bits[2]) else { return false }
        let day = Date(timeIntervalSince1970: seconds)
        if !cal.isDate(day, inSameDayAs: store.now()) { return day < store.now() }
        return bits[1] == "cook" && !store.openSessions().contains { cal.isDate($0.plannedDate, inSameDayAs: day) }
    }

    static func reschedule(store: FoodPlanningStore, lines: [GroceryLine]) {
        let reminders = store.prefs.remindersOn ? make(store: store, lines: lines) : []
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let mine = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: mine)
            for reminder in reminders {
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                content.threadIdentifier = "food-prep"
                let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.date, repeats: false)
                center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            }
        }
    }
}

/// Writes the widget's grocery snapshot and applies checks made from it.
@MainActor
enum ShoppingPublisher {
    static func snapshot(store: FoodPlanningStore, lines: [GroceryLine]) -> ShoppingSnapshot {
        let trip = store.trip(lines: lines)
        let system = store.prefs.unitSystem
        let aisles = store.prefs.aisles
        var items: [ShoppingItem] = []
        for stop in trip.stops {
            for line in AisleOrder.sorted(stop.items.map(\.line), aisles: aisles[stop.store] ?? [:]) {
                let amount = line.toBuyText(system)
                let aisle = aisles[stop.store]?[line.key]
                items.append(ShoppingItem(key: line.key, name: line.name,
                                          amount: aisle.map { "\(AisleOrder.short($0)) · \(amount)" } ?? amount,
                                          store: stop.store))
            }
        }
        for line in AisleOrder.sorted(trip.unassigned, aisles: [:]) {
            items.append(ShoppingItem(key: line.key, name: line.name, amount: line.toBuyText(system), store: "Groceries"))
        }
        // Things bought today stay on the widget, checked, so the trip reads
        // as progress rather than a list that shrinks under your thumb.
        let today = Calendar.current.startOfDay(for: Date())
        let boughtToday = store.activePurchases().filter { !$0.isUse && $0.date >= today }
        var checked: [String] = []
        for purchase in boughtToday where !checked.contains(purchase.key) {
            if let line = lines.first(where: { $0.key == purchase.key }), line.isCovered {
                checked.append(purchase.key)
                if !items.contains(where: { $0.key == line.key }) {
                    items.append(ShoppingItem(key: line.key, name: line.name, amount: "Bought",
                                              store: trip.stops.first?.store ?? "Groceries"))
                }
            }
        }
        let previous = ShoppingFile.load()
        var next = ShoppingSnapshot(revision: previous.revision, items: items, checked: checked)
        if next.items != previous.items || next.checked != previous.checked { next.revision += 1 }
        return next
    }

    static func publish(store: FoodPlanningStore, lines: [GroceryLine]) {
        let next = snapshot(store: store, lines: lines)
        if next != ShoppingFile.load() {
            ShoppingFile.save(next)
            Task { await ShoppingLive.refresh() }
        }
    }

    /// Apply widget checks. A check for an item no longer on the list (the
    /// plan changed in between) is dropped rather than buying the wrong
    /// thing; an undo takes back the most recent check.
    static func applyWidgetCommands(store: FoodPlanningStore) {
        let commands = ShoppingFile.drainCommands()
        guard !commands.isEmpty else { return }
        FoodSideEffects.suspended = true
        defer { FoodSideEffects.suspended = false }
        let published = ShoppingFile.load()
        var stack: [String] = []
        var bought: [String] = published.checked
        for command in commands.sorted(by: { $0.date < $1.date }) {
            let lines = store.groceryLines()
            switch command.action {
            case .check:
                guard let key = command.key, let line = lines.first(where: { $0.key == key }) else { continue }
                if !line.isCovered {
                    try? store.markBought(line, store: published.items.first { $0.key == key }?.store)
                }
                stack.append(key)
            case .undo:
                let key = stack.popLast() ?? bought.popLast()
                guard let key, let line = lines.first(where: { $0.key == key }) else { continue }
                try? store.unmarkBought(line)
            }
        }
        FoodSideEffects.suspended = false
        FoodSideEffects.publish(store: store)
    }

    static var canUseLiveShopping: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    static var isLiveShopping: Bool { !Activity<ShoppingAttributes>.activities.isEmpty }

    static func startLiveShopping(store: FoodPlanningStore) throws {
        let snapshot = snapshot(store: store, lines: store.groceryLines())
        ShoppingFile.save(snapshot)
        _ = try Activity.request(attributes: ShoppingAttributes(),
                                 content: ActivityContent(state: ShoppingLive.state(from: snapshot), staleDate: nil))
    }

    static func stopLiveShopping() {
        Task {
            for activity in Activity<ShoppingAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
