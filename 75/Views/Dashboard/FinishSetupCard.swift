import SwiftUI

/// What setup left for later. Only for someone who has just set up, gone once
/// every row has been looked at or it's closed.
struct FinishSetupCard: View {
    static let openKey = "setup.finish.open"
    private static let seenKey = "setup.finish.seen"

    let plan: Plan
    let profile: UserProfile
    @AppStorage(openKey) private var isOpen = false
    @AppStorage(seenKey) private var seenRaw = ""
    @AppStorage(AIFoodEstimator.apiKeyKey) private var geminiKey = ""

    private struct Item: Identifiable {
        let id: String, title: String, detail: String, icon: String, tint: Color, page: SettingsPage
    }

    private var items: [Item] {
        var out = [Item(id: "targets", title: "Water, sleep and streak", detail: "\(Units.waterGoal(plan.waterGoalOunces)) and \(SleepNote.text(plan.sleepGoalHours)) a night for now",
                        icon: "drop.fill", tint: Theme.waterTint, page: .goals)]
        if profile.mode == .athlete {
            if !plan.hasTrainingFeed {
                out.insert(Item(id: "plan", title: "Your training plan",
                                detail: "From any app with a calendar link",
                                icon: "calendar.badge.plus", tint: Theme.workoutTint, page: .connections), at: 0)
            }
            out.append(Item(id: "sweat", title: "Sweat and weather", detail: "Sharper fluid and sodium targets", icon: "thermometer.sun.fill", tint: Theme.warn, page: .training))
        }
        if profile.sex != .male, !profile.cycleTracking {
            out.append(Item(id: "cycle", title: "Cycle tracking", detail: "Private, behind Face ID", icon: "circle.dotted", tint: Theme.alcoholTint, page: .training))
        }
        out.append(Item(id: "labs", title: "Blood work", detail: "Lets targets lean on your last panel", icon: "testtube.2", tint: Theme.supplementTint, page: .training))
        if geminiKey.isEmpty {
            out.append(Item(id: "ai", title: "Your own estimate key", detail: "Free, for when the shared one is busy", icon: "key.horizontal.fill", tint: Theme.foodTint, page: .food))
        }
        if !PinStore.isSet {
            out.append(Item(id: "pin", title: "Backup PIN", detail: "For when Face ID can't see you", icon: "lock.fill", tint: Theme.sleepTint, page: .data))
        }
        let seen = Set(seenRaw.split(separator: ",").map(String.init))
        return out.filter { !seen.contains($0.id) }
    }

    var body: some View {
        let items = items
        if isOpen, !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Finish setting up").font(.headline)
                    Spacer()
                    Button { withAnimation { isOpen = false } } label: {
                        Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(Theme.textDim)
                            .padding(10).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(-10)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("finish.close")
                }
                ForEach(items) { item in
                    NavigationLink {
                        SettingsView(plan: plan, profile: profile, page: item.page)
                            // On the way back, so the row doesn't leave while it's opening.
                            .onDisappear { withAnimation { seenRaw += ",\(item.id)" } }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon).foregroundStyle(item.tint).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.subheadline.weight(.medium))
                                Text(item.detail).font(.caption).foregroundStyle(Theme.textDim)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.textDim)
                        }
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("finish.\(item.id)")
                }
            }
            .padding(16)
            .panel(tint: Theme.accent)
        }
    }

    /// A new plan starts with a fresh list.
    static func offer() {
        UserDefaults.standard.set(true, forKey: openKey)
        UserDefaults.standard.removeObject(forKey: seenKey)
    }
}
