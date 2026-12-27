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
struct ProteinWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayTimelineEntry

    private var s: TodaySnapshot { entry.snapshot }
    private var target: Int { max(1, s.proteinTarget) }
    private var progress: Double { Double(s.protein) / Double(target) }
    private var done: Bool { s.protein >= s.proteinTarget }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium:
            WidgetStage(date: entry.date, progress: progress, horizon: 0.88) { palette in
                MediumProteinFace(s: s, palette: palette) {
                    WidgetButtons(actions: WidgetLayout.proteinButtons, waterStep: s.waterStep, palette: palette)
                }
            }
            .widgetURL(tapURL)
        default:
            WidgetStage(date: entry.date, progress: progress) { palette in
                SmallProteinFace(s: s, palette: palette)
            }
            .widgetURL(tapURL)
        }
    }

    // MARK: Lock screen

    private var circular: some View {
        Gauge(value: min(1, progress)) {
            Image(systemName: WidgetMetric.protein.icon)
        } currentValueLabel: {
            Text("\(s.protein)")
        }
        .gaugeStyle(.accessoryCircular)
        .containerBackground(for: .widget) { Color.clear }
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
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(tapURL)
    }

    private var inline: some View {
        Text(done ? "⚡ Protein \(s.protein)g ✓" : "⚡ Protein \(s.protein)/\(s.proteinTarget)g")
            .widgetURL(tapURL)
    }
}
