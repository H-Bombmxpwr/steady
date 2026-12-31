import SwiftUI
import UIKit
import Observation
import WidgetKit

// MARK: - User-selectable palette + appearance

/// A selectable app icon: one of the five palettes in either the light
/// (color background, white line) or dark (black background, colored line)
/// style. Both styles of every palette ship as fixed, single-appearance
/// alternate icons, so any of them can be chosen at any time regardless of
/// the in-app theme or the system's light/dark setting. The empty selection
/// (`nil` name) is the primary icon: Sunset, dark.
struct AppIconOption: Identifiable, Equatable {
    let palette: ThemePalette
    let dark: Bool

    /// Alternate-icon asset name, e.g. "Icon-Ocean-Dark". Must match the
    /// .appiconset names and ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
    var assetName: String { "Icon-\(palette.label)-\(dark ? "Dark" : "Light")" }
    var id: String { assetName }

    static let storageKey = "ui.appIcon"

    /// Steady's own icon, the one TestFlight and the App Store show.
    static let standard = AppIconOption(palette: .standard, dark: true)

    /// What to ask iOS for: the primary icon has no name.
    var alternateName: String? { self == .standard ? nil : assetName }

    /// The icon on the home screen now.
    static var current: AppIconOption { named(UserDefaults.standard.string(forKey: storageKey) ?? "") }

    static func named(_ name: String) -> AppIconOption { all.first { $0.assetName == name } ?? .standard }

    /// A picture of an icon the app can draw. App icons themselves can't be
    /// loaded by name.
    /// (Not "IconPreview-": Xcode's asset compiler loses the dark Emerald one
    /// under that name.)
    var preview: String { "IconArt-\(palette.label)-\(dark ? "Dark" : "Light")" }

    /// Every palette in both styles, grouped palette-by-palette.
    static let all: [AppIconOption] = ThemePalette.allCases.flatMap {
        [AppIconOption(palette: $0, dark: false), AppIconOption(palette: $0, dark: true)]
    }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Observable theme state. Views that read `Theme.accent`/`Theme.gradient`
/// during body evaluation register a dependency and re-render live when the
/// user changes the palette or mode — no restart, sheets included.
@Observable
final class ThemeStore {
    static let shared = ThemeStore()

    var palette: ThemePalette {
        didSet {
            UserDefaults.standard.set(palette.rawValue, forKey: Theme.paletteKey)
            Self.mirrorToWidgets(palette)
        }
    }
    var mode: ThemeMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Theme.modeKey)
            Self.mirrorToWidgets(mode)
        }
    }

    private init() {
        // The share sheet runs in its own process: it reads the mirrored copy
        // and must never write its defaults over it.
        let defaults = SharedSettings.isExtension ? SharedSettings.store : .standard
        palette = ThemePalette(rawValue: defaults.string(forKey: Theme.paletteKey) ?? "") ?? .standard
        mode = ThemeMode(rawValue: defaults.string(forKey: Theme.modeKey) ?? "") ?? .dark
        guard !SharedSettings.isExtension else { return }
        Self.mirrorToWidgets(palette)
        Self.mirrorToWidgets(mode)
    }

    private static func mirrorToWidgets(_ mode: ThemeMode) {
        UserDefaults(suiteName: appGroupID)?.set(mode.rawValue, forKey: Theme.modeKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Widgets run in their own process and can't see the app's defaults —
    /// mirror the palette into the App Group and refresh their timelines so
    /// accents match the in-app theme.
    private static func mirrorToWidgets(_ palette: ThemePalette) {
        UserDefaults(suiteName: appGroupID)?.set(palette.rawValue, forKey: Theme.paletteKey)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Visual identity. Accent palette and light/dark mode are user-configurable
/// (Settings → Appearance); surfaces adapt to the active color scheme.
enum Theme {
    static let paletteKey = "theme.palette"
    static let modeKey = "theme.mode"

    static var palette: ThemePalette { ThemeStore.shared.palette }
    static var mode: ThemeMode { ThemeStore.shared.mode }

    static var accent: Color { palette.accents.0 }
    static var accent2: Color { palette.accents.1 }

    static var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var flame: LinearGradient {
        LinearGradient(colors: [Color(hex: 0xF97316), Color(hex: 0xFBBF24)],
                       startPoint: .bottom, endPoint: .top)
    }

    /// Text and glyphs on an accent fill. The accents are bright, so dark ink
    /// reads where white washed out.
    static let onAccent = Color(hex: 0x0A0D13)

    /// Big numbers: condensed, and fixed-width so they don't jitter as they
    /// change. An instrument's readout.
    static func readout(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.condensed).monospacedDigit()
    }

    // Adaptive surfaces: near-black in dark mode, cool neutrals in light.
    static let background = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(hex: 0x0A0D13) : UIColor(hex: 0xEFF2F7)
    })
    static let surface = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(hex: 0x141922) : UIColor.white
    })
    static let surface2 = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(hex: 0x212834) : UIColor(hex: 0xE4E8EE)
    })

    static let warn = Color(hex: 0xF59E0B)
    static let danger = Color(hex: 0xE11D48)
    static let textDim = Color.primary.opacity(0.55)
    static let hairline = Color.primary.opacity(0.08)
}


