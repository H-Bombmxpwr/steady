import SwiftData
import SwiftUI

/// What Discover would show first, on the dashboard. Uses the list already on
/// the phone: nothing is downloaded, and no site is opened for a picture,
/// until Discover itself is.
struct DiscoverDashCard: View {
    let plan: Plan
    let profile: UserProfile
    @Query(sort: \MealAssignment.createdAt) private var assignments: [MealAssignment]
    @State private var isOpen = false
    @State private var picks: [DiscoverCard] = []

    var body: some View {
        Button { isOpen = true } label: {
            Card(title: "Discover", icon: "safari.fill", tint: Theme.foodTint, opens: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if picks.isEmpty {
                        Text("Healthy recipes, short videos, and what's new at your restaurants.")
                            .font(.subheadline).foregroundStyle(Theme.textDim)
                    }
                    ForEach(picks) { pick in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pick.item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(line(pick)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            // Blood work is never the reason without saying so.
                            if let match = pick.bloodWork {
                                Label("Blood work: \(match.label)", icon: "testtube.2")
                                    .font(.caption2.weight(.medium)).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discover.card")
        .onAppear(perform: pick)
        .sheet(isPresented: $isOpen, onDismiss: pick) {
            NavigationStack { DiscoverView(plan: plan, profile: profile) }.themedRoot()
        }
    }

    private func line(_ card: DiscoverCard) -> String {
        ([card.fit == .unknown ? nil : card.fit.text] + card.reasons.prefix(1).map { $0 } + [card.item.source]).compactMap { $0 }.joined(separator: " · ")
    }

    /// Worked out when the card comes up, not on every redraw.
    private func pick() {
        let context = DiscoverContext.make(plan: plan, profile: profile, assignments: assignments)
        picks = Array(DiscoverRanker.cards(from: DiscoverStore.shared.feed, for: context).prefix(2))
    }
}
