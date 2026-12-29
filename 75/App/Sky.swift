import SwiftUI
import UIKit
import Observation

// The app's backdrop: the view from low orbit. Sky above, the dark curve of a
// planet below, and the instruments (cards) sitting over the planet's face.
//
// It's kept quiet on purpose. The sky follows the real time of day, the stars
// barely move, and the planet's edge lights up as today's goals close, so the
// one bright thing on the screen is something you did.

// MARK: - State

@MainActor @Observable
final class SkyState {
    static let shared = SkyState()

    /// Today's goals, 0…1. Lights the planet's edge.
    private(set) var progress: Double = 0
    /// Goes up once each time a star should cross.
    private(set) var crossings = 0

    private static let celebratedKey = "sky.celebratedDay"

    /// The day's one quiet moment: the edge closes, a star crosses, a soft
    /// tap. Once per day, however many times the last goal is undone and redone.
    func update(progress new: Double, celebrate: Bool) {
        progress = min(1, max(0, new))
        guard celebrate, new >= 1 else { return }
        let today = DayKey.string(Date())
        guard UserDefaults.standard.string(forKey: Self.celebratedKey) != today else { return }
        UserDefaults.standard.set(today, forKey: Self.celebratedKey)
        Task {
            // Let the edge finish lighting first.
            try? await Task.sleep(for: .seconds(0.9))
            crossings += 1
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
        }
    }
}

/// Watches today's goals for the sky. Its own view so that logging a glass of
/// water redraws this and not every tab.
struct SkyGoalWatcher: View {
    let plan: Plan
    let profile: UserProfile
    @State private var settled = false

