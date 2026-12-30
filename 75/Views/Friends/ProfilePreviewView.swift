import SwiftUI

/// My own page, as friends get it: loaded back from iCloud and drawn by the
/// same screen that draws theirs.
struct ProfilePreviewView: View {
    let plan: Plan
    let profile: UserProfile
    @State private var loaded: Friend?
    @State private var live = true
    @State private var failed = false

    var body: some View {
        Group {
            if let loaded {
                FriendDetailContent(plan: plan, friend: loaded, preview: live ? .live : .lastUpload)
            } else if failed {
                ContentUnavailableView {
                    Label("Nothing to show yet", systemImage: "icloud.slash")
                } description: {
                    Text(SocialService.shared.problem ?? "Your profile hasn't reached iCloud. Check your connection.")
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                ProgressView("Loading what's in iCloud…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .brandBackground()
        .navigationTitle("As Friends See You")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        failed = false
        guard let found = await SocialService.shared.publishedProfile(plan: plan, profile: profile) else { failed = true; return }
        live = found.live
        loaded = found.friend
    }
}

extension FriendStatus {
    /// What's in a profile besides what its page shows.
    var alsoShared: [String] {
        var out: [String] = []
        let workoutCount = (moments ?? []).filter { $0.kind == FeedMoment.workout }.count
        if workoutCount > 0 { out.append("\(workoutCount) finished workout\(workoutCount == 1 ? "" : "s") in the feed: name, type, and length") }
        if (moments ?? []).contains(where: { $0.kind != FeedMoment.workout }) { out.append("Streaks and badges in the feed") }
        if workouts?.isEmpty == false { out.append("Daily workout totals, for a challenge") }
        if let lifts, !lifts.isEmpty { out.append("Heaviest sets of \(ListFormatter.localizedString(byJoining: lifts.keys.sorted())), for a challenge") }
        if miles?.isEmpty == false { out.append("Daily miles, for a challenge") }
        if steps?.isEmpty == false { out.append("Daily steps, for a challenge") }
        return out
    }
}