// MARK: - Section identity

/// Fixed per-domain hues so screens aren't wall-to-wall theme accent —
/// water is always sky, alcohol always amber, and so on.
extension Theme {
    static let waterTint = Color(hex: 0x38BDF8)     // sky
    static let foodTint = Color(hex: 0xFB923C)      // tangerine
    static let weightTint = Color(hex: 0xA78BFA)    // violet
    static let alcoholTint = Color(hex: 0xF59E0B)   // amber
    static let supplementTint = Color(hex: 0x2DD4BF) // teal
    static let workoutTint = Color(hex: 0xF43F5E)   // raspberry
    static let photoTint = Color(hex: 0xEC4899)     // pink
    static let sleepTint = Color(hex: 0x818CF8)     // periwinkle
}

/// Each meal gets its own hue for chips, rows, and charts.
extension Meal {
    var color: Color {
        switch self {
        case .breakfast: return Color(hex: 0xFBBF24)      // sunrise gold
        case .morningSnack: return Color(hex: 0x34D399)   // mint
        case .lunch: return Color(hex: 0xFB923C)          // midday orange
        case .afternoonSnack: return Color(hex: 0x2DD4BF) // teal
        case .dinner: return Color(hex: 0x818CF8)         // dusk indigo
        case .dessert: return Color(hex: 0xEC4899)        // pink
        }
    }
}

/// One of Steady's icons with its second part in the theme's accent color.
/// Apple's symbols, where one is still used, take `tint`.
struct TwoToneIcon: View {
    let name: String
    let tint: Color?

    init(_ name: String, tint: Color? = nil) {
        self.name = name
        self.tint = tint
    }

    var body: some View {
        if SteadyIcon.asset(for: name) == nil {
            Image(icon: name).foregroundStyle(tint ?? Theme.accent)
        } else {
            Image(icon: name).symbolRenderingMode(.palette).foregroundStyle(Color.primary, Theme.accent)
        }
    }
}

/// Small icon chip: a tinted glyph on a wash of its own hue. Tint it per
/// domain; falls back to the theme accent.
struct SectionIcon: View {
    let systemImage: String
    var size: CGFloat = 26
    var tint: Color? = nil

    var body: some View {
        let hue = tint ?? Theme.accent
        TwoToneIcon(systemImage, tint: hue)
            .font(.system(size: size * 0.52, weight: .semibold))
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(hue.opacity(0.15)))
    }
}

/// Form section header with an icon chip and natural-case title.
struct SectionHeader: View {
    let icon: String
    let title: String
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 8) {
            SectionIcon(systemImage: icon, size: 20, tint: tint)
            Text(title)
                .font(.footnote.bold())
                .foregroundStyle(.primary.opacity(0.8))
        }
        .textCase(nil)
        .padding(.bottom, 2)
    }
}

// MARK: - Card

/// An instrument panel: matte face, hairline edge, and a short index mark in
/// the card's own hue on the top edge.
struct Card<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    var tint: Color? = nil
    /// Shows a chevron at the end of the title row: the card opens
    /// something when tapped. Every tappable dashboard card sets it, so
    /// a card with no chevron is one you only read.
    var opens = false
    /// What the card means, behind an info button instead of under every chart.
    var info: String? = nil
    @ViewBuilder var content: Content
    @State private var showInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 7) {
                    if let icon {
                        TwoToneIcon(icon, tint: tint)
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    Text(title.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textDim)
                        .kerning(1.4)
                    if opens {
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.bold())
                            .foregroundStyle(Theme.textDim)
                    }
                    if let info {
                        Spacer()
                        Button { showInfo = true } label: {
                            Image(systemName: "info.circle").font(.subheadline).foregroundStyle(Theme.textDim)
                                .padding(8).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(-8)
                        .accessibilityLabel("About \(title)")
                        .popover(isPresented: $showInfo) {
                            Text(info)
                                .font(.footnote)
                                .padding()
                                .frame(width: 280)
                                .fixedSize(horizontal: false, vertical: true)
                                .presentationCompactAdaptation(.popover)
                        }
                    }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(tint: tint ?? Theme.accent)
    }
}

