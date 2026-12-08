import Foundation

/// What kind of set a logged set was. Stored on `SetLog.setType` as nil for
/// a normal working set, so every set logged before this existed reads as
/// one.
enum SetType: String, CaseIterable, Codable, Identifiable {
    case normal, warmup, drop, failure

    var id: String { rawValue }

    init(stored: String?) {
        self = stored.flatMap(SetType.init(rawValue:)) ?? .normal
    }

    /// What goes in `SetLog.setType`: nil for a normal working set.
    var stored: String? { self == .normal ? nil : rawValue }

    /// Working sets count toward progression and saved targets; warm-ups
    /// and drop sets never hold you back.
    var isWorking: Bool { self == .normal || self == .failure }

    var label: String {
        switch self {
        case .normal: "Working set"
        case .warmup: "Warm-up"
        case .drop: "Drop set"
        case .failure: "To failure"
        }
    }

    /// Badge letter; nil for a normal set, which shows its number instead.
    var letter: String? {
        switch self {
        case .normal: nil
        case .warmup: "W"
        case .drop: "D"
        case .failure: "F"
        }
    }

    /// Sets that line up with each other across sessions: warm-ups with
    /// warm-ups, drop sets with drop sets, working sets (normal and to
    /// failure) with working sets.
    enum Group: Hashable { case warmup, working, drop }

    var group: Group {
        switch self {
        case .warmup: .warmup
        case .drop: .drop
        case .normal, .failure: .working
        }
    }
}