    var body: some View {
        let today = Date()
        let day = plan.dayLog(on: today)
        let targets = CalorieEngine.targets(profile: profile, plan: plan, on: today)
        let goals = day.map { CalorieEngine.goalProgress(day: $0, plan: plan, targets: targets) } ?? []
        let done = goals.isEmpty ? 0 : goals.reduce(0) { $0 + min(1, $1.progress) } / Double(goals.count)
        let closed = !goals.isEmpty && goals.allSatisfy(\.met) && (day?.hasActivity ?? false)
        // Calories "progress" can sit at a full bar without counting as met.
        let shown = closed ? 1 : min(done, 0.96)
        Color.clear
            .onChange(of: shown, initial: true) { _, value in
                SkyState.shared.update(progress: value, celebrate: settled && closed)
            }
            .task {
                // Not over the launch screen.
                try? await Task.sleep(for: .seconds(2.5))
                settled = true
                SkyState.shared.update(progress: shown, celebrate: closed)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Backdrop

struct SkyBackdrop: View {
    /// Where the planet's edge crests, from the top of the screen.
    var horizon: CGFloat = 176
    /// The planet's edge, when it isn't today's accent.
    var accents: (Color, Color)?
    /// A rocket or an astronaut passes now and then.
    var visitors = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Read out here: the timeline only looks again when its time comes,
        // so a new accent used to wait up to five minutes.
        let edge = accents ?? (Theme.accent, Theme.accent2)
        // The clock moves the sky on; nothing else about it needs a timer.
        TimelineView(.periodic(from: .now, by: 300)) { timeline in
            let phase = SkyPhase.now(timeline.date)
            ZStack(alignment: .top) {
                Theme.background
                LinearGradient(colors: phase.colors(dark: scheme == .dark), startPoint: .top, endPoint: .bottom)
                    .frame(height: horizon + 60)
                Starfield(strength: phase.starStrength * (scheme == .dark ? 1 : 0.55),
                          dark: scheme == .dark,
                          crossings: SkyState.shared.crossings)
                    .frame(height: horizon + 50)
                // Behind the planet, so a launch rises from its edge.
                if visitors { SkyVisitors().frame(height: horizon + 50) }
                PlanetEdge(horizon: horizon, dark: scheme == .dark, accents: edge)
            }
            .animation(.easeInOut(duration: 1.5), value: phase)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The planet: its face, and the thin lit line of its edge.
private struct PlanetEdge: View {
    let horizon: CGFloat
    let dark: Bool
    let accents: (Color, Color)

    var body: some View {
        let lit = SkyState.shared.progress
        let edge = PlanetCurve(horizon: horizon)
        ZStack {
            // Atmosphere: a breath of the accent above the edge.
            edge.stroke(accents.0.opacity((dark ? 0.16 : 0.22) + 0.22 * lit), lineWidth: 26)
                .blur(radius: 18)
            PlanetFace(horizon: horizon).fill(Theme.background)
            edge.stroke(Color.primary.opacity(dark ? 0.12 : 0.10), lineWidth: 1)
            // Lights outward from the crest as the day's goals close.
            edge.trim(from: 0.5 - lit / 2, to: 0.5 + lit / 2)
                .stroke(LinearGradient(colors: [accents.0.opacity(0.15), accents.0, accents.1, accents.1.opacity(0.15)],
                                       startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        .animation(.easeInOut(duration: 0.9), value: lit)
    }
}

// MARK: - Stars

/// Settings → Appearance → Star movement. Scales both the tilt and the slow
/// drift; twinkling stays, because nothing moves.
enum StarMovement: String, CaseIterable, Identifiable {
    case full, gentle, still
    static let key = "sky.starMovement"
    static let changed = Notification.Name("sky.starMovement.changed")

    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: "Full"
        case .gentle: "Gentle"
        case .still: "Still"
        }
    }
    var scale: CGFloat {
        switch self {
        case .full: 1
        case .gentle: 0.3
        case .still: 0
        }
    }
    static var current: StarMovement { UserDefaults.standard.string(forKey: key).flatMap(StarMovement.init) ?? .full }
}

/// Core Animation rather than SwiftUI: drift and twinkle run in the render
/// server, and tilt only moves three layers.
private struct Starfield: UIViewRepresentable {
    let strength: Double
    let dark: Bool
    let crossings: Int

    func makeUIView(context: Context) -> StarfieldView {
        let v = StarfieldView()
        v.lastCrossing = crossings
        return v
    }

    func updateUIView(_ v: StarfieldView, context: Context) {
        v.tint(dark ? UIColor(hex: 0xEAF1FF) : UIColor(hex: 0x4A5B7C), strength: strength)
        if crossings > v.lastCrossing {
            v.lastCrossing = crossings
            v.cross()
        }
    }
}

final class StarfieldView: UIView {
    fileprivate var lastCrossing = 0
    /// Far to near: more, smaller, slower first.
    private let depths: [(count: Int, size: ClosedRange<CGFloat>, alpha: CGFloat, tilt: CGFloat, drift: CGFloat)] = [
        (70, 0.5...0.9, 0.45, 12, 6), (34, 0.8...1.3, 0.7, 27, 12), (12, 1.3...2.0, 0.95, 48, 20)
    ]
    private var planes: [UIImageView] = []
    private var twinklers: [CALayer] = []
    private var laidOut: CGSize = .zero
    private static var cache: [String: UIImage] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        for _ in depths {
            let plane = UIImageView()
            addSubview(plane)
            planes.append(plane)
        }
        let center = NotificationCenter.default
        for name in [UIApplication.willEnterForegroundNotification, UIAccessibility.reduceMotionStatusDidChangeNotification,
                     Notification.Name.NSProcessInfoPowerStateDidChange, StarMovement.changed] {
            center.addObserver(self, selector: #selector(motionChanged), name: name, object: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func motionChanged() {
        // The power-state notice can arrive off the main thread.
        DispatchQueue.main.async { [weak self] in self?.animate() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        animate()
    }

    fileprivate func tint(_ color: UIColor, strength: Double) {
        tintColor = color
        for layer in twinklers { layer.backgroundColor = color.cgColor }
        alpha = strength
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.size != laidOut else { return }
        laidOut = bounds.size
        for (i, plane) in planes.enumerated() {
            let margin = depths[i].tilt + depths[i].drift
            plane.frame = bounds.insetBy(dx: -margin, dy: -margin)
            // As thick with stars as the part that shows was meant to be.
            var spec = depths[i]
            let area = plane.bounds.width * plane.bounds.height / (bounds.width * bounds.height)
            spec.count = Int((CGFloat(spec.count) * area).rounded())
            plane.image = Self.stars(size: plane.bounds.size, depth: i, spec: spec)
        }
        lean(SkyMotion.shared.tilt)
        twinklers.forEach { $0.removeFromSuperlayer() }
        var rng = SeededRandom(seed: 75)
        twinklers = (0..<5).map { _ in
            let star = CALayer()
            star.frame = CGRect(x: .random(in: 0...bounds.width, using: &rng),
                                y: .random(in: 40...max(41, bounds.height * 0.75), using: &rng), width: 2.2, height: 2.2)
            star.cornerRadius = 1.1
            star.backgroundColor = tintColor.cgColor
            star.opacity = 0.35
            planes[2].layer.addSublayer(star)
            return star
        }
        animate()
    }

    private static func stars(size: CGSize, depth: Int,
                              spec: (count: Int, size: ClosedRange<CGFloat>, alpha: CGFloat, tilt: CGFloat, drift: CGFloat)) -> UIImage {
        let key = "\(depth)-\(Int(size.width))x\(Int(size.height))"
        if let hit = cache[key] { return hit }
        var rng = SeededRandom(seed: UInt64(depth) &* 7919 &+ 41)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            for _ in 0..<spec.count {
                let d = CGFloat.random(in: spec.size, using: &rng) * 1.6
                UIColor.white.withAlphaComponent(spec.alpha * .random(in: 0.4...1, using: &rng)).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: .random(in: 0...size.width, using: &rng),
                                                     y: .random(in: 0...size.height, using: &rng), width: d, height: d))
            }
        }.withRenderingMode(.alwaysTemplate)
        cache[key] = image
        return image
    }

    private var mayMove: Bool { window != nil && SkyMotion.allowed }
    private var movement = StarMovement.current.scale

    /// Shifts the stars with the phone, near ones furthest.
    func lean(_ tilt: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, plane) in planes.enumerated() {
            let reach = depths[i].tilt * movement
            plane.center = CGPoint(x: bounds.midX + tilt.x * reach, y: bounds.midY + tilt.y * reach)
        }
        CATransaction.commit()
    }

    private func animate() {
        planes.forEach { $0.layer.removeAnimation(forKey: "drift") }
        twinklers.forEach { $0.removeAnimation(forKey: "twinkle") }
        movement = StarMovement.current.scale
        SkyMotion.shared.watch(self, mayMove && movement > 0)
        guard mayMove else { return lean(.zero) }
        lean(movement > 0 ? SkyMotion.shared.tilt : .zero)
        for (i, plane) in planes.enumerated() where movement > 0 {
            let drift = CABasicAnimation(keyPath: "transform.translation.x")
            drift.fromValue = -depths[i].drift * movement
            drift.toValue = depths[i].drift * movement
            drift.duration = 90
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Every screen's sky is the same sky: start from the shared clock,
            // so switching tabs doesn't jump the stars.
            drift.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: 180)
            plane.layer.add(drift, forKey: "drift")
        }
        for (i, star) in twinklers.enumerated() {
            let t = CAKeyframeAnimation(keyPath: "opacity")
            t.values = [0.3, 0.3, 1, 0.3]
            t.keyTimes = [0, 0.8, 0.9, 1]
            t.duration = 7 + Double(i) * 2.3
            t.repeatCount = .infinity
            star.add(t, forKey: "twinkle")
        }
    }

    /// One star, crossing once.
    fileprivate func cross() {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let streak = CAGradientLayer()
        streak.colors = [tintColor.withAlphaComponent(0).cgColor, tintColor.cgColor]
        streak.startPoint = CGPoint(x: 0, y: 0.5)
        streak.endPoint = CGPoint(x: 1, y: 0.5)
        streak.bounds = CGRect(x: 0, y: 0, width: 90, height: 1.8)
        streak.cornerRadius = 0.9
        let from = CGPoint(x: -60, y: bounds.height * 0.22), to = CGPoint(x: bounds.width + 80, y: bounds.height * 0.62)
        streak.setAffineTransform(CGAffineTransform(rotationAngle: atan2(to.y - from.y, to.x - from.x)))
        streak.position = to
        streak.opacity = 0
        layer.addSublayer(streak)

        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = from
        move.toValue = to
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.15, 0.7, 1]
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 1.3
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { streak.removeFromSuperlayer() }
        streak.add(group, forKey: "cross")
        CATransaction.commit()
    }
}
