import SwiftUI
import UIKit
import CoreMotion

// MARK: - Who's passing

/// Something that now and then crosses the dashboard's sky: a rocket by day,
/// an astronaut after dark.
enum SkyVisitor: String, CaseIterable {
    /// The two Artemis suits: orange inside Orion, white on the Moon.
    case orion, moonwalker
    case launch, flyby

    static func options(for phase: SkyPhase) -> [SkyVisitor] {
        switch phase {
        case .dawn, .day: [.launch, .flyby]
        case .dusk, .night: [.orion, .moonwalker]
        }
    }

    /// Seconds until the first one after the dashboard opens; nil for not this
    /// time. About one opening in three, and never two close together, however
    /// often someone changes tabs. `roll` is 0..<1.
    static func delay(roll: Double, sinceLast: TimeInterval) -> TimeInterval? {
        guard roll < 1.0 / 3, sinceLast > quiet else { return nil }
        return 4 + roll * 9
    }

    static let quiet: TimeInterval = 180

    #if DEBUG
    /// `-sky.visitor orion` shows that one, right away, every time.
    static var forced: SkyVisitor? { UserDefaults.standard.string(forKey: "sky.visitor").flatMap(SkyVisitor.init) }
    #else
    static let forced: SkyVisitor? = nil
    #endif
}

struct SkyVisitors: UIViewRepresentable {
    func makeUIView(context: Context) -> SkyVisitorsView { SkyVisitorsView() }
    func updateUIView(_ v: SkyVisitorsView, context: Context) {}
}

/// Flights are Core Animation, like the stars: nothing runs between them and
/// nothing runs per frame during one.
final class SkyVisitorsView: UIView {
    private static var lastFlight = Date.distantPast
    /// Picked afresh each time the app is opened, then kept.
    private static var suit = SkyVisitor.options(for: .night).randomElement()!
    private var waiting: Task<Void, Never>?
    private var flight: CALayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(opened), name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func opened() {
        Self.suit = SkyVisitor.options(for: .night).randomElement()!
        schedule()
    }

    @objc private func left() {
        waiting?.cancel()
        flight?.removeFromSuperlayer()
        flight = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? left() : schedule()
    }

    private func schedule() {
        waiting?.cancel()
        guard window != nil else { return }
        waiting = Task { [weak self] in
            var wait = SkyVisitor.forced != nil ? 1
                : SkyVisitor.delay(roll: .random(in: 0..<1), sinceLast: Date().timeIntervalSince(Self.lastFlight))
            while !Task.isCancelled {
                if let seconds = wait {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled else { return }
                    self?.fly()
                }
                // For someone who stays on the dashboard.
                wait = .random(in: SkyVisitor.quiet...SkyVisitor.quiet * 2)
            }
        }
    }

