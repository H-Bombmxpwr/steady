import SwiftUI
import WidgetKit

/// Settings → Appearance → Widgets. Pick a widget, see it with today's real
/// numbers, and change it slot by slot.
struct WidgetLayoutSettingsView: View {
    var plan: Plan
    var profile: UserProfile
    @Environment(\.colorScheme) private var scheme

    enum Kind: String, CaseIterable, Identifiable {
        case small, medium, large, protein
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var size: WidgetSize? { WidgetSize(rawValue: rawValue) }
    }

    @State private var kind: Kind = .medium
    @State private var following = true
    @State private var metrics: [WidgetMetric] = []
    @State private var buttons: [WidgetAction] = []
    @State private var proteinTap = WidgetLayout.proteinTap
    @State private var snapshot = TodaySnapshot.sample

    private var tracked: [String] { plan.enabledGoals.map(\.rawValue) }
    private var palette: WidgetPalette {
        WidgetPalette(accent: Theme.accent, accent2: Theme.accent2, dark: scheme == .dark)
    }

    var body: some View {
        PanelForm {
            Section {
                Picker("Widget", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                preview.frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowSeparator(.hidden)

            if let size = kind.size {
                Section {
                    Toggle("Match my daily goals", isOn: Binding(get: { following }, set: { on in
                        following = on
                        metrics = WidgetLayout.defaults(for: size, trackedGoals: tracked)
                        saveMetrics()
                    }))
                    if !following {
                        slots(metrics, all: WidgetMetric.allCases, capacity: size.capacity, noun: "Dial",
                              label: \.label, icon: \.icon) { metrics = $0; saveMetrics() }
                    }
                } header: {
                    Text("Shows")
                } footer: {
                    if following { Text("Follows the goals you track in Goals & Targets. Turn this off to choose.") }
                }
            }

            if kind == .protein {
                Section {
                    Picker("Tapping it opens", selection: $proteinTap) {
                        ForEach(WidgetLayout.proteinTapChoices) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } footer: {
                    Text("For the small, medium and Lock Screen sizes.")
                }
            }

            if kind != .small {
                Section {
                    slots(buttons, all: WidgetAction.allCases, capacity: buttonCapacity, noun: "Button",
                          label: \.label, icon: \.icon) { buttons = $0; saveButtons() }
                } header: {
                    Text(kind == .protein ? "Buttons on the medium size" : "Buttons")
                } footer: {
                    Text("Add water logs right from the widget. The rest open Steady there.")
                }
            }

            Section {
                Label("Touch and hold your Home Screen, tap Edit, then Add Widget, and search for Steady.",
                      systemImage: "plus.square.on.square")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .themedForm()
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Today's numbers and targets as they are now, for the preview and
            // for the widgets themselves.
            WidgetSnapshot.build(plan: plan, profile: profile, today: plan.dayLog(on: Date())).save()
            snapshot = .load()
            load()
        }
        .onChange(of: kind) { _, _ in load() }
        .onChange(of: proteinTap) { _, action in
            WidgetLayout.proteinTap = action
            WidgetCenter.shared.reloadTimelines(ofKind: "ProteinWidget")
        }
    }

    // MARK: Slots

    /// One row per place on the widget. Choosing something that's already on
    /// it trades places, so there's never a dead end to back out of.
    @ViewBuilder
    private func slots<T: Identifiable & Hashable>(
        _ picked: [T], all: [T], capacity: Int, noun: String,
        label: KeyPath<T, String>, icon: KeyPath<T, String>, set: @escaping ([T]) -> Void
    ) -> some View {
        ForEach(0..<min(capacity, picked.count + 1), id: \.self) { i in
            let current = i < picked.count ? picked[i] : nil
            Picker(capacity == 1 ? noun : "\(noun) \(i + 1)", selection: Binding<T?>(
                get: { current },
                set: { new in
                    withAnimation(.snappy) { set(WidgetLayout.placing(new, at: i, in: picked, capacity: capacity)) }
                    Haptics.selection()
                })) {
                if current == nil || picked.count > 1 { Text("None").tag(T?.none) }
                // An empty slot only offers what isn't on the widget yet.
                ForEach(current == nil ? all.filter { !picked.contains($0) } : all) { item in
                    Label(item[keyPath: label], systemImage: item[keyPath: icon]).tag(T?.some(item))
                }
            }
            // Read out what's chosen, not just which slot this is.
            .accessibilityValue(current.map { $0[keyPath: label] } ?? "None")
            .accessibilityIdentifier("widget.\(noun.lowercased()).\(i + 1)")
        }
    }

    private var buttonCapacity: Int {
        kind == .protein ? WidgetLayout.proteinButtonCapacity : WidgetLayout.buttonCapacity
    }

    // MARK: Loading and saving

    private func load() {
        if let size = kind.size {
            following = WidgetLayout.custom(size) == nil
            metrics = WidgetLayout.metrics(for: size, trackedGoals: tracked)
            buttons = WidgetLayout.buttons(for: size)
        } else {
            buttons = WidgetLayout.proteinButtons
        }
    }

    private func saveMetrics() {
        guard let size = kind.size else { return }
        WidgetLayout.setCustom(following ? nil : metrics, for: size)
        WidgetCenter.shared.reloadTimelines(ofKind: "TodayWidget")
    }

    private func saveButtons() {
        if let size = kind.size {
            WidgetLayout.setButtons(buttons, for: size)
            WidgetCenter.shared.reloadTimelines(ofKind: "TodayWidget")
        } else {
            WidgetLayout.setProteinButtons(buttons)
            WidgetCenter.shared.reloadTimelines(ofKind: "ProteinWidget")
        }
    }

    // MARK: Preview

    private var preview: some View {
        let large = kind == .large, small = kind == .small
        return Group {
            switch kind {
            case .small: SmallTodayFace(s: snapshot, metric: metrics.first ?? .calories, palette: palette)
            case .medium: MediumTodayFace(s: snapshot, metrics: metrics, palette: palette) { buttonFaces }
            case .large: LargeTodayFace(s: snapshot, metrics: metrics, palette: palette) { buttonFaces }
            case .protein: MediumProteinFace(s: snapshot, palette: palette) { buttonFaces }
            }
        }
        .padding(16)
        .frame(maxWidth: small ? 164 : 350)
        .frame(height: large ? 366 : 164)
        .background(WidgetSky(palette: palette, date: Date(), progress: snapshot.dayProgress,
                              horizon: horizon))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline))
        .animation(.snappy, value: kind)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of the \(kind.label.lowercased()) widget")
    }

    /// Same places the widgets use: the planet's line runs through the gaps
    /// in each layout, never through a number.
    private var horizon: CGFloat {
        switch kind {
        case .small: 0.235
        case .medium: 0.92
        case .large: 0.12
        case .protein: 0.88
        }
    }

    private var buttonFaces: some View {
        ForEach(buttons) { WidgetButtonFace(action: $0, waterStep: snapshot.waterStep, palette: palette) }
    }
}
