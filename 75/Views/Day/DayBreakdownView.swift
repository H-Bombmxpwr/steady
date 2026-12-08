import SwiftUI

/// The full-day breakdown under the Calories / Protein summary: calories
/// left or over and where they came from, the macros against their targets,
/// and the rest of the panel.
struct DayBreakdownView: View {
    let summary: DaySummary
    var goals = NutrientGoals()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            calories
            Divider().opacity(0.5)
            VStack(spacing: 10) {
                macro(summary.protein, tint: Theme.accent)
                macro(summary.carbs, tint: .orange)
                macro(summary.fat, tint: .pink)
            }
            Divider().opacity(0.5)
            nutrients
        }
        .padding(.vertical, 6)
    }

    // MARK: Calories

    private var calories: some View {
        let over = summary.left < 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(abs(summary.left))")
                    .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(over ? Theme.danger : Theme.accent)
                Text(over ? "calories over" : "calories left")
                    .foregroundStyle(.secondary)
            }
            // goal − food − alcohol − quick-add = left
            HStack(spacing: 0) {
                part("\(summary.goal)", "goal")
                op("−")
                part("\(summary.food)", "food")
                if summary.alcohol > 0 {
                    op("−")
                    part("\(summary.alcohol)", "alcohol")
                }
                if summary.quickAdd > 0 {
                    op("−")
                    part("\(summary.quickAdd)", "quick add")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func part(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.subheadline.bold().monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func op(_ symbol: String) -> some View {
        Text(symbol).font(.subheadline).foregroundStyle(.secondary)
    }

    // MARK: Macros

    private func macro(_ m: DaySummary.Macro, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(m.name).font(.subheadline.bold())
                Spacer()
                Text("\(Int(m.grams.rounded())) / \(Int(m.target.rounded())) g")
                    .font(.subheadline.monospacedDigit())
                Text("\(summary.percentOfCalories(m))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
            // No GeometryReader / lazy grid in here: inside a Form row they
            // feed back into the list's self-sizing and crash it.
            Capsule().fill(tint.opacity(0.15))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    Capsule().fill(tint)
                        .scaleEffect(x: min(1, max(0, m.progress)), y: 1, anchor: .leading)
                }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(m.name): \(Int(m.grams.rounded())) of \(Int(m.target.rounded())) grams, \(summary.percentOfCalories(m)) percent of calories")
    }

    // MARK: Everything else

    private var nutrients: some View {
        let f = summary.facts
        let rows: [(String, String, String?)] = [
            ("Fiber", g(f.fiberGrams), "goal \(Int(goals.fiberG)) g"),
            ("Sugar", g(f.sugarGrams), nil),
            ("Sat fat", g(f.saturatedFatGrams), "limit \(Int(goals.satFatG)) g"),
            ("Trans fat", g(f.transFatGrams), nil),
            ("Cholesterol", mg(f.cholesterolMg), "limit \(Int(goals.cholesterolMg)) mg"),
            ("Sodium", mg(f.sodiumMg), "limit \(Int(goals.sodiumMg)) mg"),
            ("Potassium", mg(f.potassiumMg), nil),
            ("Calcium", mg(f.calciumMg), nil),
            ("Iron", mg(f.ironMg), nil),
        ]
        let pairs = stride(from: 0, to: rows.count, by: 2).map { Array(rows[$0..<min($0 + 2, rows.count)]) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(pairs.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(pairs[i], id: \.0) { name, value, ref in
                        nutrient(name, value, ref)
                    }
                    if pairs[i].count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    private func nutrient(_ name: String, _ value: String, _ ref: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(value).font(.caption.bold().monospacedDigit())
            }
            if let ref {
                Text(ref).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func g(_ v: Double) -> String { v < 10 && v > 0 ? String(format: "%.1f g", v) : "\(Int(v.rounded())) g" }
    private func mg(_ v: Double) -> String { v < 10 && v > 0 ? String(format: "%.1f mg", v) : "\(Int(v.rounded())) mg" }
}