    private func fly() {
        guard flight == nil, window != nil, bounds.width > 0, SkyMotion.allowed else { return }
        let visitor = SkyVisitor.forced ?? {
            let options = SkyVisitor.options(for: .now())
            return options.contains(Self.suit) ? Self.suit : options.randomElement()!
        }()
        Self.lastFlight = Date()
        let w = bounds.width, h = bounds.height
        switch visitor {
        case .orion, .moonwalker: drift(visitor == .orion ? .orion : .moon, w, h)
        case .launch:
            // From behind the planet's edge, up and out of the corner.
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.6, y: h + 10))
            path.addCurve(to: CGPoint(x: w + 60, y: 10), controlPoint1: CGPoint(x: w * 0.6, y: h * 0.5),
                          controlPoint2: CGPoint(x: w * 0.72, y: h * 0.24))
            rocket(along: path, seconds: 6.5, timing: .easeIn)
        case .flyby:
            let path = UIBezierPath()
            path.move(to: CGPoint(x: -50, y: h * 0.66))
            path.addQuadCurve(to: CGPoint(x: w + 60, y: h * 0.4), controlPoint: CGPoint(x: w * 0.5, y: h * 0.3))
            rocket(along: path, seconds: 8, timing: .linear)
        }
    }

    // MARK: Astronaut

    private func drift(_ suit: SkyArt.Suit, _ w: CGFloat, _ h: CGFloat) {
        let body = image(SkyArt.astronaut(suit), size: SkyArt.astronautSize)
        // The near arm, waving from the shoulder.
        let arm = image(SkyArt.arm(suit), size: SkyArt.armSize)
        arm.anchorPoint = CGPoint(x: 0.5, y: 0.88)
        arm.position = SkyArt.shoulder
        body.addSublayer(arm)
        let wave = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wave.values = [0.95, 0.95, 0.25, 0.7, 0.25, 0.7, 0.95, 0.95]
        wave.keyTimes = [0, 0.36, 0.42, 0.47, 0.52, 0.57, 0.65, 1]
        wave.duration = 24
        wave.calculationMode = .cubic
        arm.setValue(0.95, forKeyPath: "transform.rotation.z")
        arm.add(wave, forKey: "wave")

        let tumble = CABasicAnimation(keyPath: "transform.rotation.z")
        tumble.fromValue = -0.35
        tumble.toValue = 0.4
        tumble.duration = 24
        body.add(tumble, forKey: "tumble")

        let path = UIBezierPath()
        // Under the streak badge, not behind it.
        path.move(to: CGPoint(x: w + 40, y: h * 0.66))
        path.addCurve(to: CGPoint(x: -40, y: h * 0.44), controlPoint1: CGPoint(x: w * 0.66, y: h * 0.42),
                      controlPoint2: CGPoint(x: w * 0.36, y: h * 0.6))
        send(body, along: path, seconds: 24, timing: .linear, turning: false)
    }

    // MARK: Rocket

    private func rocket(along path: UIBezierPath, seconds: Double, timing: CAMediaTimingFunctionName) {
        // Drawn nose up; the carrier's "forward" is to the right.
        let carrier = CALayer()
        carrier.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        let ship = image(SkyArt.rocket(), size: SkyArt.rocketSize)
        ship.position = .zero
        ship.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2))
        let flame = image(SkyArt.flame(), size: SkyArt.flameSize)
        flame.anchorPoint = CGPoint(x: 0.5, y: 0)
        flame.position = CGPoint(x: SkyArt.rocketSize.width / 2, y: SkyArt.rocketSize.height - 2)
        let flicker = CABasicAnimation(keyPath: "transform.scale.y")
        flicker.fromValue = 0.78
        flicker.toValue = 1.1
        flicker.duration = 0.11
        flicker.autoreverses = true
        flicker.repeatCount = .infinity
        flame.add(flicker, forKey: "flicker")
        ship.addSublayer(flame)
        carrier.addSublayer(ship)

        let group = CALayer()
        group.frame = bounds
        // Exhaust that stops short of the engines. Overlapping lengths, so it
        // thins out behind.
        let dark = traitCollection.userInterfaceStyle == .dark
        for i in 1...8 {
            let trail = CAShapeLayer()
            trail.path = path.cgPath
            trail.fillColor = nil
            trail.strokeColor = UIColor(white: 1, alpha: dark ? 0.06 : 0.22).cgColor
            trail.lineWidth = 5.5 - CGFloat(i) * 0.4
            trail.strokeEnd = 0
            for (key, lag) in [("strokeEnd", 0.09), ("strokeStart", 0.09 + 0.045 * Double(i))] {
                let a = CABasicAnimation(keyPath: key)
                a.fromValue = -lag
                a.toValue = 1 - lag
                a.duration = seconds
                a.timingFunction = CAMediaTimingFunction(name: timing)
                trail.add(a, forKey: key)
            }
            group.addSublayer(trail)
        }
        layer.addSublayer(group)
        send(carrier, in: group, along: path, seconds: seconds, timing: timing, turning: true)
    }

    // MARK: Flying

    private func image(_ image: UIImage, size: CGSize) -> CALayer {
        let l = CALayer()
        l.contents = image.cgImage
        l.contentsScale = image.scale
        l.bounds = CGRect(origin: .zero, size: size)
        return l
    }

    private func send(_ traveller: CALayer, in group: CALayer? = nil, along path: UIBezierPath, seconds: Double,
                      timing: CAMediaTimingFunctionName, turning: Bool) {
        let whole = group ?? traveller
        (group ?? layer).addSublayer(traveller)
        flight = whole
        traveller.position = path.currentPoint
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path.cgPath
        move.calculationMode = .paced
        move.duration = seconds
        move.timingFunction = CAMediaTimingFunction(name: timing)
        if turning { move.rotationMode = .rotateAuto }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            whole.removeFromSuperlayer()
            if self?.flight === whole { self?.flight = nil }
        }
        traveller.add(move, forKey: "fly")
        CATransaction.commit()
    }
}

