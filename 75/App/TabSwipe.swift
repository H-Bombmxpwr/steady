import SwiftUI
import UIKit

/// The main screens as pages in a row: they follow a sideways swipe, and they
/// follow the glass when it's dragged along the tab bar.
///
/// Recognizers on the window rather than a paged TabView: the screens keep
/// their own navigation and the system tab bar, and anything that already
/// slides sideways (a carousel, a chart, a slider, the map) keeps its gesture.
/// While a finger is down the neighbouring tabs' own screens are placed beside
/// the current one, and handed back when it settles.
struct TabSwipe: UIViewRepresentable {
    @Binding var tab: Int
    let count: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.tab = $tab
        context.coordinator.count = count
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.detach() }

    private final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { coordinator?.attach(to: window) } else { coordinator?.detach() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var tab: Binding<Int>?
        var count = 0
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        /// Rides along with the tab bar's own dragging and takes nothing from it.
        private lazy var barPan = {
            let g = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            g.cancelsTouchesInView = false
            return g
        }()
        private var pages: [UIViewController]?
        /// Where between the screens we are: 1.5 is halfway from the second to the third.
        private var page: CGFloat = 0
        private var start: CGFloat = 0
        private var starting = false
        /// How far the finger got before the pages were ready to follow.
        private var skipped: CGFloat = 0
        /// The last finger to land anywhere.
        private weak var touch: UITouch?
        private var touchedAt = Date.distantPast
        private var goal: CGFloat = 0
        private var centers: [CGFloat] = []
        private var link: CADisplayLink?
        private var settling = 0
        private var warming: Task<Void, Never>?
        private weak var found: UITabBarController?
        private var bars: UITabBarController? {
            if found == nil { found = Self.tabController(from: (pan.view as? UIWindow)?.rootViewController) }
            return found
        }

        /// Each tab's own screen, in order. iOS 27 lists them under the tab
        /// bar controller's tabs and leaves `viewControllers` empty.
        private var screens: [UIViewController]? {
            guard let bars else { return nil }
            var all = bars.viewControllers ?? []
            if all.count != count, #available(iOS 18, *) { all = bars.tabs.compactMap(\.viewController) }
            if all.count != count { all = bars.children }
            return all.count == count ? all : nil
        }

        func attach(to window: UIWindow) {
            guard pan.view !== window else { return }
            detach()
            for g in [pan, barPan] {
                g.delegate = self
                g.maximumNumberOfTouches = 1
                window.addGestureRecognizer(g)
            }
            warmUp()
        }

        func detach() {
            finish()
            warming?.cancel()
            for g in [pan, barPan] { g.view?.removeGestureRecognizer(g) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g === barPan
        }

        /// The tab a drag this way leads to.
        private func target(_ x: CGFloat) -> Int? {
            guard let tab, x != 0 else { return nil }
            let forward = (x < 0) != (pan.view?.effectiveUserInterfaceLayoutDirection == .rightToLeft)
            let next = tab.wrappedValue + (forward ? 1 : -1)
            return (0..<count).contains(next) ? next : nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            self.touch = touch
            touchedAt = Date()
            guard let window = pan.view as? UIWindow, window.rootViewController?.presentedViewController == nil else { return false }
            if g === barPan {
                guard let bar = bars?.tabBar, bar.window != nil else { return false }
                return bar.bounds.contains(touch.location(in: bar))
            }
            var view = touch.view
            while let v = view {
                if v is UITabBar || v is UINavigationBar || v is UISlider || v is UISwitch || v is UISegmentedControl
                    || v is UITextField || v is UITextView { return false }
                if let scroll = v as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                view = v.superview
            }
            // Only from a tab's first screen: deeper in, sideways means back.
            var responder: UIResponder? = touch.view
            while let r = responder {
                if let nav = r as? UINavigationController { return nav.viewControllers.count <= 1 }
                responder = r.next
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            if g === barPan { return true }
            let v = pan.velocity(in: pan.view)
            // A thumb swings in an arc, so sideways is only roughly sideways.
            guard abs(v.x) > abs(v.y) * 1.2 else { return false }
            // Off the front there's nowhere to go, but the swipe is still
            // taken: left alone, it lands as a tap on the card under it. Off
            // the back it isn't, because rows there swipe to delete.
            let next = target(v.x)
            if let next, let window = pan.view, touch?.phase == .ended {
                // A flick that came and went while the app was busy: it's over
                // before it begins, so nothing more is heard of it.
                let width = max(1, window.bounds.width)
                if Self.landing(moved: pan.translation(in: window).x / width, speed: v.x / width) != 0 {
                    DispatchQueue.main.async { if self.pages == nil { self.select(next) } }
                    return false
                }
            }
            return next != nil || tab?.wrappedValue == 0
        }

        // MARK: Swiping a screen

        @objc private func panned() {
            guard let window = pan.view else { return }
            let width = max(1, window.bounds.width)
            let mirror: CGFloat = window.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            let moved = -pan.translation(in: window).x / width * mirror
            let speed = -pan.velocity(in: window).x / width * mirror
            switch pan.state {
            case .began:
                begin()
                start = pages == nil ? CGFloat(tab?.wrappedValue ?? 0) : page
                // The next page goes in now, which takes a few frames.
                if pages != nil { move(to: Self.held(start + (speed < 0 ? -0.001 : 0.001), last: count - 1)) }
                starting = true
                skipped = 0
            case .changed:
                guard pages != nil else { return }
                if starting {
                    // The finger got ahead meanwhile. Start from here rather
                    // than jump to it.
                    starting = false
                    skipped = moved
                    pan.setTranslation(.zero, in: window)
                    return
                }
                move(to: Self.held(start + min(1, max(-1, moved)), last: count - 1))
            case .ended:
                let going = Self.landing(moved: moved + skipped, speed: speed)
                let next = min(count - 1, max(0, Int(start) + going))
                if pages != nil { settle(on: next, speed: abs(speed)) } else if going != 0, next != tab?.wrappedValue { select(next) }
            default:
                if pages != nil { settle(on: Int(start), speed: 0) }
            }
        }

        /// Past either end there's nothing to show, so it gives a little and holds.
        static func held(_ page: CGFloat, last: Int) -> CGFloat {
            let end = CGFloat(last)
            return page < 0 ? page * 0.22 : page > end ? end + (page - end) * 0.22 : page
        }

        /// Whether letting go turns the page: −1, 0 or 1. Distances and speeds
        /// are in screens. It goes by where the page would coast to, so a short
        /// flick turns it and a long pull thrown back doesn't.
        static func landing(moved: CGFloat, speed: CGFloat) -> Int {
            let coast = moved + speed * 0.25
            return moved * coast > 0 && abs(coast) > 0.35 ? (moved > 0 ? 1 : -1) : 0
        }

        // MARK: Dragging the glass

        @objc private func dragged() {
            guard let bars, let window = barPan.view else { return }
            switch barPan.state {
            case .began:
                centers = Self.centers(in: bars.tabBar, count: count)
                begin()
                chase(barPan.location(in: bars.tabBar).x)
            case .changed:
                chase(barPan.location(in: bars.tabBar).x)
            default:
                link?.invalidate()
                link = nil
                guard pages != nil else { return }
                let x = barPan.location(in: bars.tabBar).x
                settle(on: Int(Self.page(at: x, centers: centers).rounded()), speed: abs(barPan.velocity(in: window).x) / window.bounds.width)
            }
        }

        /// The screens catch up with the finger instead of jumping to it: a
        /// drag can start on a tab that isn't the one showing.
        private func chase(_ x: CGFloat) {
            goal = Self.page(at: x, centers: centers)
            guard link == nil, pages != nil else { return }
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func step(_ link: CADisplayLink) {
            guard pages != nil else { return }
            let frame = link.targetTimestamp - link.timestamp
            move(to: page + (goal - page) * (1 - exp(-frame * 22)))
        }

        /// Between two tabs is between their two screens.
        static func page(at x: CGFloat, centers: [CGFloat]) -> CGFloat {
            guard let first = centers.first, let last = centers.last, centers.count > 1 else { return 0 }
            let rtl = first > last
            let c = rtl ? centers.map { -$0 } : centers, p = rtl ? -x : x
            if p <= c[0] { return 0 }
            for i in 1..<c.count where p <= c[i] { return CGFloat(i - 1) + (p - c[i - 1]) / (c[i] - c[i - 1]) }
            return CGFloat(c.count - 1)
        }

        /// The middle of each tab in the bar. Whatever holds exactly one view
        /// per tab is holding the tabs; failing that, they're evenly spaced.
        private static func centers(in bar: UITabBar, count: Int) -> [CGFloat] {
            var queue: [UIView] = [bar]
            while !queue.isEmpty {
                let v = queue.removeFirst()
                if v.subviews.count == count, v.subviews.allSatisfy({ $0.bounds.width > 20 && $0.bounds.width < bar.bounds.width / 2 }) {
                    let found = v.subviews.map { bar.convert(CGPoint(x: $0.bounds.midX, y: 0), from: $0).x }.sorted()
                    if zip(found, found.dropFirst()).allSatisfy({ $1 - $0 > 20 }) {
                        return bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? found.reversed() : found
                    }
                }
                queue += v.subviews
            }
            let even = (0..<count).map { bar.bounds.width * (CGFloat($0) + 0.5) / CGFloat(count) }
            return bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? even.reversed() : even
        }

        // MARK: Pages

        /// The tabs' own screens, side by side while something is dragging.
        /// nil the rest of the time, when the tab bar controller is on its own.
        private func begin() {
            let caught = showing
            if pages != nil { finish() }
            guard !UIAccessibility.isReduceMotionEnabled, let bars, let all = screens else { return }
            pages = all
            // Caught part way, it carries on from there.
            move(to: caught ?? CGFloat(bars.selectedIndex))
        }

        private func move(to new: CGFloat) {
            guard let pages, let bars else { return }
            page = new
            let width = bars.view.bounds.width
            let mirror: CGFloat = bars.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            for (i, vc) in pages.enumerated() {
                let offset = CGFloat(i) - new
                if abs(offset) < 1 { put(vc, in: bars) }
                guard vc.isViewLoaded, vc.view.superview != nil else { continue }
                vc.view.transform = CGAffineTransform(translationX: offset * width * mirror, y: 0)
            }
        }

        /// On screen, under the tab bar.
        private func put(_ vc: UIViewController, in bars: UITabBarController) {
            guard vc.view.superview == nil else { return }
            var bar: UIView = bars.tabBar
            while let up = bar.superview, up !== bars.view { bar = up }
            vc.view.transform = .identity
            vc.view.frame = bars.view.bounds
            if bar.superview === bars.view { bars.view.insertSubview(vc.view, belowSubview: bar) } else { bars.view.addSubview(vc.view) }
            vc.view.layoutIfNeeded()
        }

        /// Let go: slide the rest of the way to a page.
        ///
        /// Changing tabs makes SwiftUI do enough work to drop frames, so the
        /// slide is a Core Animation one. Those run outside the app, and carry
        /// on through it.
        private func settle(on target: Int, speed: CGFloat) {
            guard let bars, pages != nil else { return finish() }
            link?.invalidate()
            link = nil
            let from = page
            if target != bars.selectedIndex {
                // Here rather than waiting for SwiftUI to, because it takes
                // the views away: they're put back before anything is drawn.
                UIView.performWithoutAnimation { bars.selectedIndex = target }
            }
            // Whatever was showing slides off too.
            for (i, vc) in (pages ?? []).enumerated() where abs(CGFloat(i) - from) < 1 { put(vc, in: bars) }
            settling += 1
            let run = settling
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                if let self, self.settling == run { self.finish() }
            }
            move(to: CGFloat(target))
            slide(from: CGFloat(target) - from, speed: speed)
            CATransaction.commit()
            select(target)
        }

        /// Every page from this many screens to the side back to its place.
        private func slide(from off: CGFloat, speed: CGFloat) {
            guard let pages, let bars else { return }
            let mirror: CGFloat = bars.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            for vc in pages where vc.isViewLoaded && vc.view.superview != nil {
                let spring = CASpringAnimation(keyPath: "transform.translation.x")
                spring.isAdditive = true
                spring.fromValue = off * bars.view.bounds.width * mirror
                spring.toValue = 0
                // Critically damped: it arrives without bouncing past.
                spring.stiffness = 320
                spring.damping = 2 * sqrt(320)
                spring.initialVelocity = abs(off) > 0.01 ? min(12, speed / abs(off)) : 0
                spring.duration = min(0.5, spring.settlingDuration)
                vc.view.layer.add(spring, forKey: Self.slideKey)
            }
        }

        private static let slideKey = "tabswipe"

        /// Where the pages look to be, part way through sliding into place.
        private var showing: CGFloat? {
            guard let pages, let bars, let i = pages.firstIndex(where: { $0.isViewLoaded && $0.view.layer.animation(forKey: Self.slideKey) != nil }),
                  let layer = pages[i].view.layer.presentation() else { return nil }
            let mirror: CGFloat = bars.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            return CGFloat(i) - layer.affineTransform().tx / bars.view.bounds.width * mirror
        }

        private func select(_ index: Int) {
            guard tab?.wrappedValue != index else { return }
            Haptics.selection()
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { tab?.wrappedValue = index }
        }

        /// Everything back to how the tab bar controller expects it.
        private func finish() {
            guard let pages else { return }
            self.pages = nil
            settling += 1
            link?.invalidate()
            link = nil
            for vc in pages where vc.isViewLoaded {
                vc.view.layer.removeAllAnimations()
                vc.view.transform = .identity
                if let home = vc.view.superview { vc.view.frame = home.bounds }
                if vc !== bars?.selectedViewController { vc.view.removeFromSuperview() }
            }
        }

        // MARK: Getting ready

        /// Builds each screen once, a little at a time, so the first drag
        /// doesn't stop to do it.
        private func warmUp() {
            warming?.cancel()
            warming = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3.5))
                for i in 0..<(self?.count ?? 0) {
                    guard !Task.isCancelled, let self, let bars = self.bars, let all = self.screens else { return }
                    // Not under a finger, or right after one: it takes long
                    // enough to feel, and to lose a swipe.
                    while self.isTouched { try? await Task.sleep(for: .seconds(0.3)) }
                    if self.pages == nil, !all[i].isViewLoaded, bars.selectedIndex != i {
                        // Most of the work waits until a screen is in the
                        // window, so it goes there for a moment, off to the side.
                        self.put(all[i], in: bars)
                        all[i].view.transform = CGAffineTransform(translationX: bars.view.bounds.width * 2, y: 0)
                        try? await Task.sleep(for: .seconds(0.4))
                        if self.pages == nil, bars.selectedIndex != i { all[i].view.removeFromSuperview() }
                        all[i].view.transform = self.pages == nil ? .identity : all[i].view.transform
                    }
                }
            }
        }

        private var isTouched: Bool {
            if let phase = touch?.phase, phase != .ended, phase != .cancelled { return true }
            return Date().timeIntervalSince(touchedAt) < 1
        }

        private static func tabController(from vc: UIViewController?) -> UITabBarController? {
            guard let vc else { return nil }
            if let found = vc as? UITabBarController { return found }
            for child in vc.children { if let found = tabController(from: child) { return found } }
            return nil
        }
    }
}
