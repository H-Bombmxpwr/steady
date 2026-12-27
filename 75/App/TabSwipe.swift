import SwiftUI
import UIKit

/// Swipe sideways anywhere on a main screen to go to the next tab.
///
/// A recognizer on the window rather than a paged TabView: the screens keep
/// their own navigation and the system tab bar, and anything that already
/// slides sideways (a carousel, a chart, a slider, the map) keeps its gesture.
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

        func attach(to window: UIWindow) {
            guard pan.view !== window else { return }
            detach()
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            window.addGestureRecognizer(pan)
        }

        func detach() { pan.view?.removeGestureRecognizer(pan) }

        /// The tab a drag this way leads to.
        private func target(_ x: CGFloat) -> Int? {
            guard let tab, x != 0 else { return nil }
            let forward = (x < 0) != (pan.view?.effectiveUserInterfaceLayoutDirection == .rightToLeft)
            let next = tab.wrappedValue + (forward ? 1 : -1)
            return (0..<count).contains(next) ? next : nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = pan.view as? UIWindow, window.rootViewController?.presentedViewController == nil else { return false }
            // The very edge belongs to the system.
            let x = touch.location(in: window).x
            guard x > 20, x < window.bounds.width - 20 else { return false }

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
            let v = pan.velocity(in: pan.view)
            guard abs(v.x) > abs(v.y) * 2 else { return false }
            // Off the front there's nowhere to go, but the swipe is still
            // taken: left alone, it lands as a tap on the card under it. Off
            // the back it isn't, because rows there swipe to delete.
            return target(v.x) != nil || tab?.wrappedValue == 0
        }

        @objc private func panned() {
            guard pan.state == .ended, let window = pan.view else { return }
            let moved = pan.translation(in: window).x, speed = pan.velocity(in: window).x
            guard abs(moved) > 70 || (abs(moved) > 24 && abs(speed) > 500), moved * speed >= 0,
                  let next = target(moved) else { return }
            Haptics.selection()
            slide(in: window, towards: moved < 0 ? -1 : 1) { self.tab?.wrappedValue = next }
        }

        /// The old screen leaves the way the finger went and the new one
        /// follows it in. The tab bar stays put.
        private func slide(in window: UIView, towards sign: CGFloat, change: () -> Void) {
            guard !UIAccessibility.isReduceMotionEnabled,
                  let bars = Self.tabController(from: (window as? UIWindow)?.rootViewController),
                  let old = bars.selectedViewController?.view,
                  let picture = old.snapshotView(afterScreenUpdates: false) else { change(); return }
            picture.frame = old.convert(old.bounds, to: bars.view)
            if bars.tabBar.superview === bars.view { bars.view.insertSubview(picture, belowSubview: bars.tabBar) }
            else { bars.view.addSubview(picture) }
            change()
            // SwiftUI puts the new screen in on its next pass.
            DispatchQueue.main.async {
                let new = bars.selectedViewController?.view
                let width = window.bounds.width
                if new !== old { new?.transform = CGAffineTransform(translationX: -sign * width, y: 0) }
                UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.95, initialSpringVelocity: 0.4,
                               options: [.allowUserInteraction]) {
                    picture.transform = CGAffineTransform(translationX: sign * width, y: 0)
                    new?.transform = .identity
                } completion: { _ in
                    new?.transform = .identity
                    picture.removeFromSuperview()
                }
            }
        }

        private static func tabController(from vc: UIViewController?) -> UITabBarController? {
            guard let vc else { return nil }
            if let found = vc as? UITabBarController { return found }
            for child in vc.children { if let found = tabController(from: child) { return found } }
            return nil
        }
    }
}
