import AppKit
import SwiftUI

// Colour picking.

struct HSV: Equatable { var h: Double, s: Double, v: Double }

enum ColorMath {
    static func hsv(_ hex: String) -> HSV {
        let (r, g, b) = Colors.rgb(hex) ?? (0, 0, 0)
        let mx = max(r, g, b), d = mx - min(r, g, b)
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
            h *= 60
            if h < 0 { h += 360 }
        }
        return HSV(h: h, s: mx > 0 ? d / mx : 0, v: mx)
    }

    static func hex(_ c: HSV) -> String {
        func f(_ n: Double) -> Double {
            let k = (n + c.h / 60).truncatingRemainder(dividingBy: 6)
            return c.v - c.v * c.s * max(0, min(k, 4 - k, 1))
        }
        return "#" + [f(5), f(3), f(1)].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    /// "#abc", "abc", "#AABBCC" → "#AABBCC", or nil.
    static func normalize(_ s: String) -> String? {
        let v = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "").uppercased()
        if v.range(of: "^[0-9A-F]{6}$", options: .regularExpression) != nil { return "#" + v }
        if v.range(of: "^[0-9A-F]{3}$", options: .regularExpression) != nil { return "#" + v.map { "\($0)\($0)" }.joined() }
        return nil
    }
}