// MARK: - Drawing

/// Drawn in code, so there's nothing to ship and it's sharp at any scale.
enum SkyArt {
    enum Suit { case orion, moon }

    static let astronautSize = CGSize(width: 44, height: 56)
    static let armSize = CGSize(width: 12, height: 22)
    static let shoulder = CGPoint(x: 31, y: 24)
    static let rocketSize = CGSize(width: 20, height: 52)
    static let flameSize = CGSize(width: 14, height: 20)

    private static let line = UIColor(hex: 0x2A3346).withAlphaComponent(0.55)
    private static let blue = UIColor(hex: 0x2456B8)

    private static func cloth(_ s: Suit) -> UIColor { UIColor(hex: s == .orion ? 0xF26A1B : 0xF3F5F8) }
    private static func shade(_ s: Suit) -> UIColor { UIColor(hex: s == .orion ? 0xC64E0C : 0xC3CAD6) }

    private static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).image { body($0.cgContext) }
    }

    private static func fill(_ path: UIBezierPath, _ color: UIColor, outline: Bool = true) {
        color.setFill()
        path.fill()
        guard outline else { return }
        line.setStroke()
        path.lineWidth = 0.6
        path.stroke()
    }

    /// A sleeve or a leg: a thick rounded line with an outline.
    private static func limb(_ points: [CGPoint], width: CGFloat, _ color: UIColor) {
        let p = UIBezierPath()
        p.move(to: points[0])
        points.dropFirst().forEach { p.addLine(to: $0) }
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.lineWidth = width + 1.1
        line.setStroke()
        p.stroke()
        p.lineWidth = width
        color.setStroke()
        p.stroke()
    }

    static func astronaut(_ suit: Suit) -> UIImage {
        draw(astronautSize) { ctx in
            let main = cloth(suit), dark = shade(suit)
            let boots = UIColor(hex: suit == .orion ? 0x23262E : 0x8D97A8)
            let gloves = UIColor(hex: suit == .orion ? 0x3A3F4A : 0x9AA4B5)

            // The moonwalk suit carries its life support.
            if suit == .moon {
                fill(UIBezierPath(roundedRect: CGRect(x: 9, y: 15, width: 24, height: 23), cornerRadius: 5), UIColor(hex: 0xD9DEE7))
            }
            // Legs: one trailing, one bent.
            limb([CGPoint(x: 18, y: 38), CGPoint(x: 15, y: 45), CGPoint(x: 10, y: 50)], width: 7, dark)
            limb([CGPoint(x: 9.5, y: 50.5), CGPoint(x: 7, y: 51)], width: 6.5, boots)
            limb([CGPoint(x: 25, y: 38), CGPoint(x: 28, y: 44), CGPoint(x: 26, y: 50)], width: 7.4, main)
            limb([CGPoint(x: 26, y: 51), CGPoint(x: 28.5, y: 52)], width: 6.5, boots)
            // Far arm, reaching out.
            limb([CGPoint(x: 13, y: 24), CGPoint(x: 7, y: 29), CGPoint(x: 5, y: 33)], width: 6, dark)
            limb([CGPoint(x: 4.8, y: 34), CGPoint(x: 4.6, y: 35)], width: 5, gloves)

            // Torso.
            let torso = UIBezierPath(roundedRect: CGRect(x: 12, y: 19, width: 20, height: 21), cornerRadius: 7)
            fill(torso, main)
            ctx.saveGState()
            torso.addClip()
            fill(UIBezierPath(rect: CGRect(x: 12, y: 19, width: 4, height: 21)), dark, outline: false)
            if suit == .orion {
                // Blue down both sides of the chest, and the harness.
                fill(UIBezierPath(rect: CGRect(x: 15.6, y: 19, width: 1.6, height: 21)), blue, outline: false)
                fill(UIBezierPath(rect: CGRect(x: 26.8, y: 19, width: 1.6, height: 21)), blue, outline: false)
                fill(UIBezierPath(rect: CGRect(x: 12, y: 34, width: 20, height: 1.8)), UIColor(hex: 0x23262E), outline: false)
            } else {
                fill(UIBezierPath(roundedRect: CGRect(x: 17.5, y: 27, width: 10, height: 6.5), cornerRadius: 1.4), UIColor(hex: 0x9AA4B5))
                fill(UIBezierPath(rect: CGRect(x: 19, y: 28.6, width: 3, height: 1.4)), UIColor(hex: 0xE0483C), outline: false)
                fill(UIBezierPath(rect: CGRect(x: 23, y: 28.6, width: 3, height: 1.4)), blue, outline: false)
            }
            ctx.restoreGState()

            // Neck ring, helmet, visor.
            fill(UIBezierPath(roundedRect: CGRect(x: 14.5, y: 17.6, width: 15, height: 3.4), cornerRadius: 1.7),
                 suit == .orion ? blue : UIColor(hex: 0x9AA4B5))
            fill(UIBezierPath(ovalIn: CGRect(x: 12.5, y: 2, width: 19, height: 18)), UIColor(hex: 0xF7F8FA))
            let visor = UIBezierPath(roundedRect: suit == .orion ? CGRect(x: 14.6, y: 6, width: 14.4, height: 9.6)
                                                                 : CGRect(x: 14, y: 4.8, width: 15.6, height: 12), cornerRadius: 5)
            fill(visor, UIColor(hex: suit == .orion ? 0x18233A : 0xC98A2B))
            ctx.saveGState()
            visor.addClip()
            fill(UIBezierPath(ovalIn: CGRect(x: 15.6, y: 6.4, width: 6, height: 3.4)),
                 UIColor.white.withAlphaComponent(suit == .orion ? 0.5 : 0.65), outline: false)
            ctx.restoreGState()
        }
    }

    /// Straight up from the shoulder, glove at the top.
    static func arm(_ suit: Suit) -> UIImage {
        draw(armSize) { _ in
            limb([CGPoint(x: 6, y: 18), CGPoint(x: 6, y: 7)], width: 6, cloth(suit))
            if suit == .orion {
                fill(UIBezierPath(rect: CGRect(x: 3, y: 10.5, width: 6, height: 1.6)), blue, outline: false)
            }
            limb([CGPoint(x: 6, y: 5), CGPoint(x: 6, y: 4)], width: 5, UIColor(hex: suit == .orion ? 0x3A3F4A : 0x9AA4B5))
        }
    }

    /// The Artemis stack: orange core, white boosters, Orion on top.
    static func rocket() -> UIImage {
        draw(rocketSize) { _ in
            let white = UIColor(hex: 0xF5F7FA), orange = UIColor(hex: 0xE8742A)
            // Engines.
            for x in [7.6, 10.4] as [CGFloat] {
                fill(UIBezierPath(rect: CGRect(x: x, y: 47, width: 2, height: 3)), UIColor(hex: 0x4A5160), outline: false)
            }
            fill(UIBezierPath(roundedRect: CGRect(x: 6.4, y: 17, width: 7.2, height: 31), cornerRadius: 1), orange)
            fill(UIBezierPath(rect: CGRect(x: 6.7, y: 17.5, width: 1.8, height: 30)), UIColor(hex: 0xC75A17), outline: false)
            for x in [2.4, 14] as [CGFloat] {
                let booster = UIBezierPath()
                booster.move(to: CGPoint(x: x, y: 49))
                booster.addLine(to: CGPoint(x: x, y: 24))
                booster.addQuadCurve(to: CGPoint(x: x + 3.6, y: 24), controlPoint: CGPoint(x: x + 1.8, y: 16.5))
                booster.addLine(to: CGPoint(x: x + 3.6, y: 49))
                booster.close()
                fill(booster, white)
                fill(UIBezierPath(rect: CGRect(x: x + 0.3, y: 27, width: 3, height: 1.4)), UIColor(hex: 0x39404E), outline: false)
            }
            // Upper stage, capsule, escape tower.
            let top = UIBezierPath()
            top.move(to: CGPoint(x: 6.4, y: 17))
            top.addLine(to: CGPoint(x: 7.4, y: 12.5))
            top.addLine(to: CGPoint(x: 7.4, y: 9.5))
            top.addLine(to: CGPoint(x: 9.4, y: 5))
            top.addLine(to: CGPoint(x: 9.6, y: 1))
            top.addLine(to: CGPoint(x: 10.4, y: 1))
            top.addLine(to: CGPoint(x: 10.6, y: 5))
            top.addLine(to: CGPoint(x: 12.6, y: 9.5))
            top.addLine(to: CGPoint(x: 12.6, y: 12.5))
            top.addLine(to: CGPoint(x: 13.6, y: 17))
            top.close()
            fill(top, white)
        }
    }

    static func flame() -> UIImage {
        draw(flameSize) { _ in
            for (inset, tip, color) in [(0, 20, 0xFF7A1F), (2.6, 15, 0xFFC247), (4.6, 9, 0xFFF6D8)] as [(CGFloat, CGFloat, UInt32)] {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: inset, y: 0))
                p.addQuadCurve(to: CGPoint(x: 7, y: tip), controlPoint: CGPoint(x: inset, y: tip * 0.6))
                p.addQuadCurve(to: CGPoint(x: 14 - inset, y: 0), controlPoint: CGPoint(x: 14 - inset, y: tip * 0.6))
                p.close()
                fill(p, UIColor(hex: color).withAlphaComponent(0.92), outline: false)
            }
        }
    }
}

