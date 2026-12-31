import CryptoKit
import SwiftUI

/// Whoever made Steady. Known by a hash of their iCloud ID, so the ID itself
/// isn't in the source. Only the release version's ID is here: a build run
/// from Xcode signs in to a different iCloud, where everyone's ID differs.
enum Creator {
    private static let hash = "8b64f26d452d1a1bf6dd5a568f06f007eb591102990352904c7a1ebc461939fc"
    @MainActor private static var known: [String: Bool] = [:]

    @MainActor static func isCreator(_ id: String?) -> Bool {
        guard let id else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-seedCreator"), id == "me" || id == "f0" { return true }
        #endif
        if let answer = known[id] { return answer }
        let answer = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() == hash
        known[id] = answer
        return answer
    }
}

/// A small ringed planet with a star going round it.
struct CreatorBadge: View {
    var size: CGFloat = 18
    /// Off in lists, where it would be redrawing for nobody.
    var orbits = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tilt = Angle.degrees(-22)
    /// Seconds for the star to go round once.
    private static let year = 14.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !orbits || reduceMotion)) { time in
            let turn = orbits && !reduceMotion ? time.date.timeIntervalSinceReferenceDate / Self.year : 0.89
            Canvas { context, canvas in Self.draw(context, in: canvas, turn: turn * 2 * .pi) }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Creator of Steady")
        .accessibilityIdentifier("creator.badge")
    }

    private static func draw(_ base: GraphicsContext, in canvas: CGSize, turn: Double) {
        var context = base
        let side = min(canvas.width, canvas.height)
        context.translateBy(x: canvas.width / 2, y: canvas.height / 2)
        let r = side * 0.27
        let planet = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))

        var tilted = context
        tilted.rotate(by: tilt)
        let ringX = side * 0.455, ringY = side * 0.135
        /// Half of the ring: the far half is drawn before the planet.
        func ring(near: Bool) {
            var half = Path()
            for i in 0...40 {
                let a = (near ? 0 : Double.pi) + Double(i) / 40 * .pi
                let p = CGPoint(x: cos(a) * ringX, y: sin(a) * ringY)
                if i == 0 { half.move(to: p) } else { half.addLine(to: p) }
            }
            tilted.stroke(half, with: .linearGradient(Gradient(colors: [Color(hex: 0xFFE3A3), Color(hex: 0xF4A259)]),
                                                      startPoint: CGPoint(x: -ringX, y: 0), endPoint: CGPoint(x: ringX, y: 0)),
                          style: StrokeStyle(lineWidth: side * 0.062, lineCap: .round))
        }
        func star() {
            let p = CGPoint(x: cos(turn) * side * 0.43, y: sin(turn) * side * 0.30)
            // Smaller at the back of its orbit.
            let s = side * (0.085 + 0.025 * sin(turn))
            var path = Path()
            for i in 0..<8 {
                let a = Double(i) * .pi / 4, reach = i.isMultiple(of: 2) ? s : s * 0.36
                let q = CGPoint(x: p.x + cos(a) * reach, y: p.y + sin(a) * reach)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
            tilted.fill(path, with: .color(Color(hex: 0xFFF6D8)))
        }

        let behind = sin(turn) < 0
        if behind { star() }
        ring(near: false)
        context.fill(planet, with: .radialGradient(Gradient(stops: [.init(color: Color(hex: 0xC9B6FF), location: 0), .init(color: Color(hex: 0x7C5CE0), location: 0.45),
                                                                   .init(color: Color(hex: 0x2B1B66), location: 1)]),
                                                   center: CGPoint(x: -r * 0.45, y: -r * 0.5), startRadius: 0, endRadius: r * 1.75))
        // The lit edge.
        var edge = context
        edge.clip(to: planet)
        edge.stroke(Path(ellipseIn: CGRect(x: -r * 0.93, y: -r * 0.93, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.55)), lineWidth: side * 0.03)
        ring(near: true)
        if !behind { star() }
    }
}

/// Someone's name, with the planet after it if they made the app.
struct PersonName: View {
    let name: String
    let id: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
            if SocialService.shared.isCreator(id) { CreatorBadge() }
        }
    }
}

/// The badge at full size, on a profile.
struct CreatorCard: View {
    var body: some View {
        VStack(spacing: 6) {
            CreatorBadge(size: 84, orbits: true)
            Text("Creator of Steady").font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Creator of Steady")
        .accessibilityIdentifier("creator.card")
    }
}
