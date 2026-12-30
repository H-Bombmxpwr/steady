import Foundation

/// What can go on a home-screen widget.
enum WidgetMetric: String, CaseIterable, Identifiable, Codable {
    case calories, protein, water, carbs, workout, weight, next, sleep

    var id: String { rawValue }

    var label: String {
        switch self {
        case .calories: "Calories"
        case .protein: "Protein"
        case .water: "Water"
        case .carbs: "Carbs"
        case .workout: "Workout"
        case .weight: "Weight"
        case .next: "Up next"
        case .sleep: "Sleep"
        }
    }

    var icon: String {
        switch self {
        case .calories: "fork.knife"
        case .protein: "bolt.fill"
        case .water: "drop.fill"
        case .carbs: "laurel.leading"
        case .workout: "figure.run"
        case .weight: "scalemass.fill"
        case .next: "arrow.forward.circle.fill"
        case .sleep: "bed.double.fill"
        }
    }
}

enum WidgetSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// How many metrics fit.
    var capacity: Int {
        switch self {
        case .small: 1
        case .medium: 3
        case .large: 6
        }
    }
}

/// Which metrics each widget size shows (Settings → Widgets). Stored in the
/// App Group so the widget can read it. Until someone picks, each size
/// follows their daily goals — a goal switched off doesn't take up a slot.
enum WidgetLayout {
    private static func key(_ size: WidgetSize) -> String { "widget.layout.\(size.rawValue)" }
    private static var store: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    /// The person's own choice for this size, or nil if they haven't made one.
    static func custom(_ size: WidgetSize) -> [WidgetMetric]? {
        guard let raw = store?.stringArray(forKey: key(size)) else { return nil }
        let metrics = raw.compactMap(WidgetMetric.init(rawValue:))
        return metrics.isEmpty ? nil : Array(metrics.prefix(size.capacity))
    }

    static func setCustom(_ metrics: [WidgetMetric]?, for size: WidgetSize) {
        if let metrics, !metrics.isEmpty {
            store?.set(metrics.prefix(size.capacity).map(\.rawValue), forKey: key(size))
        } else {
            store?.removeObject(forKey: key(size))
        }
    }

    /// The default: tracked goals first (in the goal order), then weight and
    /// carbs to fill the space.
    static func defaults(for size: WidgetSize, trackedGoals: [String]?) -> [WidgetMetric] {
        let tracked = Set(trackedGoals ?? DailyGoal.allCases.map(\.rawValue))
        var order: [WidgetMetric] = []
        if tracked.contains(DailyGoal.calories.rawValue) { order.append(.calories) }
        if tracked.contains(DailyGoal.protein.rawValue) { order.append(.protein) }
        if tracked.contains(DailyGoal.water.rawValue) { order.append(.water) }
        if tracked.contains(DailyGoal.workout.rawValue) { order.append(.workout) }
        if trackedGoals?.contains(DailyGoal.sleep.rawValue) == true { order.append(.sleep) }
        for extra in [WidgetMetric.weight, .carbs, .calories, .protein, .water, .workout]
        where !order.contains(extra) {
            order.append(extra)
        }
        return Array(order.prefix(size.capacity))
    }

    static func metrics(for size: WidgetSize, trackedGoals: [String]?) -> [WidgetMetric] {
        custom(size) ?? defaults(for: size, trackedGoals: trackedGoals)
    }
}

// MARK: - Editing slots

extension WidgetLayout {
    /// Put `item` in slot `index`. One already showing elsewhere trades places,
    /// so nothing doubles up; nil empties the slot and the rest close the gap.
    /// The last one can't be removed: an empty widget is no use.
    static func placing<T: Equatable>(_ item: T?, at index: Int, in slots: [T], capacity: Int) -> [T] {
        var next = slots
        guard let item else {
            if next.count > 1, next.indices.contains(index) { next.remove(at: index) }
            return next
        }
        let old = next.firstIndex(of: item)
        if next.indices.contains(index) {
            if let old { next.swapAt(old, index) } else { next[index] = item }
        } else if old == nil, next.count < capacity {
            next.append(item)
        }
        return next
    }
}

// MARK: - Buttons

/// What a widget button does: most open a spot in the app, water logs
/// right from the widget without opening anything.
enum WidgetAction: String, CaseIterable, Identifiable, Codable {
    case logFood, logWater, logWorkout, today, dayPlan, calendar

