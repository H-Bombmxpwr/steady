import WidgetKit
import SwiftUI

// MARK: - Protein widget

/// A single-purpose protein tracker: grams count up toward today's target as
/// food is logged (every food edit calls `WidgetSnapshot.refreshTotals`, which
/// reloads this timeline too). Protein comes from food, so there's no in-place
/// "+" like water — tapping opens food logging instead.
struct ProteinWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ProteinWidget", provider: TodayProvider()) { entry in
            ProteinWidgetView(entry: entry)
        }
        .configurationDisplayName("Protein")
        .description("Today's protein counting up to your target. Pick what a tap opens in Settings → Widgets.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// Where a whole-widget tap goes — Settings → Widgets → Protein widget.
private var tapURL: URL { WidgetLayout.proteinTap.url ?? URL(string: "seventyfive://log-food")! }
private let met = Color(red: 0.29, green: 0.87, blue: 0.50)

struct ProteinWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayTimelineEntry

    private var s: TodaySnapshot { entry.snapshot }
    private var target: Int { max(1, s.proteinTarget) }
    private var progress: Double { Double(s.protein) / Double(target) }
    private var left: Int { max(0, s.proteinTarget - s.protein) }
    private var done: Bool { s.protein >= s.proteinTarget }

    private var ringStyle: AnyShapeStyle {
        done ? AnyShapeStyle(met)
             : AnyShapeStyle(LinearGradient(colors: [accent, accent2],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Home screen

    private var small: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: WidgetMetric.protein.icon)
                Text("Protein")
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            ring(lineWidth: 9, headline: .title2)
        }
        .widgetURL(tapURL)
        .containerBackground(for: .widget) { widgetBackground }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            ring(lineWidth: 10, headline: .title2)
                .frame(width: 110)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Protein", systemImage: WidgetMetric.protein.icon)
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Text(done ? "Target hit 🎉" : "\(left)g to go")
                        .font(.system(.headline, design: .rounded).bold())
                        .foregroundStyle(done ? met : .primary)
                    Text("\(Int((min(progress, 9.99) * 100).rounded()))% of \(s.proteinTarget)g")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(WidgetLayout.proteinButtons) { action in
                        button(action)
                    }
                }
            }
        }
        .containerBackground(for: .widget) { widgetBackground }
    }

    /// Grams eaten over the target, with the ring filling as it counts up.
    private func ring(lineWidth: CGFloat, headline: Font.TextStyle) -> some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, progress))
                .stroke(ringStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(s.protein)g")
                    .font(.system(headline, design: .rounded).bold())
                    .contentTransition(.numericText(value: Double(s.protein)))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("of \(s.proteinTarget)g")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
        }
    }

    /// Same behavior as the Today widget's buttons: water logs in place, the
    /// rest open the app there.
    @ViewBuilder
    private func button(_ action: WidgetAction) -> some View {
        let tint: Color = switch action {
        case .logWater: accent2
        case .today: .orange
        default: accent
        }
        if action == .logWater {
            Button(intent: LogWaterIntent()) {
                buttonLabel(action.icon, "+\(s.waterStep)oz", tint)
            }
            .buttonStyle(.plain)
        } else if let url = action.url {
            Link(destination: url) {
                buttonLabel(action.icon, action.shortLabel, tint)
            }
        }
    }

    private func buttonLabel(_ icon: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption)
            Text(text)
                .font(.system(.caption2, design: .rounded).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.1)))
        .foregroundStyle(tint)
    }

    // MARK: Lock screen

    private var circular: some View {
        Gauge(value: min(1, progress)) {
            Image(systemName: WidgetMetric.protein.icon)
        } currentValueLabel: {
            Text("\(s.protein)")
        }
        .gaugeStyle(.accessoryCircular)
        .widgetURL(tapURL)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Protein", systemImage: WidgetMetric.protein.icon)
                .font(.headline)
            Text("\(s.protein) / \(s.proteinTarget) g")
            Gauge(value: min(1, progress)) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
        }
        .font(.caption)
        .widgetURL(tapURL)
    }

    private var inline: some View {
        Text(done ? "⚡ Protein \(s.protein)g ✓" : "⚡ Protein \(s.protein)/\(s.proteinTarget)g")
    }
}
