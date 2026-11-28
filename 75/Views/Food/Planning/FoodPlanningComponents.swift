import SwiftUI
import SwiftData

/// A dish's picture from its source, or a quiet themed tile — a missing
/// photo never looks broken, and timeline rows stay small.
struct FoodImage: View {
    let url: String?
    var cornerRadius: CGFloat = 10
    var tint: Color = Theme.foodTint

    var body: some View {
        Color.clear
            .overlay {
                if let link = url.flatMap(URL.init(string:)) {
                    AsyncImage(url: link) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: placeholder
                        default: tint.opacity(0.08)
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            tint.opacity(0.14)
            Image(systemName: "fork.knife").foregroundStyle(tint.opacity(0.55))
        }
    }
}

/// The readiness line: an icon and words, never color alone.
struct ReadinessLabel: View {
    let readiness: Readiness

    var body: some View {
        Label(readiness.line, systemImage: readiness.icon)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .accessibilityLabel("Status: \(readiness.line)")
    }

    private var color: Color {
        switch readiness.state {
        case .needsAttention: return Theme.danger
        case .thawPlanned, .needIngredients: return Theme.warn
        case .logged: return Theme.accent
        case .prepared, .packed, .thawing: return Theme.supplementTint
        default: return Theme.textDim
        }
    }
}

struct SourceBadge: View {
    let source: MealSourceKind

    var body: some View {
        Label(source.label, systemImage: source.icon)
            .font(.system(size: 10, weight: .bold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Theme.foodTint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.foodTint.opacity(0.14)))
    }
}

/// Portions in quarter steps — the user's own portion, never the batch.
struct PortionStepper: View {
    let title: String
    @Binding var servings: Double
    var range: ClosedRange<Double> = 0.25...6
    var perServingCalories: Int?

    var body: some View {
        Stepper(value: $servings, in: range, step: 0.25) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title): \(QuantityFormatter.servings(servings))")
                if let perServingCalories {
                    Text("\(Int((Double(perServingCalories) * servings).rounded())) cal")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A label with "Planned" vs "Logged" in words, so the difference never
/// depends on tint.
struct PlanStatusChip: View {
    let status: AssignmentStatus

    var body: some View {
        let (text, tint): (String, Color) = {
            switch status {
            case .planned: return ("PLANNED", Theme.foodTint)
            case .logged: return ("EATEN", Theme.accent)
            case .ateElse: return ("CHANGED", Theme.textDim)
            case .skipped: return ("SKIPPED", Theme.textDim)
            }
        }()
        TagChip(text: text, tint: tint)
    }
}

/// Small undo toast after logging, for one-tap paths.
struct UndoToast: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            Text(text).font(.subheadline.weight(.semibold)).lineLimit(2)
            Spacer(minLength: 4)
            Button("Undo", action: undo).font(.subheadline.bold())
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface2))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .padding(.horizontal)
    }
}

/// Mid-screen error text with a retry, matching Steady's other AI screens.
struct RetryRow: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
            Button(action: retry) { Label("Try again", systemImage: "arrow.clockwise") }
        }
    }
}

extension MealAssignment {
    /// "1 portion · 610 cal · 40 g protein"
    var portionLine: String {
        let n = portionNutrition
        let portion = servings == 1 ? "1 portion" : "\(QuantityFormatter.servings(servings)) portions"
        return "\(portion) · \(n.calories) cal · \(n.protein) g protein"
    }
}

/// A date-and-meal target someone is choosing food for, from Day Plan or
/// the planner. Carries everything needed to add food without re-asking.
struct MealPickTarget: Identifiable, Hashable {
    var id: String { "\(Int(date.timeIntervalSince1970))-\(occurrenceKey)" }
    let date: Date
    let meal: Meal
    let occurrenceKey: String
    let label: String
    let calories: Int
    let protein: Int
    let slot: PlannedMealSlot?

    init(slot: PlannedMealSlot) {
        date = slot.date
        meal = slot.meal
        occurrenceKey = slot.occurrenceKey
        label = slot.label
        calories = slot.calories
        protein = slot.proteinGrams
        self.slot = slot
    }

    init(date: Date, meal: Meal, label: String? = nil, calories: Int = 0, protein: Int = 0) {
        self.date = Calendar.current.startOfDay(for: date)
        self.meal = meal
        occurrenceKey = FoodOccurrence.key(for: meal)
        self.label = label ?? meal.label
        self.calories = calories
        self.protein = protein
        slot = nil
    }

    var dayName: String {
        Calendar.current.isDateInToday(date) ? "today"
            : Calendar.current.isDateInTomorrow(date) ? "tomorrow"
            : date.formatted(.dateTime.weekday(.wide))
    }
}
