import SwiftUI
import Charts

/// Every weigh-in, on a real date axis, with the progress photos taken along
/// the way. Opened from the Stats weight chart or the Dashboard weight card.
///
/// Follows the weight lock (hidden weight stays hidden until unlocked), and
/// photos keep their own lock. The app-switcher privacy cover applies here
/// as it does everywhere.
struct WeightHistoryView: View {
    let plan: Plan

    @EnvironmentObject private var appLock: AppLockManager
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false
    @AppStorage("chart.showGoal") private var showGoal = true
    @AppStorage("weightHistory.range") private var rangeRaw = WeightHistory.Range.quarter.rawValue

    /// The day the card shows; nil means the latest.
    @State private var selected: Date?
    /// Live position while a finger is on the chart.
    @State private var scrub: Date?
    @State private var viewer: PhotoViewerRequest?

    private var range: WeightHistory.Range { WeightHistory.Range(rawValue: rangeRaw) ?? .quarter }

    var body: some View {
        Group {
            if hideWeight && !appLock.isUnlocked(.weight) {
                LockGate(area: .weight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Weight History")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $viewer) { req in
            PhotoDetailView(items: req.items, initialIndex: req.index)
        }
    }

    // MARK: Content

    private var content: some View {
        let history = WeightHistory.from(plan: plan)
        let visible = history.entries(in: range)
        let focus = selectedEntry(in: visible)
        return ScrollView {
            VStack(spacing: 16) {
                Picker("Range", selection: $rangeRaw) {
                    ForEach(WeightHistory.Range.allCases) { r in Text(r.rawValue).tag(r.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: rangeRaw) { _, _ in selected = nil }

                if visible.contains(where: { $0.weight != nil }) {
                    Card {
                        chart(visible, focus: focus)
                    }
                    if let focus {
                        selectionCard(focus, history: history, visible: visible)
                    }
                    tiles(WeightHistory.summary(visible))
                    entryList(visible)
                } else {
                    Card {
                        Text("No weigh-ins in this range yet. Log your weight on the Day screen and it shows up here.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textDim)
                    }
                }
            }
            .padding()
        }
    }

    private func selectedEntry(in visible: [WeightHistory.Entry]) -> WeightHistory.Entry? {
        if let scrub { return WeightHistory.nearest(to: scrub, in: visible) }
        if let selected, let hit = visible.first(where: { $0.date == selected }) { return hit }
        return visible.last { $0.weight != nil } ?? visible.last
    }

    // MARK: Chart

    private func chart(_ visible: [WeightHistory.Entry], focus: WeightHistory.Entry?) -> some View {
        let weighed = visible.filter { $0.weight != nil }
        var values = (weighed.compactMap(\.weight) + weighed.compactMap(\.trend)).map(Units.shownWeight)
        let goal = Units.shownWeight(plan.goalWeight)
        if showGoal { values.append(goal) }
        let lo = (values.min() ?? 0) - 1.5
        let hi = (values.max() ?? 1) + 1.5
        let tick = (hi - lo) * 0.07
        let start = range.start(from: Date()) ?? (visible.first?.date ?? Date())
        let end = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)

        return Chart {
            ForEach(weighed) { e in
                LineMark(x: .value("Date", e.date), y: .value("Trend", Units.shownWeight(e.trend ?? e.weight!)),
                         series: .value("Series", "trend"))
                    .foregroundStyle(Theme.gradient)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
            ForEach(weighed) { e in
                PointMark(x: .value("Date", e.date), y: .value("Weight", Units.shownWeight(e.weight!)))
                    .foregroundStyle(Theme.weightTint)
                    .symbolSize(22)
            }
            if showGoal {
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(Theme.warn.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(visible.filter { !$0.photos.isEmpty }) { e in
                RuleMark(x: .value("Date", e.date), yStart: .value("Weight", lo), yEnd: .value("Weight", lo + tick))
                    .foregroundStyle(Color.pink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            if let focus {
                RuleMark(x: .value("Date", focus.date))
                    .foregroundStyle(Theme.textDim.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                if let w = focus.weight {
                    PointMark(x: .value("Date", focus.date), y: .value("Weight", Units.shownWeight(w)))
                        .foregroundStyle(Theme.weightTint)
                        .symbolSize(110)
                }
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: lo...hi)
        .chartXSelection(value: $scrub)
        .onChange(of: scrub) { _, new in
            if let new, let hit = WeightHistory.nearest(to: new, in: visible) { selected = hit.date }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisValueLabel().foregroundStyle(Theme.textDim)
                AxisGridLine().foregroundStyle(Theme.hairline)
            }
        }
        .chartYAxis {
            AxisMarks {
                AxisValueLabel().foregroundStyle(Theme.textDim)
                AxisGridLine().foregroundStyle(Theme.hairline)
            }
        }
        .frame(height: 230)
        .accessibilityLabel("Weight chart. Drag to pick a day.")
    }

    // MARK: Selected day

    private func selectionCard(_ e: WeightHistory.Entry, history: WeightHistory,
                               visible: [WeightHistory.Entry]) -> some View {
        Card(tint: Theme.weightTint) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    if let w = e.weight {
                        Text(Self.lb(w))
                            .font(Theme.readout(34))
                        Text(Units.weightUnit).foregroundStyle(Theme.textDim)
                    } else {
                        Text("Photo day").font(.title2.bold())
                    }
                    Spacer()
                    Text(e.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                }
                if e.weight != nil {
                    HStack(spacing: 14) {
                        if let t = e.trend {
                            Label("Trend \(Self.lb(t))", systemImage: "waveform.path.ecg")
                        }
                        if let c = e.change {
                            Text("\(Self.signed(c)) vs previous")
                                .foregroundStyle(c <= 0 ? Theme.accent : Theme.danger)
                        }
                    }
                    .font(.footnote)
                }
                photosRow(for: e, history: history, visible: visible)
            }
        }
    }

    @ViewBuilder
    private func photosRow(for e: WeightHistory.Entry, history: WeightHistory,
                           visible: [WeightHistory.Entry]) -> some View {
        if !e.photos.isEmpty {
            if appLock.photosUnlocked {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(e.photos, id: \.self) { file in
                            thumb(file, width: 72, height: 100) { openViewer(at: file, visible: visible) }
                        }
                    }
                }
            } else {
                photoLockRow(count: e.photos.count)
            }
        } else if let near = history.nearestPhoto(to: e.date) {
            let days = Calendar.current.dateComponents([.day], from: e.date, to: near.date).day ?? 0
            Button {
                withAnimation { selected = near.date; scrub = nil }
            } label: {
                Label("Nearest photo: \(near.date.formatted(.dateTime.month(.abbreviated).day())) · \(abs(days)) day\(abs(days) == 1 ? "" : "s") \(days < 0 ? "earlier" : "later")",
                      systemImage: "photo")
                    .font(.footnote)
            }
        }
    }

    private func photoLockRow(count: Int) -> some View {
        Button {
            appLock.unlock(.photos)
        } label: {
            Label("\(count) progress photo\(count == 1 ? "" : "s") — tap to unlock", systemImage: "lock.fill")
                .font(.footnote)
        }
    }

    // MARK: Tiles

    private func tiles(_ s: WeightHistory.Summary) -> some View {
        HStack(spacing: 10) {
            tile(s.change.map(Self.signed) ?? "—", "Change",
                 tint: (s.change ?? 0) <= 0 ? Theme.accent : Theme.danger)
            tile(s.lowest?.weight.map(Self.lb) ?? "—", "Lowest",
                 sub: s.lowest?.date.formatted(.dateTime.month(.abbreviated).day()), tint: Theme.weightTint)
            tile(s.highest?.weight.map(Self.lb) ?? "—", "Highest",
                 sub: s.highest?.date.formatted(.dateTime.month(.abbreviated).day()), tint: Theme.weightTint)
        }
    }

    private func tile(_ value: String, _ label: String, sub: String? = nil, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(.title3).weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label).font(.caption.bold()).foregroundStyle(Theme.textDim)
            if let sub { Text(sub).font(.caption2).foregroundStyle(Theme.textDim) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }

    // MARK: Entries

    private func entryList(_ visible: [WeightHistory.Entry]) -> some View {
        Card(title: "Entries", icon: "list.bullet", tint: Theme.weightTint) {
            LazyVStack(spacing: 0) {
                ForEach(visible.reversed()) { e in
                    entryRow(e, visible: visible)
                    if e.id != visible.first?.id { Divider().opacity(0.4) }
                }
            }
        }
    }

    private func entryRow(_ e: WeightHistory.Entry, visible: [WeightHistory.Entry]) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation { selected = e.date; scrub = nil }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    HStack(spacing: 8) {
                        Text(e.weight.map { Units.weight($0, 1...1) } ?? "Photo only")
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(e.weight == nil ? Theme.textDim : .primary)
                        if let c = e.change {
                            Text(Self.signed(c))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(c <= 0 ? Theme.accent : Theme.danger)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !e.photos.isEmpty {
                if appLock.photosUnlocked {
                    HStack(spacing: 4) {
                        ForEach(e.photos.prefix(3), id: \.self) { file in
                            thumb(file, width: 36, height: 48) { openViewer(at: file, visible: visible) }
                        }
                    }
                } else {
                    Button { appLock.unlock(.photos) } label: {
                        Image(systemName: "lock.fill").foregroundStyle(Color.pink)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Unlock progress photos")
                }
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Photos

    private func thumb(_ file: String, width: CGFloat, height: CGFloat,
                       open: @escaping () -> Void) -> some View {
        Button(action: open) {
            Group {
                if let img = UIImage(contentsOfFile: photosDir().appendingPathComponent(file).path) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Rectangle().fill(Theme.surface2)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open progress photo")
    }

    /// Full screen, paging through every photo in range, captioned with the
    /// date and that day's weight.
    private func openViewer(at file: String, visible: [WeightHistory.Entry]) {
        let items = visible.flatMap { e in
            e.photos.map { PhotoItem(dayNumber: 0, date: e.date, filename: $0, weight: e.weight) }
        }
        guard let index = items.firstIndex(where: { $0.filename == file }) else { return }
        viewer = PhotoViewerRequest(items: items, index: index)
    }

    // MARK: Formatting

    static func lb(_ v: Double) -> String { Units.weightValue(v, 1...1) }
    static func signed(_ v: Double) -> String { "\(Units.weightChange(v)) \(Units.weightUnit)" }
}

private struct PhotoViewerRequest: Identifiable {
    let id = UUID()
    let items: [PhotoItem]
    let index: Int
}

/// The weight card's way in: a "History" row that reads as a button.
struct WeightHistoryLinkLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Spacer()
            Text("History")
            Image(systemName: "chevron.right")
        }
        .font(.footnote.bold())
        .foregroundStyle(Theme.weightTint)
    }
}
