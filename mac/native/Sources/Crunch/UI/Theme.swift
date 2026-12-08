import SwiftUI

/// Crunch's design tokens: quiet, neutral chrome so the canvas does
/// the talking. Two tones; the interface follows Settings › Interface theme ("auto" follows the
/// board's colour).
struct Tone: Equatable {
    let dark: Bool
    let surface, surfaceSunk, surfaceHover, border, borderStrong: Color
    let text, text2, text3, danger: Color
    private(set) var accent, accentSoft: Color
    /// Marks and text on the accent.
    private(set) var accentText = Color.white

    static let light = Tone(
        dark: false,
        surface: .hex(0xFFFFFF), surfaceSunk: .hex(0xF4F4F3), surfaceHover: .hex(0xF0F0EF),
        border: .hex(0xE9E9E7), borderStrong: .hex(0xDCDCD9),
        text: .hex(0x191919), text2: .hex(0x5F5F5C), text3: .hex(0x767672),
        danger: .hex(0xDC2626), accent: .hex(0x2383E2), accentSoft: .hex(0x2383E2, 0.08))

    static let dark = Tone(
        dark: true,
        surface: .hex(0x232322), surfaceSunk: .hex(0x1A1A19), surfaceHover: .hex(0x2E2E2D),
        border: .hex(0x363634), borderStrong: .hex(0x454543),
        text: .hex(0xEDEDEC), text2: .hex(0xB4B4B0), text3: .hex(0x9A9A96),
        danger: .hex(0xF87171), accent: .hex(0x4A9FF0), accentSoft: .hex(0x4A9FF0, 0.14))

    /// The tone with the chosen accent colour ("" is Crunch blue).
    static func of(dark: Bool, accent hex: String) -> Tone {
        var t: Tone = dark ? .dark : .light
        guard !hex.isEmpty else { return t }
        let c = Colors.accent(hex, dark: dark)
        t.accent = Color(.sRGB, red: c.0, green: c.1, blue: c.2)
        t.accentSoft = t.accent.opacity(dark ? 0.14 : 0.08)
        t.accentText = Colors.wantsBlack(on: c) ? .black : .white
        return t
    }
}

extension Color {
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, opacity: a)
    }
    static func hex(_ s: String) -> Color {
        guard let (r, g, b) = Colors.rgb(s) else { return .clear }
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

private struct ToneKey: EnvironmentKey { static let defaultValue = Tone.light }
private struct MotionKey: EnvironmentKey { static let defaultValue = 1.0 }
extension EnvironmentValues {
    var tone: Tone { get { self[ToneKey.self] } set { self[ToneKey.self] = newValue } }
    /// Animation speed (Settings › Animation speed): 1, 1.6 or 2.4; 0 when motion is reduced.
    var motion: Double { get { self[MotionKey.self] } set { self[MotionKey.self] = newValue } }
}

/// The app's font, Plus Jakarta Sans (the same files the web interface used).
extension Font {
    static func jakarta(_ size: CGFloat, _ weight: Double = 500, tabular: Bool = false) -> Font {
        Font(Fonts.jakarta(size: size, weight: weight, tabular: tabular) as CTFont)
    }
}

/// The interface's easing (`--ease`).
enum Ease {
    static func standard(_ d: Double, motion: Double) -> Animation? {
        motion == 0 ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: d * motion)
    }
    /// The sidebar and drawers: gliding in, quickly out. Reduced motion only fades.
    static func drawer(_ shown: Bool, motion: Double) -> Animation {
        if motion == 0 { return .linear(duration: 0.12) }
        return shown ? .timingCurve(0.32, 0.72, 0, 1, duration: 0.3 * motion) : .timingCurve(0.4, 0, 1, 1, duration: 0.12 * motion)
    }
    /// Popups and menus: the same, a little quicker.
    static func popup(_ shown: Bool, motion: Double) -> Animation {
        if motion == 0 { return .linear(duration: 0.12) }
        return shown ? .timingCurve(0.32, 0.72, 0, 1, duration: 0.24 * motion) : .timingCurve(0.4, 0, 1, 1, duration: 0.12 * motion)
    }
}

/// Box shadows from the CSS, as stacked SwiftUI shadows. A 0 0 0 1px "ring" is a stroke overlay.
struct CSSShadow {
    let x: CGFloat, y: CGFloat, blur: CGFloat, color: Color
    init(x: CGFloat = 0, y: CGFloat, blur: CGFloat, color: Color) {
        self.x = x
        self.y = y
        self.blur = blur
        self.color = color
    }
}

