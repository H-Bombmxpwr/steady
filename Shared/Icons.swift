import SwiftUI

/// Steady's own icons, drawn in `scripts/icons/icons.txt`.
///
/// The app names its icons the way SF Symbols does. Where Steady has its own
/// drawing for a name it's used, filled or not; arrows, checkmarks and
/// anything else falls through to Apple's.
enum SteadyIcon {
    /// The asset's name is also what VoiceOver reads when an icon stands alone.
    static func asset(for name: String) -> String? {
        let plain = name.hasSuffix(".fill") ? String(name.dropLast(5)) : name
        return drawn[plain]
    }

    static let drawn: [String: String] = [
        "house": "home",
        "list.bullet.clipboard": "plan",
        "chart.xyaxis.line": "stats",
        "calendar": "calendar",
        "dumbbell": "lifting",
        "figure.strengthtraining.traditional": "lifting",
        "sunrise": "sunrise",
        "carrot": "carrot",
        "sun.max": "sun",
        "sun.min": "sun",
        "leaf": "leaf",
        "moon.stars": "moon",
        "moon": "moon",
        "moon.zzz": "night",
        "birthday.cake": "cake",
        "fork.knife": "food",
        "fork.knife.circle": "food",
        "frying.pan": "pan",
        "cart": "cart",
        "basket": "basket",
        "refrigerator": "fridge",
        "storefront": "store",
        "books.vertical": "books",
        "book.closed": "recipe",
        "book": "recipe",
        "bookmark": "bookmark",
        "pills": "pill",
        "wineglass": "wine",
        "drop": "water",
        "snowflake": "snow",
        "fish": "fish",
        "tray.full": "tray",
        "bag": "bag",
        "briefcase": "briefcase",
        "cup.and.saucer": "cup",
        "takeoutbag.and.cup.and.straw": "can",
        "scalemass": "weight",
        "ruler": "ruler",
        "heart": "heart",
        "heart.text.square": "health",
        "testtube.2": "lab",
        "waveform.path.ecg": "pulse",
        "waveform.path.ecg.rectangle": "pulse",
        "bed.double": "sleep",
        "shoeprints": "steps",
        "person.2": "friends",
        "person": "person",
        "figure.run": "run",
        "figure.walk": "walk",
        "figure.outdoor.cycle": "ride",
        "figure.cooldown": "mobility",
        "figure.mixed.cardio": "mixed",
        "figure.strengthtraining.functional": "coach",
        "sportscourt": "sports",
        "timer": "timer",
        "bolt": "fuel",
        "flame": "flame",
        "trophy": "trophy",
        "rosette": "rosette",
        "flag": "flag",
        "flag.checkered": "flag",
        "target": "target",
        "camera": "camera",
        "chart.bar": "bars",
        "chart.pie": "pie",
        "chart.bar.doc.horizontal": "report",
        "chart.line.downtrend.xyaxis": "trend",
        "circle.hexagongrid": "density",
        "thermometer": "heat",
        "thermometer.sun": "heat",
        "mountain.2": "hill",
        "circle.dotted": "cycle",
        "gauge.with.dots.needle.50percent": "budget",
        "gauge.with.dots.needle.33percent": "budget",
        "laurel.leading": "grain",
        "list.bullet": "list",
        "list.number": "list",
        "list.bullet.rectangle": "list",
        "checklist": "list",
        "clock.arrow.circlepath": "recent",
        "square.stack.3d.up": "layers",
        "chart.line.uptrend.xyaxis": "stats",
        "link": "link",
        "applewatch": "watch",
        "applewatch.side.right": "watch",
        "bell": "bell",
        "paintpalette": "palette",
        "sparkle.magnifyingglass": "patterns",
        "party.popper": "party",
    ]
}

extension Image {
    /// Steady's drawing for `name`, or Apple's symbol when there isn't one.
    init(icon name: String) {
        if let asset = SteadyIcon.asset(for: name) {
            self.init(asset)
        } else {
            self.init(systemName: name)
        }
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: LocalizedStringKey, icon: String) {
        self.init { Text(title) } icon: { Image(icon: icon) }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, icon: String) {
        self.init { Text(title) } icon: { Image(icon: icon) }
    }
}
