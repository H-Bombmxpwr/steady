import SwiftUI

// How the app picks between a few things. Two shapes, instead of the system's
// sliding bubble:
//
// - `TextTabs` switches what's shown below it.
// - `ChoiceRows` sets something: one short row each, ticked when chosen.

/// Plain words with a thin line under the chosen one. Nothing slides.
struct TextTabs<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    /// Shares the width equally, for a run of short ones like 1M, 3M, 6M.
    var spread = false

    init(_ title: String, selection: Binding<Value>, options: [(value: Value, label: String)], spread: Bool = false) {
        self.title = title
        _selection = selection
        self.options = options
        self.spread = spread
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal, showsIndicators: false) { row }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var row: some View {
        HStack(spacing: spread ? 0 : 24) {
            ForEach(options, id: \.value) { option in
                let chosen = option.value == selection
                Button {
                    guard !chosen else { return }
                    Haptics.selection()
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? Color.primary : Theme.textDim)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minHeight: 40)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(chosen ? Theme.accent : .clear).frame(height: 2)
                        }
                        .frame(maxWidth: spread ? .infinity : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

extension EdgeInsets {
    /// Tabs in a list row of their own: in line with the section titles, and
    /// clear of the row's rounded corners, which clip.
    static let tabs = EdgeInsets(top: 0, leading: 17, bottom: 10, trailing: 17)
}

extension TextTabs where Value: CaseIterable & Identifiable, Value.AllCases: RandomAccessCollection {
    init(_ title: String, selection: Binding<Value>, label: (Value) -> String, spread: Bool = false) {
        self.init(title, selection: selection, options: Value.allCases.map { ($0, label($0)) }, spread: spread)
    }
}

/// Rows for a form section, one for each choice, ticked when chosen.
struct ChoiceRows<Value: Hashable>: View {
    struct Option {
        let value: Value
        let label: String
        var detail: String?
    }

    @Binding var selection: Value
    let options: [Option]

    var body: some View {
        ForEach(options, id: \.value) { option in
            let chosen = option.value == selection
            Button {
                guard !chosen else { return }
                Haptics.selection()
                selection = option.value
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.label).foregroundStyle(Color.primary)
                        if let detail = option.detail { Text(detail).font(.caption).foregroundStyle(Theme.textDim) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .opacity(chosen ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

/// Easy, moderate or hard, each with what it feels like.
struct IntensityRows: View {
    @Binding var intensity: WorkoutIntensity

    var body: some View {
        ChoiceRows(selection: $intensity, options: WorkoutIntensity.allCases.map { .init(value: $0, label: $0.label, detail: $0.cue) })
    }
}