/// Saturation/brightness field, hue slider, eyedropper and hex input.
struct ColorPickerView: View {
    let value: String
    var showHex = true
    /// Quick colours in the hex row (the background pickers' light and dark).
    var swatches: [String] = []
    var onSwatch: (String) -> Void = { _ in }
    let onChange: (String) -> Void
    @Environment(\.tone) private var t
    @State private var hsv = HSV(h: 0, s: 0, v: 0)
    @State private var last = ""
    @State private var hexText = ""
    @FocusState private var hexFocused: Bool

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: Metric.Radius.field).fill(Color.hex(ColorMath.hex(HSV(h: hsv.h, s: 1, v: 1))))
                    RoundedRectangle(cornerRadius: Metric.Radius.field).fill(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                    RoundedRectangle(cornerRadius: Metric.Radius.field).fill(LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .bottom, endPoint: .top))
                    RoundedRectangle(cornerRadius: Metric.Radius.field).strokeBorder(Color(white: 0.5, opacity: 0.25), lineWidth: 1)
                    thumb(Color.hex(ColorMath.hex(hsv)))
                        .position(x: hsv.s * g.size.width, y: (1 - hsv.v) * g.size.height)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = min(1, max(0, v.location.x / g.size.width)), y = min(1, max(0, v.location.y / g.size.height))
                    set(HSV(h: hsv.h, s: x, v: 1 - y))
                })
                .onHover { if $0 { NSCursor.crosshair.push() } else { NSCursor.pop() } }
            }
            .frame(height: 140)
            // Arrows move the point (⇧ for bigger steps): ← → saturation, ↑ ↓ brightness.
            .focusItem(radius: 8, onKey: { e in
                let d = e.modifierFlags.contains(.shift) ? 0.1 : 0.01
                switch e.keyCode {
                case 123: set(HSV(h: hsv.h, s: max(0, hsv.s - d), v: hsv.v))
                case 124: set(HSV(h: hsv.h, s: min(1, hsv.s + d), v: hsv.v))
                case 125: set(HSV(h: hsv.h, s: hsv.s, v: max(0, hsv.v - d)))
                case 126: set(HSV(h: hsv.h, s: hsv.s, v: min(1, hsv.v + d)))
                default: return false
                }
                return true
            })
            .accessibilityElement()
            .accessibilityLabel("Saturation and brightness")
            .accessibilityValue("\(Int((hsv.s * 100).rounded())) percent saturation, \(Int((hsv.v * 100).rounded())) percent brightness")
            .accessibilityAdjustableAction { dir in
                set(HSV(h: hsv.h, s: hsv.s, v: dir == .increment ? min(1, hsv.v + 0.05) : max(0, hsv.v - 0.05)))
            }

            HStack(spacing: 8) {
                IconButton(icon: "Pipette", tip: "Pick a color from the screen") {
                    NSColorSampler().show { c in
                        guard let c = c?.usingColorSpace(.sRGB) else { return }
                        let hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                        set(ColorMath.hsv(hex))
                    }
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(LinearGradient(stops: [
                            .init(color: .hex(0xFF0000), location: 0), .init(color: .hex(0xFFFF00), location: 0.17), .init(color: .hex(0x00FF00), location: 0.33),
                            .init(color: .hex(0x00FFFF), location: 0.5), .init(color: .hex(0x0000FF), location: 0.67), .init(color: .hex(0xFF00FF), location: 0.83),
                            .init(color: .hex(0xFF0000), location: 1),
                        ], startPoint: .leading, endPoint: .trailing))
                        Capsule().strokeBorder(Color(white: 0.5, opacity: 0.25), lineWidth: 1)
                        thumb(Color.hex(ColorMath.hex(HSV(h: hsv.h, s: 1, v: 1))))
                            .position(x: hsv.h / 360 * g.size.width, y: 6)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        set(HSV(h: min(359.9, max(0, Double(v.location.x / g.size.width) * 360)), s: hsv.s, v: hsv.v))
                    })
                }
                .frame(height: 12)
                // ← → change the hue (⇧ by 10°).
                .focusItem(radius: 6, onKey: { e in
                    let d = e.modifierFlags.contains(.shift) ? 10.0 : 1.0
                    switch e.keyCode {
                    case 123, 125: set(HSV(h: max(0, hsv.h - d), s: hsv.s, v: hsv.v))
                    case 124, 126: set(HSV(h: min(359.9, hsv.h + d), s: hsv.s, v: hsv.v))
                    default: return false
                    }
                    return true
                })
                .accessibilityRepresentation {
                    Slider(value: Binding(get: { hsv.h }, set: { set(HSV(h: $0, s: hsv.s, v: hsv.v)) }), in: 0...359.9) { Text("Hue") }
                }
            }

            if showHex {
                HStack(spacing: 8) {
                    if swatches.isEmpty {
                        Circle().fill(Color.hex(ColorMath.hex(hsv))).frame(width: Swatch.size, height: Swatch.size)
                            .overlay(Circle().strokeBorder(Color(white: 0.5, opacity: 0.3), lineWidth: 1))
                    }
                    TextField("", text: $hexText)
                        .focused($hexFocused)
                        .modifier(FieldStyle(focused: hexFocused, accent: false))
                        .font(.jakarta(TypeSize.body, 400, tabular: true))
                        .onChange(of: hexText) { v in
                            // Only what was typed: showing a colour doesn't set it.
                            if let n = ColorMath.normalize(v), v.replacingOccurrences(of: "#", with: "").count == 6, n != last.uppercased() {
                                hsv = ColorMath.hsv(n)
                                last = n
                                onChange(n)
                            }
                        }
                        .onSubmit { hexFocused = false }
                        .onChange(of: hexFocused) { if !$0 { hexText = last.uppercased() } }
                        .focusItem(ring: false, onFocus: { hexFocused = true }, focusedNow: hexFocused)
                        .accessibilityLabel("Hex colour")
                    ForEach(swatches, id: \.self) { c in
                        Swatch(color: c, on: last.uppercased() == c) {
                            hsv = ColorMath.hsv(c)
                            last = c
                            hexText = c
                            onSwatch(c)
                        }
                    }
                }
            }
        }
        .onAppear { hsv = ColorMath.hsv(value); last = value.uppercased(); hexText = value.uppercased() }
        .onChange(of: value) { v in
            if v.uppercased() != last.uppercased() { hsv = ColorMath.hsv(v); last = v.uppercased() }
            if !hexFocused { hexText = v.uppercased() }
        }
    }

    private func thumb(_ fill: Color) -> some View {
        Circle().fill(fill).frame(width: 10, height: 10)
            .overlay(Circle().stroke(.white, lineWidth: 2).frame(width: 12, height: 12))
            .overlay(Circle().stroke(.black.opacity(0.14), lineWidth: 1).frame(width: 14.5, height: 14.5))
            .elevation(.raised, dark: t.dark)
            .frame(width: 14, height: 14)
            .allowsHitTesting(false)
    }

    private func set(_ next: HSV) {
        hsv = next
        let out = ColorMath.hex(next)
        last = out
        if !hexFocused { hexText = out }
        onChange(out)
    }
}

/// The open colour popup (one at a time), drawn beside the panel it came from.
@MainActor
final class FillCenter: ObservableObject {
    static let shared = FillCenter()
    struct Popup {
        let id: String
        let anchor: CGRect
        let host: CGRect
        let title: String
        let swatches: [String]
        let allowAuto: Bool
        var value: String
        var isAuto: Bool
        let onPreview: (String) -> Void
        let onCommit: (String?) -> Void
    }
    @Published var popup: Popup?
    /// Where the open popup is, in root coordinates.
    var frame: CGRect = .zero
    weak var window: NSWindow?
    func close() { popup = nil }