extension View {
    /// The panel behind a card, for things that lay out their own insides.
    func panel(tint: Color? = nil, radius: CGFloat = 16) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline))
                .overlay(alignment: .topLeading) {
                    if let tint {
                        Capsule().fill(tint).frame(width: 22, height: 2).padding(.leading, radius)
                    }
                }
        }
    }
}

// MARK: - Gauge

/// A gauge with its reading in the middle and its name underneath.
struct StatRing: View {
    let value: Double        // 0...1+
    let label: String
    let detail: String
    var overIsBad = false
    var size: CGFloat = 92
    var tint: Color? = nil   // per-metric hue; theme accent when nil

    private var over: Bool { overIsBad && value > 1.0 }

    var body: some View {
        VStack(spacing: 2) {
            TickGauge(value: value, tint: over ? Theme.danger : (tint ?? Theme.accent))
                .frame(width: size, height: size)
                .animation(.spring(response: 0.6, dampingFraction: 0.8), value: value)
                .overlay {
                    Text(detail)
                        .font(Theme.readout(17))
                        .foregroundStyle(over ? Theme.danger : .primary)
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .padding(.horizontal, 17)
                }
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(detail)")
        .accessibilityValue("\(Int(min(value, 9.99) * 100)) percent")
    }
}

// MARK: - Bar

struct GradientBar: View {
    let value: Double        // 0...1+
    var overIsBad = false
    var tint: Color? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface2)
                Capsule()
                    .fill(overIsBad && value > 1 ? AnyShapeStyle(Theme.danger)
                          : tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Theme.gradient))
                    .frame(width: value <= 0 ? 0 : max(6, geo.size.width * min(1, value)))
            }
        }
        .frame(height: 6)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: value)
    }
}

// MARK: - Form styling helper

extension View {
    /// Shared styling for Form-based screens: the sky behind, and keyboard
    /// that gets out of the way when you scroll.
    func themedForm(horizon: CGFloat = 176) -> some View {
        self
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(SkyBackdrop(horizon: horizon))
            // The root's tint doesn't reach a page already pushed, so a new
            // accent only showed after leaving Appearance.
            .modifier(AccentTint())
    }

    /// Scroll-screen version of the same backdrop.
    func brandBackground(horizon: CGFloat = 176, visitors: Bool = false) -> some View {
        background(SkyBackdrop(horizon: horizon, visitors: visitors))
    }

    func themedRoot() -> some View {
        modifier(ThemedRoot())
    }
}

private struct AccentTint: ViewModifier {
    private let store = ThemeStore.shared
    func body(content: Content) -> some View { content.tint(store.palette.accents.0) }
}

/// A `Form` whose rows are the same panels as every card, instead of the
/// system's grey. A row that sets its own background keeps it.
struct PanelForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { Group { content }.listRowBackground(Theme.surface) }
    }
}

/// `List`, likewise.
struct PanelList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        List { Group { content }.listRowBackground(Theme.surface) }
    }
}

/// Applies tint and appearance mode; re-renders when the
/// user changes theme settings. Sheets don't inherit `preferredColorScheme`
/// from the presenting view, so apply this to every sheet root too.
private struct ThemedRoot: ViewModifier {
    private let store = ThemeStore.shared

    func body(content: Content) -> some View {
        content
            .tint(store.palette.accents.0)
            .preferredColorScheme(store.mode.colorScheme)
            .background(KeyboardGestures().accessibilityHidden(true))
    }
}

// MARK: - Keyboard helper

extension View {
    /// "Done" above number pads, which have no return key, and above every
    /// keyboard for VoiceOver and Switch Control. Otherwise a tap outside the
    /// field or a swipe down closes it (`KeyboardGestures`), and nothing sits
    /// on top of what's being typed. Apply once per Form/List with fields.
    func keyboardDoneButton() -> some View { modifier(KeyboardDone()) }

    /// Taps here leave the keyboard up: a message box, where Send is part of
    /// typing.
    func keepsKeyboard() -> some View { background(KeyboardKeeper().accessibilityHidden(true)) }
}

private struct KeyboardDone: ViewModifier {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @State private var onNumberPad = false

