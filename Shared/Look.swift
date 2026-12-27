import SwiftUI
import UIKit

// The parts of the look the app and its widgets both draw with.

enum ThemePalette: String, CaseIterable, Identifiable {
    case emerald, ocean, sunset, violet, rose

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var accents: (Color, Color) {
        switch self {
        case .emerald: return (Color(hex: 0x34D399), Color(hex: 0x22D3EE))
        case .ocean:   return (Color(hex: 0x38BDF8), Color(hex: 0x6366F1))
        case .sunset:  return (Color(hex: 0xFB923C), Color(hex: 0xF43F5E))
        case .violet:  return (Color(hex: 0xA78BFA), Color(hex: 0xEC4899))
        case .rose:    return (Color(hex: 0xFB7185), Color(hex: 0xFBBF24))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

// MARK: - Sky

enum SkyPhase: CaseIterable {
    case night, dawn, day, dusk

    init(hour: Int) {
        switch hour {
        case 5..<8: self = .dawn
        case 8..<17: self = .day
        case 17..<21: self = .dusk
        default: self = .night
        }
    }

    static func now(_ date: Date = Date()) -> SkyPhase {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "sky.hour") != nil {
            return SkyPhase(hour: UserDefaults.standard.integer(forKey: "sky.hour"))
        }
        #endif
        return SkyPhase(hour: Calendar.current.component(.hour, from: date))
    }

    /// Top of the sky, and where it meets the planet.
    func colors(dark: Bool) -> [Color] {
        let pair: (UInt32, UInt32)
        switch (self, dark) {
        case (.night, true): pair = (0x04060C, 0x0D1524)
        case (.dawn, true): pair = (0x0A0D1C, 0x35233A)
        case (.day, true): pair = (0x06101C, 0x12304A)
        case (.dusk, true): pair = (0x0A0A1A, 0x3A2433)
        case (.night, false): pair = (0xCDD5E6, 0xE9EDF5)
        case (.dawn, false): pair = (0xDADDF0, 0xFBE9E2)
        case (.day, false): pair = (0xC6DFF5, 0xEDF4FA)
        case (.dusk, false): pair = (0xD5D2EC, 0xFAE4D8)
        }
        return [Color(hex: pair.0), Color(hex: pair.1)]
    }

    var starStrength: Double {
        switch self {
        case .night: 1
        case .dawn, .dusk: 0.75
        case .day: 0.5
        }
    }
}

struct PlanetCurve: Shape {
    let horizon: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = max(rect.width, 1) * 1.55
        let half = asin(min(1, (rect.width / 2 + 24) / r))
        return Path {
            $0.addArc(center: CGPoint(x: rect.midX, y: horizon + r), radius: r,
                      startAngle: .radians(-.pi / 2 - half), endAngle: .radians(-.pi / 2 + half), clockwise: false)
        }
    }
}

struct PlanetFace: Shape {
    let horizon: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = PlanetCurve(horizon: horizon).path(in: rect)
        p.addLine(to: CGPoint(x: rect.maxX + 40, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX - 40, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The same sky every launch.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - Gauge

/// A dial: tick marks around three quarters of a circle, lit up to the value.
struct TickGauge: View, Animatable {
    var value: Double        // 0...1+
    var tint: Color
    var ticks = 41

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = side / 2 - 1
            let lit = max(0, min(1, value))
            func point(_ angle: Double, _ r: CGFloat) -> CGPoint {
                CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            }
            for i in 0..<ticks {
                let f = Double(i) / Double(ticks - 1)
                let angle = (135 + 270 * f) * .pi / 180
                let major = i % 10 == 0
                var mark = Path()
                mark.move(to: point(angle, outer))
                mark.addLine(to: point(angle, outer - side * (major ? 0.125 : 0.085)))
                let on = lit > 0 && f <= lit + 0.001
                ctx.stroke(mark, with: .color(on ? tint : Color.primary.opacity(major ? 0.26 : 0.14)),
                           style: StrokeStyle(lineWidth: major ? 2.2 : 1.6, lineCap: .round))
            }
            // The needle's tip, riding just inside the scale.
            if lit > 0 {
                let p = point((135 + 270 * lit) * .pi / 180, outer - side * 0.175)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(tint))
            }
        }
    }
}

/// Big numbers: condensed, and fixed-width so they don't jitter.
func readoutFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
    .system(size: size, weight: weight).width(.condensed).monospacedDigit()
}

extension WidgetMetric {
    /// The same hue each of these has everywhere in the app.
    var tint: Color {
        switch self {
        case .calories: Color(hex: 0xFB923C)
        case .protein, .workout: Color(hex: 0xF43F5E)
        case .water: Color(hex: 0x38BDF8)
        case .carbs: Color(hex: 0xF59E0B)
        case .next: Color(hex: 0x2DD4BF)
        case .sleep: Color(hex: 0x818CF8)
        case .weight: Color(hex: 0xA78BFA)
        }
    }
}