    var id: String { rawValue }

    var label: String {
        switch self {
        case .logFood: "Log food"
        case .logWater: "Add water"
        case .logWorkout: "Log workout"
        case .today: "Today's log"
        case .dayPlan: "Day plan"
        case .calendar: "Calendar"
        }
    }

    /// Short enough for a medium widget's button.
    var shortLabel: String {
        switch self {
        case .logFood: "Food"
        case .logWater: "Water"
        case .logWorkout: "Workout"
        case .today: "Log"
        case .dayPlan: "Plan"
        case .calendar: "Calendar"
        }
    }

    var icon: String {
        switch self {
        case .logFood: "fork.knife"
        case .logWater: "drop.fill"
        case .logWorkout: "figure.run"
        case .today: "square.and.pencil"
        case .dayPlan: "list.bullet.clipboard.fill"
        case .calendar: "calendar"
        }
    }

    /// The app link it opens; nil for water, which runs in place.
    var url: URL? {
        switch self {
        case .logFood: URL(string: "seventyfive://log-food")
        case .logWater: nil
        case .logWorkout: URL(string: "seventyfive://log-workout")
        case .today: URL(string: "seventyfive://today")
        case .dayPlan: URL(string: "seventyfive://day-plan")
        case .calendar: URL(string: "seventyfive://calendar")
        }
    }
}

extension WidgetLayout {
    static let buttonCapacity = 3
    static let defaultButtons: [WidgetAction] = [.logFood, .dayPlan, .logWater]

    private static func buttonsKey(_ size: WidgetSize) -> String { "widget.buttons.\(size.rawValue)" }

    /// Buttons for a size (medium and large have a row of three).
    static func buttons(for size: WidgetSize) -> [WidgetAction] {
        guard size != .small else { return [] }
        let raw = UserDefaults(suiteName: appGroupID)?.stringArray(forKey: buttonsKey(size)) ?? []
        let picked = raw.compactMap(WidgetAction.init(rawValue:))
        return picked.isEmpty ? defaultButtons : Array(picked.prefix(buttonCapacity))
    }

    static func setButtons(_ actions: [WidgetAction]?, for size: WidgetSize) {
        let store = UserDefaults(suiteName: appGroupID)
        if let actions, !actions.isEmpty {
            store?.set(actions.prefix(buttonCapacity).map(\.rawValue), forKey: buttonsKey(size))
        } else {
            store?.removeObject(forKey: buttonsKey(size))
        }
    }
}

// MARK: - Protein widget

/// Settings → Widgets → Protein widget: where a tap goes, and the medium
/// size's two buttons. Separate from the Today widget's choices.
extension WidgetLayout {
    static let proteinButtonCapacity = 2
    static let defaultProteinButtons: [WidgetAction] = [.logFood, .dayPlan]
    /// Actions that can be the whole-widget tap — anything that opens a link.
    static var proteinTapChoices: [WidgetAction] { WidgetAction.allCases.filter { $0.url != nil } }

    private static let proteinTapKey = "widget.protein.tap"
    private static let proteinButtonsKey = "widget.protein.buttons"

    /// What tapping the small / lock-screen protein widget opens.
    static var proteinTap: WidgetAction {
        get {
            let raw = UserDefaults(suiteName: appGroupID)?.string(forKey: proteinTapKey)
            guard let action = raw.flatMap(WidgetAction.init(rawValue:)), action.url != nil else { return .logFood }
            return action
        }
        set { UserDefaults(suiteName: appGroupID)?.set(newValue.rawValue, forKey: proteinTapKey) }
    }

    static var proteinButtons: [WidgetAction] {
        let raw = UserDefaults(suiteName: appGroupID)?.stringArray(forKey: proteinButtonsKey) ?? []
        let picked = raw.compactMap(WidgetAction.init(rawValue:))
        return picked.isEmpty ? defaultProteinButtons : Array(picked.prefix(proteinButtonCapacity))
    }

    static func setProteinButtons(_ actions: [WidgetAction]) {
        let store = UserDefaults(suiteName: appGroupID)
        if actions.isEmpty {
            store?.removeObject(forKey: proteinButtonsKey)
        } else {
            store?.set(actions.prefix(proteinButtonCapacity).map(\.rawValue), forKey: proteinButtonsKey)
        }
    }
}