    /// The part of the window that can be seen: inside it and clear of the menu bar and Dock.
    func visibleArea(in size: CGSize) -> CGRect {
        let all = CGRect(origin: .zero, size: size)
        guard let w = window, let screen = w.screen else { return all }
        let vis = w.frame.intersection(screen.visibleFrame)
        guard !vis.isEmpty else { return all }
        // Window coordinates (bottom-left origin) to root coordinates (top-left origin).
        let r = CGRect(x: vis.minX - w.frame.minX, y: w.frame.maxY - vis.maxY, width: vis.width, height: vis.height)
        return r.intersection(all)
    }
}

/// Figma-style fill: a chip and the hex value; the chip opens the picker.
struct FillRow: View {
    let id: String
    let color: String?        // nil = Auto (follows the canvas)
    var mixed = false
    let autoColor: String
    var allowAuto = true
    var title = "Color"
    var swatches = FillRow.textColors
    /// The panel the popup sits beside.
    let host: CGRect
    let onCommit: (String?) -> Void
    let onPreview: (String) -> Void
    /// A narrow row: no trailing Auto (the empty field already reads "Auto", and the popup has it).
    var compact = false

    /// Text colours have no quick swatches: the picker alone.
    static let textColors: [String] = []

    @Environment(\.tone) private var t
    @ObservedObject private var fills = FillCenter.shared
    @State private var hex = ""
    @State private var hover = false
    @State private var boxHover = false
    @State private var chipFrame: CGRect = .zero
    @FocusState private var focused: Bool

    private var open: Bool { fills.popup?.id == id }

    var body: some View {
        // The same gap either side of the colour (the sidebar's row puts 6 before it).
        HStack(spacing: 6) {
            Button {
                if open { fills.close() } else {
                    fills.popup = .init(id: id, anchor: chipFrame, host: host, title: title, swatches: swatches, allowAuto: allowAuto,
                                        value: color ?? autoColor, isAuto: allowAuto && color == nil && !mixed, onPreview: onPreview, onCommit: onCommit)
                }
            } label: {
                // As in Settings: the colour inside a spectrum ring.
                ZStack {
                    if mixed {
                        Circle().fill(AngularGradient(colors: [.hex(0xE03E3E), .hex(0xDFAB01), .hex(0x0F7B6C), .hex(0x2383E2), .hex(0x9065B0), .hex(0xE03E3E)], center: .center))
                    } else {
                        Circle().fill(Color.hex(color ?? autoColor))
                    }
                }
                .overlay(Circle().strokeBorder(Color(white: 0.5, opacity: 0.35), lineWidth: 0.5))
                .padding(3.5)
                .overlay(Circle().strokeBorder(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 2.5))
                .frame(width: 24, height: 24)
                .scaleEffect(hover || open ? 1.08 : 1)
                .animation(.easeOut(duration: 0.12), value: hover || open)
                .contentShape(Circle())
            }
            .buttonStyle(Plain(radius: 12, label: title))
            .onHover { hover = $0 }
            .accessibilityLabel(title)
            .accessibilityValue(mixed ? "Mixed" : color ?? "Auto")
            .background(GeometryReader { g in Color.clear.onAppear { chipFrame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { chipFrame = $0 } })
            .tooltip("Color")

            // The hex value (and Auto) in a box of its own, beside the colour.
            HStack(spacing: 8) {
            TextField(mixed ? "Mixed" : "Auto", text: $hex)
                .textFieldStyle(.plain)
                .font(.jakarta(TypeSize.body, 400, tabular: true))
                .foregroundStyle(t.text)
                .focused($focused)
                .onSubmit { focused = false }
                .onChange(of: focused) { f in if !f { commitHex() } }
                .onChange(of: hex) { v in
                    let up = v.uppercased().replacingOccurrences(of: "#", with: "")
                    if up != v { hex = String(up.prefix(6)) }
                }
                .focusItem(ring: false, onFocus: { focused = true }, focusedNow: focused)
                .accessibilityLabel("\(title) hex")

            if allowAuto && !compact {
                if color != nil {
                    AutoButton { onCommit(nil) }.tooltip("Follow the canvas color (Auto)")
                } else if !mixed {
                    Text("Auto").font(.jakarta(TypeSize.micro, 500)).foregroundStyle(t.text3).padding(.horizontal, 7).frame(height: Metric.chip)
                }
            }
            }
            .padding(.leading, 9).padding(.trailing, 4)
            .frame(height: Metric.small)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
            .insetRing(focused || boxHover ? t.border : .clear, radius: Metric.Radius.field)
            .onHover { boxHover = $0 }
        }
        .onAppear(perform: resetHex)
        // onChange runs with this view's previous values: use the new one it passes in.
        .onChange(of: color) { c in resetHex(color: c, mixed: mixed) }
        .onChange(of: mixed) { m in resetHex(color: color, mixed: m) }
    }

    private func resetHex() { resetHex(color: color, mixed: mixed) }
    private func resetHex(color: String?, mixed: Bool) { hex = mixed ? "" : (color ?? "").replacingOccurrences(of: "#", with: "").uppercased() }

    private func commitHex() {
        if let n = ColorMath.normalize(hex), n != color?.uppercased() { onCommit(n) } else { resetHex() }
    }

    private struct AutoButton: View {
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Text("Auto").font(.jakarta(TypeSize.micro, 500)).foregroundStyle(hover ? t.text : t.text3)
                    .padding(.horizontal, 7).frame(height: Metric.chip)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(hover ? t.surfaceHover : .clear))
            }.buttonStyle(Plain(radius: 5)).onHover { hover = $0 }
        }
    }
}

