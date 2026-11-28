import SwiftUI
import WidgetKit

/// Settings → Widgets: what each home-screen widget size shows.
struct WidgetLayoutSettingsView: View {
    var plan: Plan

    @State private var choices: [WidgetSize: [WidgetMetric]] = [:]
    @State private var following: [WidgetSize: Bool] = [:]
    @State private var buttons: [WidgetSize: [WidgetAction]] = [:]
    @State private var proteinTap: WidgetAction = WidgetLayout.proteinTap
    @State private var proteinButtons: [WidgetAction] = WidgetLayout.proteinButtons

    private var tracked: [String] { plan.enabledGoals.map(\.rawValue) }

    var body: some View {
        Form {
            ForEach(WidgetSize.allCases) { size in
                Section {
                    Toggle("Match my daily goals", isOn: Binding(
                        get: { following[size] ?? true },
                        set: { follow in
                            following[size] = follow
                            choices[size] = WidgetLayout.defaults(for: size, trackedGoals: tracked)
                            save(size)
                        }
                    ))
                    if following[size] == false {
                        ForEach(WidgetMetric.allCases) { metric in
                            row(metric, size: size)
                        }
                    } else {
                        Text(WidgetLayout.defaults(for: size, trackedGoals: tracked).map(\.label).joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("\(size.label) widget — what it shows")
                } footer: {
                    Text(size == .small
                         ? "Shows your streak and one ring. Tapping it opens the app."
                         : "Up to \(size.capacity), in the order you tap them.")
                }
                if size != .small {
                    Section {
                        ForEach(WidgetAction.allCases) { action in
                            buttonRow(action, size: size)
                        }
                    } header: {
                        Text("\(size.label) widget — buttons")
                    } footer: {
                        Text("Pick \(WidgetLayout.buttonCapacity), in the order they'll sit. Add water logs right from the widget; the rest open the app there.")
                    }
                }
            }
            proteinSections
        }
        .themedForm()
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for size in WidgetSize.allCases {
                let custom = WidgetLayout.custom(size)
                following[size] = custom == nil
                choices[size] = custom ?? WidgetLayout.defaults(for: size, trackedGoals: tracked)
            }
        }
    }

    private func row(_ metric: WidgetMetric, size: WidgetSize) -> some View {
        let picked = choices[size] ?? []
        let index = picked.firstIndex(of: metric)
        let full = picked.count >= size.capacity
        return Button {
            var next = picked
            if let index {
                guard next.count > 1 else { return }   // keep at least one
                next.remove(at: index)
            } else if size == .small {
                next = [metric]
            } else if !full {
                next.append(metric)
            }
            choices[size] = next
            save(size)
        } label: {
            HStack {
                Label(metric.label, systemImage: metric.icon).foregroundStyle(.primary)
                Spacer()
                if let index {
                    if size == .small {
                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                    } else {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Theme.accent))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .disabled(index == nil && full && size != .small)
    }

    private func buttonRow(_ action: WidgetAction, size: WidgetSize) -> some View {
        let picked = buttons[size] ?? WidgetLayout.buttons(for: size)
        let index = picked.firstIndex(of: action)
        let full = picked.count >= WidgetLayout.buttonCapacity
        return Button {
            var next = picked
            if let index {
                guard next.count > 1 else { return }
                next.remove(at: index)
            } else if !full {
                next.append(action)
            }
            buttons[size] = next
            WidgetLayout.setButtons(next, for: size)
            WidgetCenter.shared.reloadAllTimelines()
        } label: {
            HStack {
                Label(action.label, systemImage: action.icon).foregroundStyle(.primary)
                Spacer()
                if let index {
                    Text("\(index + 1)")
                        .font(.caption.bold())
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.accent))
                        .foregroundStyle(.white)
                }
            }
        }
        .disabled(index == nil && full)
    }

    // MARK: Protein widget

    @ViewBuilder
    private var proteinSections: some View {
        Section {
            Picker(selection: Binding(
                get: { proteinTap },
                set: { action in
                    proteinTap = action
                    WidgetLayout.proteinTap = action
                    WidgetCenter.shared.reloadTimelines(ofKind: "ProteinWidget")
                }
            )) {
                ForEach(WidgetLayout.proteinTapChoices) { action in
                    Label(action.label, systemImage: action.icon).tag(action)
                }
            } label: {
                Label("Tapping it opens", systemImage: "hand.tap")
            }
        } header: {
            Text("Protein widget")
        } footer: {
            Text("Counts today's protein up to your target as you log food. This is where the small and Lock Screen sizes go when tapped.")
        }

        Section {
            ForEach(WidgetAction.allCases) { action in
                proteinButtonRow(action)
            }
        } header: {
            Text("Protein widget — medium buttons")
        } footer: {
            Text("Pick \(WidgetLayout.proteinButtonCapacity), in the order they'll sit.")
        }
    }

    private func proteinButtonRow(_ action: WidgetAction) -> some View {
        let index = proteinButtons.firstIndex(of: action)
        let full = proteinButtons.count >= WidgetLayout.proteinButtonCapacity
        return Button {
            var next = proteinButtons
            if let index {
                guard next.count > 1 else { return }
                next.remove(at: index)
            } else if !full {
                next.append(action)
            }
            proteinButtons = next
            WidgetLayout.setProteinButtons(next)
            WidgetCenter.shared.reloadTimelines(ofKind: "ProteinWidget")
        } label: {
            HStack {
                Label(action.label, systemImage: action.icon).foregroundStyle(.primary)
                Spacer()
                if let index {
                    Text("\(index + 1)")
                        .font(.caption.bold())
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.accent))
                        .foregroundStyle(.white)
                }
            }
        }
        .disabled(index == nil && full)
    }

    private func save(_ size: WidgetSize) {
        WidgetLayout.setCustom(following[size] == false ? choices[size] : nil, for: size)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
