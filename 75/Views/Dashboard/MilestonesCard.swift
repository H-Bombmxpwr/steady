import SwiftUI

/// One badge: its picture, name, and how far along it is when it's locked.
struct BadgeMedal: View {
    let badge: Milestone
    var size: CGFloat = 46
    var showsProgress = false

    var body: some View {
        VStack(spacing: 5) {
            Image(icon: badge.icon)
                .font(.system(size: size * 0.41, weight: .bold))
                .foregroundStyle(badge.earned ? .white : Color.secondary)
                .frame(width: size, height: size)
                .background(Circle().fill(badge.earned
                    ? AnyShapeStyle(LinearGradient(colors: [badge.tint, badge.tint.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    : AnyShapeStyle(Theme.surface2)))
                .overlay {
                    if !badge.earned {
                        Circle().trim(from: 0, to: badge.progress).rotation(.degrees(-90))
                            .stroke(badge.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
            Text(badge.label)
                .font(.caption2)
                .foregroundStyle(badge.earned ? .primary : Theme.textDim)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if showsProgress {
                Text(badge.earned ? BadgeBook.dates[badge.id]?.formatted(date: .abbreviated, time: .omitted) ?? "Earned" : badge.soFar)
                    .font(.caption2).foregroundStyle(Theme.textDim)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.earned ? "\(badge.label), earned" : "\(badge.label), \(badge.soFar)")
    }
}

/// The best badge of each kind, then the closest ones to earn.
struct MilestonesCard: View {
    let plan: Plan
    let profile: UserProfile
    @State private var milestones: [Milestone] = []

    var body: some View {
        Card(title: "Milestones", icon: "rosette", tint: Theme.warn) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Milestone.highlights(milestones)) { BadgeMedal(badge: $0).frame(width: 74) }
                }
                .padding(.vertical, 2)
            }
            NavigationLink { BadgeCaseView(plan: plan, profile: profile) } label: {
                Text("See all \(milestones.count), \(milestones.filter(\.earned).count) earned")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("milestones.all")
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .dataRefreshed)) { _ in load() }
    }

    private func load() {
        milestones = Milestone.all(plan: plan, targets: TargetBook(profile: profile, plan: plan))
    }
}

/// Every badge there is, earned and not.
struct BadgeCaseView: View {
    let plan: Plan
    let profile: UserProfile
    @State private var milestones: [Milestone] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if SocialService.shared.isCreator { CreatorCard().padding(.vertical, 8) }
                ForEach(Milestone.Group.allCases.filter { g in milestones.contains { $0.group == g } }) { group in
                    let badges = milestones.filter { $0.group == group }
                    Card(title: "\(group.label) · \(badges.filter(\.earned).count) of \(badges.count)") { BadgeGrid(badges: badges, showsProgress: true) }
                }
            }
            .padding()
        }
        .brandBackground()
        .navigationTitle("Badges")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { milestones = Milestone.all(plan: plan, targets: TargetBook(profile: profile, plan: plan)) }
    }
}

struct BadgeGrid: View {
    let badges: [Milestone]
    var showsProgress = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10, alignment: .top)], spacing: 16) {
            ForEach(badges) { BadgeMedal(badge: $0, size: 52, showsProgress: showsProgress) }
        }
        .padding(.vertical, 2)
    }
}

/// Notices a badge the moment a dashboard comes up, in every mode: writes it
/// down, and says so once.
struct BadgeWatch: ViewModifier {
    let plan: Plan
    let profile: UserProfile
    @State private var fresh: [Milestone] = []

    func body(content: Content) -> some View {
        content
            .overlay {
                if let first = fresh.first {
                    ZStack(alignment: .top) {
                        ConfettiView()
                        Label { Text(fresh.count == 1 ? first.label : "\(first.label) and \(fresh.count - 1) more") } icon: { Image(icon: first.icon).foregroundStyle(first.tint) }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Capsule().fill(Theme.surface))
                            .overlay(Capsule().strokeBorder(first.tint.opacity(0.5)))
                            .padding(.top, 60)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .onAppear(perform: look)
            .onReceive(NotificationCenter.default.publisher(for: .dataRefreshed)) { _ in look() }
    }

    private func look() {
        let new = BadgeBook.note(Milestone.all(plan: plan, targets: TargetBook(profile: profile, plan: plan)))
        guard !new.isEmpty else { return }
        SocialService.shared.shareNew(new)
        withAnimation { fresh = new }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { withAnimation { fresh = [] } }
    }
}

// MARK: - Confetti

/// Lightweight one-shot confetti burst for newly earned milestones.
struct ConfettiView: View {
    @State private var fall = false

    private struct Piece: Identifiable {
        let id = UUID()
        let x: CGFloat          // 0...1 across the width
        let delay: Double
        let size: CGFloat
        let rotation: Double
        let color: Color
    }

    private let pieces: [Piece] = {
        let palette: [Color] = [Theme.accent, Theme.accent2, Theme.warn,
                                Theme.foodTint, Theme.waterTint,
                                Theme.weightTint, Theme.photoTint]
        return (0..<42).map { _ in
            Piece(x: .random(in: 0...1),
                  delay: .random(in: 0...0.5),
                  size: .random(in: 6...11),
                  rotation: .random(in: -540...540),
                  color: palette.randomElement()!)
        }
    }()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(pieces) { p in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(p.color)
                        .frame(width: p.size, height: p.size * 0.6)
                        .rotationEffect(.degrees(fall ? p.rotation : 0))
                        .position(x: p.x * geo.size.width,
                                  y: fall ? geo.size.height + 30 : -30)
                        .animation(.easeIn(duration: 2.1).delay(p.delay), value: fall)
                        .opacity(fall ? 0.9 : 1)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onAppear {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            fall = true
        }
    }
}
