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
                    RoundedRectangle(cornerRadius: Metric.Radius.field).fill(Color.hex(ColorMath.hex(hsv))).frame(width: 32, height: Metric.control)
                        .insetRing(Color(white: 0.5, opacity: 0.3), radius: 8)
                    TextField("", text: $hexText)
                        .focused($hexFocused)
                        .modifier(FieldStyle(focused: hexFocused))
                        .font(.jakarta(TypeSize.body, 400, tabular: true))
                        .onChange(of: hexText) { v in
                            if let n = ColorMath.normalize(v), v.replacingOccurrences(of: "#", with: "").count == 6 {
                                hsv = ColorMath.hsv(n)
                                last = n
                                onChange(n)
                            }
                        }
                        .onSubmit { hexFocused = false }
                        .onChange(of: hexFocused) { if !$0 { hexText = last.uppercased() } }
                        .focusItem(ring: false, onFocus: { hexFocused = true }, focusedNow: hexFocused)
                        .accessibilityLabel("Hex colour")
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
            .shadow(color: .black.opacity(0.25), radius: 0.5)
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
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
    func close() { popup = nil }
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

    static let textColors = ["#191919", "#FFFFFF", "#6B6B6B", "#E03E3E", "#D9730D", "#DFAB01", "#0F7B6C", "#2383E2", "#9065B0"]

    @Environment(\.tone) private var t
    @ObservedObject private var fills = FillCenter.shared
    @State private var hex = ""
    @State private var hover = false
    @State private var chipFrame: CGRect = .zero
    @FocusState private var focused: Bool

    private var open: Bool { fills.popup?.id == id }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if open { fills.close() } else {
                    fills.popup = .init(id: id, anchor: chipFrame, host: host, title: title, swatches: swatches, allowAuto: allowAuto,
                                        value: color ?? autoColor, isAuto: allowAuto && color == nil && !mixed, onPreview: onPreview, onCommit: onCommit)
                }
            } label: {
                ZStack {
                    if mixed {
                        AngularGradient(colors: [.hex(0xE03E3E), .hex(0xDFAB01), .hex(0x0F7B6C), .hex(0x2383E2), .hex(0x9065B0), .hex(0xE03E3E)], center: .center)
                    } else {
                        Color.hex(color ?? autoColor)
                    }
                }
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.xs))
                .insetRing(Color(white: 0.5, opacity: 0.4), radius: 4)
                .overlay(RoundedRectangle(cornerRadius: Metric.Radius.sm).stroke(open ? t.accent : .clear, lineWidth: 2).padding(-2))
            }
            .buttonStyle(Plain(radius: 4, label: title))
            .accessibilityLabel(title)
            .accessibilityValue(mixed ? "Mixed" : color ?? "Auto")
            .padding(.leading, 3)
            .background(GeometryReader { g in Color.clear.onAppear { chipFrame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { chipFrame = $0 } })
            .tooltip("Color")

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

            if allowAuto {
                if color != nil {
                    AutoButton { onCommit(nil) }.tooltip("Follow the canvas color (Auto)")
                } else if !mixed {
                    Text("Auto").font(.jakarta(TypeSize.micro, 500)).foregroundStyle(t.text3).padding(.horizontal, 7).frame(height: Metric.chip)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: Metric.small)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
        .insetRing(focused ? t.accent : hover ? t.border : .clear, radius: Metric.Radius.field)
        .onHover { hover = $0 }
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

    var body: some View {
        GeometryReader { g in
            if let p = fills.popup {
                let w: CGFloat = 244
                let onRight = p.host.midX > g.size.width / 2
                let left: CGFloat = {
                    var l = onRight ? p.host.minX - 10 - w : p.host.maxX + 10
                    if l < 8 || l + w > g.size.width - 8 { l = max(8, min(p.anchor.minX, g.size.width - w - 8)) }
                    return l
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
                    ColorPickerView(value: p.value) { c in
                        fills.popup?.value = c
                        fills.popup?.isAuto = false
                        p.onPreview(c)
                    }
                    Text("Swatches").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).padding(.top, 12).padding(.bottom, 8)
                    HStack(spacing: 5) {
                        ForEach(p.swatches, id: \.self) { c in
                            Swatch(color: c, on: !p.isAuto && p.value.uppercased() == c, radius: 6) {
                                fills.popup?.value = c
                                fills.popup?.isAuto = false
                                p.onCommit(c)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(width: w)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.popover).fill(t.surface).popShadow(t, radius: Metric.Radius.popover))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(p.title)
                .focusScope("color")
                .chrome()
                .modifier(TopClamp(left: left, top: p.anchor.minY - 12, container: g.size))
            }
        }
    }
}

private struct TopClamp: ViewModifier {
    let left: CGFloat, top: CGFloat
    let container: CGSize
    @State private var h: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in Color.clear.onAppear { h = g.size.height }.onChange(of: g.size.height) { h = $0 } })
            .offset(x: left, y: max(8, min(top, container.height - h - 8)))
    }
}

/// A colour swatch.
struct Swatch: View {
    let color: String
    let on: Bool
    var radius: CGFloat = 8
    let action: () -> Void
    @Environment(\.tone) private var t
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: radius).fill(Color.hex(color))
                .aspectRatio(1, contentMode: .fit)
                .insetRing(Color(white: 0.5, opacity: 0.3), radius: radius)
                .overlay(RoundedRectangle(cornerRadius: radius + 2).stroke(on ? t.surface : .clear, lineWidth: 2).padding(-1))
                .overlay(RoundedRectangle(cornerRadius: radius + 3.5).stroke(on ? t.accent : .clear, lineWidth: 1.5).padding(-2.75))
                .scaleEffect(hover ? 1.08 : 1)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.12), value: hover)
        }
        .buttonStyle(Plain(radius: radius, group: "swatches", selectsOnFocus: true, selected: on, label: color))
        .onHover { hover = $0 }
        .tooltip(color)
        .accessibilityLabel("Colour \(color)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