/// The popup itself, placed by the root view.
struct FillPopupView: View {
    @ObservedObject var fills = FillCenter.shared
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion

    var body: some View {
        GeometryReader { g in
            if let p = fills.popup {
                let w: CGFloat = 244
                let area = fills.visibleArea(in: g.size)
                // Beside the panel it came from, on the side with room; else lined up with its chip.
                let left: CGFloat = {
                    let leftSide = p.host.minX - 10 - w, rightSide = p.host.maxX + 10
                    let preferLeft = p.host.midX > area.midX
                    for l in preferLeft ? [leftSide, rightSide] : [rightSide, leftSide] where l >= area.minX + 8 && l + w <= area.maxX - 8 { return l }
                    return max(area.minX + 8, min(p.anchor.minX, area.maxX - w - 8))
                }()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(p.title).font(.jakarta(TypeSize.body, 600)).foregroundStyle(t.text)
                        Spacer()
                        if p.allowAuto {
                            Button { p.onCommit(nil); fills.popup?.isAuto = true } label: {
                                Text("Auto").font(.jakarta(TypeSize.micro, 500)).foregroundStyle(p.isAuto ? t.text : t.text2)
                                    .padding(.horizontal, 8).frame(height: Metric.chip)
                                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(p.isAuto ? t.surfaceHover : .clear))
                            }
                            .buttonStyle(Plain(radius: 6, label: "Follow the canvas color"))
                            .tooltip("Follow the canvas color")
                            .accessibilityAddTraits(p.isAuto ? .isSelected : [])
                        }
                    }
                    .padding(.bottom, 10)
                    ColorPickerView(value: p.value, swatches: p.swatches, onSwatch: { c in
                        fills.popup?.value = c
                        fills.popup?.isAuto = false
                        p.onCommit(c)
                    }) { c in
                        fills.popup?.value = c
                        fills.popup?.isAuto = false
                        p.onPreview(c)
                    }
                }
                .padding(10)
                .frame(width: w)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.popover).fill(t.surface).elevation(.popup, t, radius: Metric.Radius.popover))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(p.title)
                .focusScope("color")
                .chrome()
                .modifier(TopClamp(left: left, width: w, top: p.anchor.minY - 12, area: area))
                .transition(.opacity)
            }
        }
        .animation(Ease.popup(fills.popup != nil, motion: motion), value: fills.popup?.id)
    }
}

/// Places the popup at its top-left, kept inside the visible area, and records where it is so a
/// click outside it can close it.
private struct TopClamp: ViewModifier {
    let left: CGFloat, width: CGFloat, top: CGFloat
    let area: CGRect
    @State private var h: CGFloat = 0
    func body(content: Content) -> some View {
        let y = max(area.minY + 8, min(top, area.maxY - h - 8))
        FillCenter.shared.frame = CGRect(x: left, y: y, width: width, height: h)
        return content
            .background(GeometryReader { g in Color.clear.onAppear { h = g.size.height }.onChange(of: g.size.height) { h = $0 } })
            .offset(x: left, y: y)
    }
}

/// A colour swatch.
struct Swatch: View {
    let color: String
    let on: Bool
    /// Every swatch in the app: a circle this size.
    static let size: CGFloat = 24
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Circle().fill(Color.hex(color))
                .frame(width: Self.size, height: Self.size)
                .overlay(Circle().strokeBorder(Color(white: 0.5, opacity: 0.3), lineWidth: 1))
                .scaleEffect(hover ? 1.08 : 1)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.12), value: hover)
        }
        .buttonStyle(Plain(radius: Self.size / 2, group: "swatches", selectsOnFocus: true, selected: on, label: color))
        .onHover { hover = $0 }
        .tooltip(color)
        .accessibilityLabel("Colour \(color)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