// MARK: - Tilt

/// How far the phone has been turned lately, −1…1 each way. It eases back to
/// the middle, so however someone holds their phone is "straight".
struct TiltTracker {
    /// Radians that count as a full tilt; about 17°.
    static let full = 0.3
    static let settle = 5.0
    private var x = 0.0, y = 0.0

    /// Turning rates about the phone's own axes, in radians a second.
    mutating func step(rateX: Double, rateY: Double, dt: Double) -> CGPoint {
        let keep = exp(-dt / Self.settle)
        // Held near the limit so turning back answers at once.
        func add(_ v: Double, _ rate: Double) -> Double { min(1.5, max(-1.5, v * keep - rate * dt / Self.full)) }
        x = add(x, rateY)
        y = add(y, rateX)
        return CGPoint(x: tanh(x), y: tanh(y))
    }
}

/// One motion sensor feed for every sky on screen, running only while there is one.
@MainActor
final class SkyMotion {
    static let shared = SkyMotion()

    static var allowed: Bool {
        !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private let manager = CMMotionManager()
    private let skies = NSHashTable<StarfieldView>.weakObjects()
    private var tracker = TiltTracker()
    private var last: TimeInterval?
    private(set) var tilt = CGPoint.zero

    func watch(_ sky: StarfieldView, _ on: Bool) {
        on ? skies.add(sky) : skies.remove(sky)
        if skies.allObjects.isEmpty {
            manager.stopDeviceMotionUpdates()
            last = nil
        } else if manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive {
            manager.deviceMotionUpdateInterval = 1.0 / 60
            manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let motion else { return }
                MainActor.assumeIsolated { self?.moved(motion) }
            }
        }
    }

    private func moved(_ motion: CMDeviceMotion) {
        let dt = min(0.1, motion.timestamp - (last ?? motion.timestamp))
        last = motion.timestamp
        let new = tracker.step(rateX: motion.rotationRate.x, rateY: motion.rotationRate.y, dt: dt)
        // Lying on a table, nothing needs redrawing.
        guard abs(new.x - tilt.x) + abs(new.y - tilt.y) > 0.0008 else { return }
        tilt = new
        for sky in skies.allObjects { sky.lean(tilt) }
    }
}
