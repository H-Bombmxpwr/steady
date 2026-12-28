import SwiftUI

/// A big, boxed number field for logging sets — built because the bare
/// trailing-aligned text fields were a fingertip-sized target squeezed
/// between labels.
///
/// - The whole box is the tap target, at least 44 pt tall.
/// - Focusing selects what's there, so typing "12" over a prefilled "10"
///   replaces it instead of making "1012".
/// - It writes through as you type, so tapping Log straight from the field
///   never loses the last number.
/// - Focus belongs to the caller (`focus` / `field`), so a form can move
///   between boxes with a keyboard Next button.
struct NumberBox<Field: Hashable>: View {
    @Binding var value: Double?
    var placeholder: String = ""
    var decimal = true
    var focus: FocusState<Field?>.Binding
    var field: Field

    @State private var text = ""

    private var focused: Bool { focus.wrappedValue == field }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .focused(focus, equals: field)
            .multilineTextAlignment(.center)
            .font(.system(.title3).weight(.semibold).monospacedDigit())
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focused ? Theme.accent : .clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture { focus.wrappedValue = field }
            .onAppear { text = NumberBoxText.format(value) }
            .onChange(of: text) { _, new in
                let parsed = NumberBoxText.parse(new)
                if parsed != value { value = parsed }
            }
            // A preset filling the form, or "Add Set" copying the last one.
            .onChange(of: value) { _, new in
                if !focused { text = NumberBoxText.format(new) }
            }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    // After the field is first responder, or there's nothing to select.
                    DispatchQueue.main.async {
                        UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)),
                                                        to: nil, from: nil, for: nil)
                    }
                } else {
                    text = NumberBoxText.format(value)   // tidy "135." → "135"
                }
            }
            .accessibilityLabel(placeholder)
    }
}

extension NumberBox {
    /// Whole-number variant (reps). Empty reads as 0, and 0 shows empty so
    /// the placeholder (last time's reps) can show through.
    init(int: Binding<Int>, placeholder: String = "", focus: FocusState<Field?>.Binding, field: Field) {
        self.init(value: Binding(get: { int.wrappedValue == 0 ? nil : Double(int.wrappedValue) },
                                 set: { int.wrappedValue = max(0, Int(($0 ?? 0).rounded())) }),
                  placeholder: placeholder, decimal: false, focus: focus, field: field)
    }
}

/// A lone box that manages its own focus, for screens with a single number.
struct StandaloneNumberBox: View {
    @Binding var value: Double?
    var placeholder: String = ""
    var decimal = true
    @FocusState private var focus: Bool?

    var body: some View {
        NumberBox(value: $value, placeholder: placeholder, decimal: decimal, focus: $focus, field: true)
    }
}

enum NumberBoxText {
    static func format(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    /// Accepts either decimal separator — the decimal pad types "," in many locales.
    static func parse(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        return cleaned.isEmpty ? nil : Double(cleaned)
    }
}

extension Binding where Value == Double? {
    /// Stored in pounds, shown and typed in whichever unit is picked.
    var inLiftUnits: Binding<Double?> {
        Binding(get: { wrappedValue.map { (Units.shownWeight($0) * 100).rounded() / 100 } },
                set: { wrappedValue = $0.map(Units.storedWeight) })
    }
}

/// Feet and inches, or centimeters.
struct HeightPicker: View {
    @Binding var inches: Double

    var body: some View {
        if Units.lengthUnit == "cm" {
            Picker("Height", selection: Binding(get: { Int(Units.shownLength(inches).rounded()) }, set: { inches = Units.storedLength(Double($0)) })) {
                ForEach(91...243, id: \.self) { Text("\($0) cm") }
            }
            .pickerStyle(.menu)
        } else {
            let whole = Int(inches.rounded())
            HStack {
                Text("Height")
                Spacer()
                Picker("Feet", selection: Binding(get: { whole / 12 }, set: { inches = Double($0 * 12 + whole % 12) })) {
                    ForEach(3...7, id: \.self) { Text("\($0) ft") }
                }
                .pickerStyle(.menu).labelsHidden()
                Picker("Inches", selection: Binding(get: { whole % 12 }, set: { inches = Double(whole / 12 * 12 + $0) })) {
                    ForEach(0...11, id: \.self) { Text("\($0) in") }
                }
                .pickerStyle(.menu).labelsHidden()
            }
        }
    }
}
