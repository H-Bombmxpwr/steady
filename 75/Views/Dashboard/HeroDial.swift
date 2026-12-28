import SwiftUI

/// One big calorie dial. What rides along with it (protein, water, the other
/// macros) is a thin arc inside, named and counted beside it.
struct HeroDial: View {
    struct Arc: Identifiable {
        let label: String
        let have: Int
        let goal: Int
        let unit: String
        let tint: Color
        /// When the amounts aren't shown as they're counted: liters of water.
        var haveText: String? = nil
        var goalText: String? = nil
        var haveShown: String { haveText ?? "\(have)" }
        var goalShown: String { goalText ?? "\(goal)" }
        var id: String { label }
        var share: Double { Double(have) / Double(max(1, goal)) }
    }

    let eaten: Int
    let budget: Int
    var arcs: [Arc] = []
    var size: CGFloat = 178

    private var left: Int { budget - eaten }
    private var tint: Color { left < 0 ? Theme.danger : Theme.foodTint }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { dial; legend }
            VStack(spacing: 12) { dial; legend }
        }
        .frame(maxWidth: .infinity)
    }

    private var dial: some View {
        ZStack {
            TickGauge(value: Double(eaten) / Double(max(1, budget)), tint: tint, ticks: 61)
            ForEach(Array(arcs.enumerated()), id: \.element.id) { i, arc in
                ring(arc.share, arc.tint).padding(size * 0.225 + CGFloat(i) * 7)
            }
            VStack(spacing: -1) {
                Text(abs(left).formatted())
                    .font(Theme.readout(arcs.count > 2 ? 27 : 32))
                    .foregroundStyle(left < 0 ? Theme.danger : .primary)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(left < 0 ? "cal over" : "cal left")
                    .font(.caption2).foregroundStyle(Theme.textDim)
            }
            .frame(width: size * 0.36)
        }
        .frame(width: size, height: size)
        .padding(.bottom, -size * 0.1)   // the scale is open at the foot
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: eaten)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calories, \(abs(left)) \(left < 0 ? "over" : "left")")
        .accessibilityIdentifier("dashboard.dial")
    }

    private func ring(_ share: Double, _ tint: Color) -> some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(tint.opacity(0.16), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            if share > 0 {
                Circle().trim(from: 0, to: 0.75 * min(1, share)).stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            }
        }
        .rotationEffect(.degrees(135))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(arcs) { arc in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Circle().fill(arc.tint).frame(width: 6, height: 6)
                        Text(arc.label).font(.caption).foregroundStyle(Theme.textDim)
                        if arc.have >= arc.goal {
                            Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(arc.tint)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(arc.haveShown).font(Theme.readout(20)).contentTransition(.numericText())
                        Text("/ \(arc.goalShown) \(arc.unit)").font(.caption).foregroundStyle(Theme.textDim)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(arc.label), \(arc.haveShown) of \(arc.goalShown) \(arc.unit)")
            }
        }
        .fixedSize()
    }
}

/// A card whose goal is met folds to one line with a check. A tap opens it.
struct Folding<Full: View>: View {
    let done: Bool
    let title: String
    let line: String
    let tint: Color
    @ViewBuilder var full: Full
    @State private var open = false

    var body: some View {
        if done && !open {
            Button {
                Haptics.tap()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { open = true }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(tint)
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Text(line).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textDim).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(Theme.textDim)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .panel()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows the whole card")
            .accessibilityIdentifier("folded.\(title.lowercased())")
        } else {
            full
        }
    }
}

/// What the greeting shrinks to once you scroll.
struct CaloriesLeftPill: View {
    let eaten: Int
    let budget: Int

    var body: some View {
        let left = budget - eaten
        HStack(spacing: 6) {
            TickGauge(value: Double(eaten) / Double(max(1, budget)), tint: left < 0 ? Theme.danger : Theme.foodTint, ticks: 17)
                .frame(width: 22, height: 22)
            Text(abs(left).formatted()).font(.headline.monospacedDigit())
            Text(left < 0 ? "over" : "left").font(.subheadline).foregroundStyle(Theme.textDim)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(abs(left)) calories \(left < 0 ? "over" : "left")")
        .accessibilityIdentifier("dashboard.slim")
    }
}
