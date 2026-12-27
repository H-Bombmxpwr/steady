import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// The grocery list on the Home Screen and Lock Screen. It reads the small
// snapshot the app publishes and never loads recipes, runs the planner, or
// fetches anything. Checks go into a command journal the app reconciles.

/// One big tap target per item — you're holding a basket.
struct ShoppingRowView: View {
    let key: String
    let name: String
    let amount: String

    var body: some View {
        Button(intent: CheckGroceryItemIntent(key: key)) {
            HStack(spacing: 10) {
                Image(systemName: "circle").font(.title3).foregroundStyle(accent)
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text(amount).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bought \(name)")
    }
}

struct ShoppingHeaderView: View {
    let store: String
    let remaining: Int
    let canUndo: Bool

    var body: some View {
        HStack {
            Label(store.isEmpty ? "Groceries" : store, systemImage: "cart.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
            Spacer()
            Text("\(remaining) left").font(.caption).foregroundStyle(.secondary)
            if canUndo {
                Button(intent: UndoGroceryCheckIntent()) {
                    Image(systemName: "arrow.uturn.backward.circle").font(.body)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo")
            }
        }
    }
}

struct ShoppingEntry: TimelineEntry {
    let date: Date
    let snapshot: ShoppingSnapshot
}

struct ShoppingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShoppingEntry {
        ShoppingEntry(date: .now, snapshot: ShoppingSnapshot(items: [
            ShoppingItem(key: "a", name: "Chicken breast", amount: "2 lb", store: "Your store"),
            ShoppingItem(key: "b", name: "Broccoli", amount: "1 lb", store: "Your store"),
            ShoppingItem(key: "c", name: "Greek yogurt", amount: "32 oz", store: "Your store")
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (ShoppingEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : ShoppingEntry(date: .now, snapshot: ShoppingFile.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShoppingEntry>) -> Void) {
        // Nothing changes on a clock; the app and the check buttons reload it.
        completion(Timeline(entries: [ShoppingEntry(date: .now, snapshot: ShoppingFile.load())], policy: .never))
    }
}

struct ShoppingListWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ShoppingList", provider: ShoppingProvider()) { entry in
            WidgetStage(date: entry.date, progress: entry.snapshot.isDone ? 1 : 0, horizon: 0.22) { _ in
                ShoppingWidgetEntryView(entry: entry)
            }
                .widgetURL(URL(string: "seventyfive://groceries"))
        }
        .configurationDisplayName("Grocery List")
        .description("Check items off without opening Steady.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct ShoppingWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ShoppingEntry

    var body: some View {
        let snapshot = entry.snapshot
        let rows = family == .systemLarge ? 9 : 3
        VStack(alignment: .leading, spacing: 7) {
            if snapshot.items.isEmpty {
                Label("Groceries", systemImage: "cart.fill").font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                Text("Your list shows up here once you've planned meals with recipes.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if snapshot.isDone {
                Spacer(minLength: 0)
                Label("All done. Nice work.", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(accent)
                Spacer(minLength: 0)
            } else {
                ShoppingHeaderView(store: snapshot.currentStore ?? "", remaining: snapshot.remaining.count,
                                   canUndo: !snapshot.checked.isEmpty)
                ForEach(snapshot.next(rows)) { ShoppingRowView(key: $0.key, name: $0.name, amount: $0.amount) }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Started by hand for a trip, ended when it's done. It never runs alongside
/// the day's own activity for longer than the trip.
struct ShoppingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShoppingAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                if context.state.rows.isEmpty {
                    Label("All done. Nice work.", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(accent)
                } else {
                    ShoppingHeaderView(store: context.state.store, remaining: context.state.remaining, canUndo: context.state.canUndo)
                    ForEach(context.state.rows) { ShoppingRowView(key: $0.key, name: $0.name, amount: $0.amount) }
                }
            }
            .padding(14)
            .activityBackgroundTint(Color.black.opacity(0.6))
            .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        ShoppingHeaderView(store: context.state.store, remaining: context.state.remaining, canUndo: context.state.canUndo)
                        ForEach(context.state.rows.prefix(2)) { ShoppingRowView(key: $0.key, name: $0.name, amount: $0.amount) }
                    }
                }
            } compactLeading: {
                Image(systemName: "cart.fill").foregroundStyle(accent)
            } compactTrailing: {
                Text("\(context.state.remaining)").foregroundStyle(accent)
            } minimal: {
                Text("\(context.state.remaining)").foregroundStyle(accent)
            }
        }
    }
}