extension View {
    /// --shadow-pop (popovers, menus, panels, dialogs).
    func popShadow(_ t: Tone, radius: CGFloat) -> some View {
        modifier(Shadows(radius: radius, ring: t.dark ? .white.opacity(0.06) : .hex(0x0F0F0F, 0.05), layers: t.dark
            ? [CSSShadow(y: 18, blur: 40, color: .black.opacity(0.6))]
            : [CSSShadow(y: 4, blur: 10, color: .hex(0x0F0F0F, 0.06)), CSSShadow(y: 18, blur: 40, color: .hex(0x0F0F0F, 0.12))]))
    }
    /// The sidebar, the dock and the note bar: a light lift, so the board stays in front.
    func dockShadow(_ t: Tone, radius: CGFloat) -> some View {
        modifier(Shadows(radius: radius, ring: t.dark ? .white.opacity(0.07) : .hex(0x0F0F0F, 0.06), layers: t.dark
            ? [CSSShadow(y: 4, blur: 14, color: .black.opacity(0.28))]
            : [CSSShadow(y: 1, blur: 2, color: .hex(0x0F0F0F, 0.03)), CSSShadow(y: 4, blur: 14, color: .hex(0x0F0F0F, 0.06))]))
    }
    /// --shadow-raised (selected segments).
    func raisedShadow(_ t: Tone, radius: CGFloat) -> some View {
        modifier(Shadows(radius: radius, ring: t.dark ? .white.opacity(0.08) : .hex(0x0F0F0F, 0.08),
                         layers: [CSSShadow(y: 1, blur: 2, color: t.dark ? .black.opacity(0.3) : .hex(0x0F0F0F, 0.06))]))
    }
    /// inset 0 0 0 1px (a hairline inside the shape).
    func insetRing(_ color: Color, radius: CGFloat, width: CGFloat = 1) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(color, lineWidth: width))
    }
}

/// CSS blur radius ≈ 2 × the Gaussian sigma SwiftUI uses; spread is approximated by the shape.
private struct Shadows: ViewModifier {
    let radius: CGFloat
    let ring: Color
    let layers: [CSSShadow]
    func body(content: Content) -> some View {
        layers.reduce(AnyView(content.overlay(RoundedRectangle(cornerRadius: radius, style: .circular).stroke(ring, lineWidth: 1).padding(-0.5)))) { v, s in
            AnyView(v.shadow(color: s.color, radius: s.blur / 2, x: s.x, y: s.y))
        }
    }
}

/// The sizes every control is built from (one system, light and dark alike).
enum Metric {
    /// Buttons, text fields, menu rows.
    static let control: CGFloat = 32
    /// Small buttons, inline fields (the Design tab, fills), segments.
    static let small: CGFloat = 28
    /// Compact segments.
    static let compact: CGFloat = 24
    /// The tour's and the empty board's buttons.
    static let large: CGFloat = 36
    /// Icon buttons and dock tabs.
    static let icon: CGFloat = 30
    /// Every dialog.
    static let dialog: CGFloat = 400

    /// Small chips inside fields (Auto).
    static let chip: CGFloat = 22

    enum Radius {
        /// Badges, keycaps, colour chips.
        static let xs: CGFloat = 4
        /// Small chips, thumbnails, swatches in lists.
        static let sm: CGFloat = 6
        /// A pill inside a 10 pt group with 3 pt padding (segments, tabs).
        static let inner: CGFloat = 7
        /// Inline fields, rows.
        static let field: CGFloat = 8
        /// Icon buttons, tabs.
        static let icon: CGFloat = 9
        /// Segments, large buttons, cards.
        static let group: CGFloat = 10
        /// Menus and popovers.
        static let popover: CGFloat = 12
        /// Drawers, the sidebar, dialogs.
        static let panel: CGFloat = 14
        /// The welcome tour's card.
        static let sheet: CGFloat = 18
    }
}

/// The type scale: every size of text in the interface.
enum TypeSize {
    /// Shortcut keys, tags, chips.
    static let micro: CGFloat = 11
    /// Descriptions, section labels, captions.
    static let caption: CGFloat = 12
    /// Most text and controls.
    static let body: CGFloat = 13
    /// The tour's text and buttons.
    static let emphasis: CGFloat = 14
    /// Panel and dialog titles.
    static let title: CGFloat = 15
    /// The tour's headline.
    static let display: CGFloat = 20
}