    func body(content: Content) -> some View {
        content.toolbar {
            if voiceOver || switchControl || onNumberPad {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { Keyboard.dismiss() }.accessibilityIdentifier("keyboard.done")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            let type = (note.object as? UITextField)?.keyboardType
            onNumberPad = [.numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad].contains(type)
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { _ in onNumberPad = false }
    }
}

/// While the keyboard is up, a tap outside the field or a swipe down anywhere
/// above the keys puts it away.
///
/// One pair of recognizers per window, so they cover every screen and sheet.
/// The swipe goes ahead of scrolling and of the sheet's own swipe: the first
/// one only closes the keyboard, and can't take a half-written form with it.
/// The tap takes nothing over: a button under the finger still works.
private struct KeyboardGestures: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Anchor() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Anchor: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is SwipeDown }) else { return }
            window.addGestureRecognizer(SwipeDown())
            window.addGestureRecognizer(TapOutside())
        }
    }

    private final class TapOutside: UITapGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            addTarget(self, action: #selector(tapped))
            delegate = self
            cancelsTouchesInView = false
        }

        @objc private func tapped() { Keyboard.dismiss() }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let v = view {
                // Moving to another field, or Paste in the menu over this one.
                if v is UITextField || v is UITextView || NSStringFromClass(type(of: v)).contains("EditMenu") { return false }
                view = v.superview
            }
            return !KeyboardKeeper.covers(touch)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    private final class SwipeDown: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
        private var keyboardIsUp = false

        init() {
            super.init(target: nil, action: nil)
            addTarget(self, action: #selector(swiped))
            delegate = self
            maximumNumberOfTouches = 1
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(shown), name: UIResponder.keyboardDidShowNotification, object: nil)
            center.addObserver(self, selector: #selector(hidden), name: UIResponder.keyboardWillHideNotification, object: nil)
        }

        @objc private func shown() { keyboardIsUp = true }
        @objc private func hidden() { keyboardIsUp = false }
        @objc private func swiped() { if state == .began { Keyboard.dismiss() } }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard keyboardIsUp else { return false }
            var view = touch.view
            while let v = view {
                // These use a downward drag themselves.
                if v is UISlider || v is UIPickerView || v is UIDatePicker { return false }
                // Selecting text, or reading back up through a long note.
                if let text = v as? UITextView, text.selectedRange.length > 0 || text.contentOffset.y > 1 { return false }
                view = v.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            let v = velocity(in: view)
            return keyboardIsUp && v.y > 0 && v.y > abs(v.x) * 1.5
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            keyboardIsUp && other is UIPanGestureRecognizer
        }
    }
}

/// Marks an area `KeyboardGestures` leaves alone.
private struct KeyboardKeeper: UIViewRepresentable {
    private static let areas = NSHashTable<UIView>.weakObjects()

    static func covers(_ touch: UITouch) -> Bool {
        areas.allObjects.contains { $0.window != nil && $0.window === touch.window && $0.bounds.contains(touch.location(in: $0)) }
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Self.areas.add(view)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

enum Keyboard {
    /// Puts the keyboard away, whichever field has it. `UIApplication.shared`
    /// doesn't exist in the share sheet, so this goes by its selector.
    static func dismiss() {
        let app = UIApplication.value(forKeyPath: "sharedApplication") as? UIApplication
        app?.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: - Haptics

/// Thin wrapper over the feedback generators so taps and confirmations feel
/// physical instead of silent. Cheap to call; the OS coalesces rapid hits.
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
}

// MARK: - Button styles (spring press + haptic)

/// A subtle spring scale-down with a light haptic on press — keeps the
/// button's own look, just adds the tactile "give." Use anywhere:
/// `.buttonStyle(.pressable)`.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.tap() }
            }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// A prominent call-to-action: accent (or tinted) fill, dark ink, no glow.
/// `.buttonStyle(.primaryAction)` or `.buttonStyle(.primaryAction(tint:))`.
struct PrimaryActionButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? Theme.onAccent : Theme.textDim)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                if !isEnabled { shape.fill(Theme.surface2) }
                else if let tint { shape.fill(tint) }
                else { shape.fill(Theme.gradient) }
            }
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.65), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.tap() }
            }
    }
}

extension ButtonStyle where Self == PrimaryActionButtonStyle {
    static var primaryAction: PrimaryActionButtonStyle { PrimaryActionButtonStyle() }
    static func primaryAction(tint: Color) -> PrimaryActionButtonStyle {
        PrimaryActionButtonStyle(tint: tint)
    }
}
