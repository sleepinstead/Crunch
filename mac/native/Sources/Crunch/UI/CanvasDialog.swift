import SwiftUI

// Making a canvas, or changing one: its name and background, beside a preview that follows every choice.

struct CanvasDraft: Equatable {
    /// The canvas being changed; nil for a new one.
    var id: String?
    var name = ""
    var pattern = "dots"
    var color = "#FFFFFF"
    var density = 1.0
    var strength = 1.0

    init(settings s: AppSettings) {
        pattern = s.newPattern
        color = s.newColor
    }

    init(_ p: Project) {
        id = p.id
        name = p.name
        pattern = p.pattern
        color = p.bgColor
        density = p.density
        strength = p.look?.strength ?? 1
    }

    var board: Board { Board(id: "", pattern: pattern, bgColor: color, density: density, strength: strength, view: BoardView(x: 0, y: 0, zoom: 1)) }
}

let strengths: [(value: Double, name: String)] = [(0.5, "Faint"), (0.75, "Soft"), (1, "Default"), (1.6, "Strong"), (2.4, "Bold")]

/// Ready-made backgrounds.
private struct CanvasStyle: Identifiable {
    let id: String, color: String, pattern: String
    var density = 1.0, strength = 1.0
    static let all: [CanvasStyle] = [
        .init(id: "Paper", color: "#FFFFFF", pattern: "dots"),
        .init(id: "Night", color: "#191919", pattern: "dots"),
        .init(id: "Cream", color: "#F6F1E7", pattern: "dots", strength: 0.75),
        .init(id: "Notebook", color: "#FDFCF6", pattern: "lines", strength: 1.6),
        .init(id: "Blueprint", color: "#1F3A5F", pattern: "grid", strength: 1.6),
        .init(id: "Sage", color: "#DDE6D8", pattern: "grid"),
        .init(id: "Blush", color: "#F7E3E0", pattern: "plain"),
        .init(id: "Plum", color: "#2E2136", pattern: "dots", density: 0.7),
    ]
    var board: Board { Board(id: "", pattern: pattern, bgColor: color, density: density, strength: strength, view: BoardView(x: 0, y: 0, zoom: 1)) }
}

/// A canvas's background as a picture.
struct BackgroundArt: View {
    let board: Board
    var scale: CGFloat = 1
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in
                cg.setFillColor(Colors.cg(board.bgColor))
                cg.fill(CGRect(origin: .zero, size: size))
                PatternLayer.draw(board, in: cg, size: size, scale: scale)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Making a canvas, or changing one, full screen: a big live preview of the canvas (its name typed
/// straight onto it), and the starting looks, colour and pattern beside it. Laid out on a
/// 1440 × 900 board and scaled to the window, like the welcome tour.
struct CanvasDialog: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @State private var d: CanvasDraft
    @State private var naming = true
    /// The opening: the preview rises and the panel slides in.
    @State private var shown = false
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion

    init(draft: CanvasDraft, size: CGSize) {
        _d = State(initialValue: draft)
        self.size = size
    }

    private var isNew: Bool { d.id == nil }
    private func submit() { model.finish(d) }
    private func close() { model.canvasDialog = nil }
    private static let W: CGFloat = 1440, H: CGFloat = 900

    var body: some View {
        let k = min(size.width / Self.W, size.height / Self.H)
        ZStack {
            (t.dark ? Color.hex(0x141414) : Color.hex(0xEDEDEB)).opacity(shown ? 1 : 0)
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: Self.W, height: Self.H)
                preview.offset(x: 24, y: 52)
                    .scaleEffect(shown ? 1 : 0.96, anchor: .center).opacity(shown ? 1 : 0)
                panel.frame(width: 392, height: 824).offset(x: 1020 + (shown ? 0 : 28), y: 52).opacity(shown ? 1 : 0)
            }
            .frame(width: Self.W, height: Self.H)
            .scaleEffect(k)
            .frame(width: size.width, height: size.height)
            
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(isNew ? "New canvas" : "Canvas settings")
        .focusScope("canvas", onEscape: close, defaultAction: submit, initial: "canvas-name")
        .onAppear {
            withAnimation(motion == 0 ? .linear(duration: 0.12) : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.42 * motion)) { shown = true }
        }
        .onDisappear { FillCenter.shared.close() }
    }

    // MARK: Preview

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let dark = Colors.isDark(d.color)
        let ink: Tone = dark ? .of(dark: true, accent: model.settings.accent) : .of(dark: false, accent: model.settings.accent)
        return ZStack(alignment: .topLeading) {
            BackgroundArt(board: d.board, scale: 1)
            doodle("selfie", 90, 230, 190); doodle("doggie", 340, 250, 300); doodle("dancing", 680, 210, 240)
            doodle("sitting-reading", 70, 520, 290); doodle("plant", 420, 540, 220); doodle("meditating", 640, 600, 240)
            Text("Collect first, sort later").font(.jakarta(14, 600)).foregroundStyle(Color.hex(0x4A3F10)).lineSpacing(14 * 0.35 - 3)
                .frame(width: 150, alignment: .leading).padding(14)
                .background(Color.hex(NoteStyle.hex("yellow")).shadow(color: Color.hex(0x503C00, 0.2), radius: 5, y: 3))
                .rotationEffect(.degrees(2)).offset(x: 740, y: 470)
            DialogField(placeholder: "Name your canvas", accessibilityName: "Canvas name", text: $d.name, focused: $naming, tone: ink,
                        onSubmit: submit, onCancel: close, fontSize: 64, fontWeight: 800)
                .frame(width: 856, height: 84)
                .focusItem("canvas-name", ring: false, onFocus: { naming = true }, focusedNow: naming)
                .offset(x: 56, y: 44)
            Text("Return \(isNew ? "creates it" : "saves")").font(.jakarta(13, 600)).foregroundStyle(ink.text2)
                .padding(.horizontal, 10).frame(height: 28)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ink.text.opacity(0.2)))
                .offset(x: 58, y: 140)
        }
        .frame(width: 968, height: 824, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(t.dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12), lineWidth: 1))
        .animation(.easeOut(duration: 0.3), value: d.color)
    }

    /// An Open Doodles illustration, loose on the canvas, in its own colours.
    private func doodle(_ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> some View {
        Doodles.image(name).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: w)
            .offset(x: x, y: y)
            .accessibilityHidden(true)
    }

    // MARK: Panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 30) {
            group("Start from") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(CanvasStyle.all) { s in
                        StyleButton(style: s, on: d.color.uppercased() == s.color && d.pattern == s.pattern && d.density == s.density && d.strength == s.strength) {
                            d.color = s.color; d.pattern = s.pattern; d.density = s.density; d.strength = s.strength
                        }
                    }
                }
            }
            group("Background") { ColorField(hex: $d.color) }
            group("Pattern") {
                VStack(spacing: 18) {
                    HStack(spacing: 8) {
                        ForEach([("dots", "Dots", "Grip"), ("grid", "Grid", "Grid3x3"), ("lines", "Lines", "Lines"), ("plain", "Plain", "Square")], id: \.0) { id, name, icon in
                            PatternTile(icon: icon, name: name, on: d.pattern == id) { d.pattern = id }
                        }
                    }
                    VStack(spacing: 6) {
                        PatternSlider(label: "Density", steps: densities, value: d.density) { d.density = $0 }
                        PatternSlider(label: "Strength", steps: strengths, value: d.strength) { d.strength = $0 }
                    }
                    .modifier(Faded(on: d.pattern == "plain"))
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button(action: close) { HStack(spacing: 10) { Text("Cancel"); Keycap(text: "esc") }.frame(maxWidth: .infinity) }
                    .buttonStyle(SheetButton(primary: false)).frame(width: 150)
                Button(action: submit) { HStack(spacing: 10) { Text(isNew ? "Create canvas" : "Save"); Keycap(text: "↩", onAccent: true) }.frame(maxWidth: .infinity) }
                    .buttonStyle(SheetButton(primary: true))
            }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.jakarta(13, 600)).foregroundStyle(t.text3).accessibilityAddTraits(.isHeader)
            c()
        }
    }

    private struct StyleButton: View {
        let style: CanvasStyle
        let on: Bool
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            Button(action: action) {
                VStack(alignment: .leading, spacing: 7) {
                    BackgroundArt(board: style.board, scale: 0.5)
                        .frame(height: 64)
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(Color(white: 0.5, opacity: 0.25)))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? t.accent : .clear, lineWidth: 2).padding(-2))
                        .offset(y: hover && !on ? -2 : 0)
                    Text(style.id).font(.jakarta(12, 600)).foregroundStyle(on ? t.text : t.text2)
                }
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: hover)
            }
            .buttonStyle(Plain(radius: 12, group: "styles", selected: on))
            .onHover { hover = $0 }
            .accessibilityLabel(style.id)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// The New canvas screen's colour: a field to pick saturation and brightness, a hue bar, the usual
/// swatches and a hex field.
private struct ColorField: View {
    @Binding var hex: String
    @Environment(\.tone) private var t
    @State private var hue = 0.0
    @State private var hexText = ""
    @State private var typing = false
    private static let swatches = ["#FFFFFF", "#F3EEE6", "#E9EEF8", "#DCE6D7", "#F6DDE2", "#1F3C6E", "#1E1E1D"]

    var body: some View {
        let c = ColorMath.hsv(hex)
        VStack(spacing: 12) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Color.hex(ColorMath.hex(HSV(h: hue, s: 1, v: 1))))
                    RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                    RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom))
                    Circle().fill(Color.hex(hex)).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: CGFloat(c.s) * g.size.width - 8, y: CGFloat(1 - c.v) * g.size.height - 8)
                }
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.08)))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let s = min(1, max(0, v.location.x / g.size.width)), b = 1 - min(1, max(0, v.location.y / g.size.height))
                    hex = ColorMath.hex(HSV(h: hue, s: s, v: b))
                })
            }
            .frame(height: 112)
            .accessibilityElement().accessibilityLabel("Saturation and brightness").accessibilityValue(hex)
            GeometryReader { g in
                let w = g.size.width - 18
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: (0...12).map { Color.hex(ColorMath.hex(HSV(h: min(359.9, Double($0) * 30), s: 1, v: 1))) }, startPoint: .leading, endPoint: .trailing))
                        .frame(height: 12)
                    Circle().strokeBorder(.white, lineWidth: 3).frame(width: 18, height: 18).shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .offset(x: CGFloat(hue / 360) * w)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    hue = min(359.9, max(0, Double((v.location.x - 9) / max(1, w)) * 360))
                    hex = ColorMath.hex(HSV(h: hue, s: c.s > 0.04 ? c.s : 0.6, v: c.v > 0.1 ? c.v : 0.9))
                })
            }
            .frame(height: 18)
            .accessibilityElement().accessibilityLabel("Hue").accessibilityValue("\(Int(hue)) degrees")
            .accessibilityAdjustableAction { d in
                hue = d == .increment ? min(359.9, hue + 10) : max(0, hue - 10)
                let c = ColorMath.hsv(hex)
                hex = ColorMath.hex(HSV(h: hue, s: c.s > 0.04 ? c.s : 0.6, v: c.v > 0.1 ? c.v : 0.9))
            }
            HStack(spacing: 8) {
                ForEach(Self.swatches, id: \.self) { s in
                    Button { hex = s } label: {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.hex(s)).frame(width: 26, height: 26)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(white: 0.5, opacity: 0.3)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hex.uppercased() == s ? t.accent : .clear, lineWidth: 1.5).padding(-3))
                    }
                    .buttonStyle(Plain(radius: 8)).accessibilityLabel("Background \(s)")
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.hex(hex)).frame(width: 18, height: 18)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.22)))
                    Text("#").font(.jakarta(13, 600)).foregroundStyle(t.text3)
                    DialogField(placeholder: "FFFFFF", accessibilityName: "Hex colour", text: $hexText, focused: $typing, tone: t,
                                onSubmit: { apply() }, onCancel: { hexText = String(hex.dropFirst()) }, autoFocus: false)
                        .frame(width: 58)
                        .onChange(of: hexText) { _ in apply() }
                }
                .padding(.leading, 6).padding(.trailing, 6).frame(width: 108, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(t.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(typing ? t.accent : t.border, lineWidth: typing ? 1.5 : 1))
            }
        }
        .onAppear { read() }
        .onChange(of: hex) { _ in read() }
    }

    private func read() {
        let c = ColorMath.hsv(hex)
        if c.s > 0.02 { hue = c.h }
        if !typing { hexText = String(hex.dropFirst()).uppercased() }
    }

    private func apply() {
        let t = hexText.uppercased().filter { "0123456789ABCDEF".contains($0) }
        if t.count == 6, "#" + t != hex.uppercased() { hex = "#" + t }
    }
}

private struct PatternTile: View {
    let icon: String, name: String, on: Bool
    let action: () -> Void
    @Environment(\.tone) private var t
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Icon(icon, size: 17)
                Text(name).font(.jakarta(12, 600))
            }
            .foregroundStyle(on || hover ? t.text : t.text3)
            .frame(maxWidth: .infinity).frame(height: 64)
            .background(RoundedRectangle(cornerRadius: 12).fill(on || hover ? t.surfaceHover : t.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? t.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 12, group: "patterns", selectsOnFocus: true, selected: on))
        .onHover { hover = $0 }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A key's name inside a button.
private struct Keycap: View {
    let text: String
    /// On the blue button: a light key with white text, so it reads against the accent.
    var onAccent = false
    @Environment(\.tone) private var t
    var body: some View {
        Text(text).font(.system(size: onAccent ? 12 : 11, weight: .bold)).foregroundStyle(onAccent ? Color.white : t.text2)
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(onAccent ? Color.white.opacity(0.28) : Color(white: 0.5, opacity: 0.22)))
            .offset(y: onAccent ? 1.5 : 0)
            .accessibilityHidden(true)
    }
}

private struct SheetButton: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, primary: primary) }
    private struct Face: View {
        let configuration: Configuration, primary: Bool
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            configuration.label.font(.jakarta(15, 600)).foregroundStyle(primary ? t.accentText : t.text)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(primary ? t.accent.opacity(hover ? 0.9 : 1) : t.dark ? (hover ? t.borderStrong : t.border) : (hover ? t.surfaceHover : t.surface)))
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .onHover { hover = $0 }
        }
    }
}

/// The background colour: the colour itself (it opens the full picker), a hue and a shade to drag,
/// and white and black.
private struct BackgroundColor: View {
    @Binding var hex: String
    /// The panel the full picker sits beside.
    let host: CGRect
    @Environment(\.tone) private var t
    @ObservedObject private var fills = FillCenter.shared
    @State private var hue = 0.0
    @State private var shade = 0.0
    /// The colour these two stand for, to tell a change made elsewhere.
    @State private var mine = ""
    @State private var chip: CGRect = .zero

    private static let id = "canvas-color"
    private var open: Bool { fills.popup?.id == Self.id }

    /// White, through the hue at its softest and strongest, to black.
    private static func color(_ hue: Double, _ shade: Double) -> HSV {
        if shade <= 0.5 { return HSV(h: hue, s: 0.75 * shade * 2, v: 1 - 0.08 * shade * 2) }
        let k = (shade - 0.5) * 2
        return HSV(h: hue, s: 0.75 - 0.75 * max(0, k - 0.8) * 5, v: 0.92 * (1 - k) + 0.09 * k)
    }
    private static func shade(_ c: HSV) -> Double {
        c.v >= 0.91 ? min(0.5, c.s / 0.75 / 2) : c.s < 0.06 && c.v > 0.5 ? (1 - c.v) / 2 : min(1, 0.5 + (0.92 - c.v) / 0.83 / 2)
    }
    private static func swift(_ c: HSV) -> Color { .hex(ColorMath.hex(c)) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if open { fills.close() } else {
                    fills.popup = .init(id: Self.id, anchor: chip, host: host, title: "Canvas color", swatches: boardSwatches, allowAuto: false, value: hex, isAuto: false,
                                        onPreview: { hex = $0 }, onCommit: { if let c = $0 { hex = c } })
                }
            } label: {
                RoundedRectangle(cornerRadius: Metric.Radius.group).fill(Color.hex(hex))
                    .insetRing(Color(white: 0.5, opacity: 0.35), radius: Metric.Radius.group)
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.group + 3).stroke(open ? t.accent : .clear, lineWidth: 2).padding(-3))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.group))
            .background(GeometryReader { g in Color.clear.onAppear { chip = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { chip = $0 } })
            .accessibilityLabel("Canvas color")
            .accessibilityValue(hex)
            VStack(spacing: 10) {
                ColorTrack(label: "Hue", value: hue / 360, colors: (0...12).map { Self.swift(HSV(h: Double($0) * 30 == 360 ? 359.9 : Double($0) * 30, s: 0.75, v: 0.95)) },
                           thumb: Self.swift(HSV(h: hue, s: 0.75, v: 0.95))) { v in
                    hue = min(359.9, v * 360)
                    // White and black have no hue to see: start from a soft one.
                    if shade < 0.06 || shade > 0.97 { shade = 0.16 }
                    push()
                }
                ColorTrack(label: "Shade", value: shade, colors: (0...12).map { Self.swift(Self.color(hue, Double($0) / 12)) }, thumb: .hex(hex)) { v in
                    shade = v
                    push()
                }
            }
            HStack(spacing: 6) {
                ForEach(boardSwatches, id: \.self) { c in Swatch(color: c, on: hex.uppercased() == c) { hex = c } }
            }
        }
        .onAppear { read(hex) }
        .onChange(of: hex) { if $0 != mine { read($0) } }
    }

    private func push() {
        mine = ColorMath.hex(Self.color(hue, shade))
        hex = mine
    }

    private func read(_ h: String) {
        let c = ColorMath.hsv(h)
        mine = h
        if c.s > 0.01 { hue = c.h }
        shade = Self.shade(c)
    }
}

/// A slim bar of colours to drag along.
private struct ColorTrack: View {
    let label: String
    let value: Double
    let colors: [Color]
    let thumb: Color
    let onChange: (Double) -> Void
    @Environment(\.tone) private var t

    private func set(_ v: Double) { onChange(min(1, max(0, v))) }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 14
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(Color(white: 0.5, opacity: 0.25), lineWidth: 1))
                    .frame(height: 10)
                Circle().fill(thumb).frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .overlay(Circle().stroke(.black.opacity(0.14), lineWidth: 1))
                    .elevation(.raised, dark: t.dark)
                    .offset(x: value * w)
            }
            .frame(height: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { set(Double(($0.location.x - 7) / max(1, w))) })
        }
        .frame(height: 14)
        // ← → move it (⇧ for bigger steps).
        .focusItem(radius: 7, onKey: { e in
            let d = e.modifierFlags.contains(.shift) ? 0.1 : 0.02
            switch e.keyCode {
            case 123, 125: set(value - d)
            case 124, 126: set(value + d)
            default: return false
            }
            return true
        })
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: 0...1) { Text(label) } }
    }
}

/// The pattern, two by two, with its density and strength beside it.
private struct PatternControls: View {
    let board: Board
    /// pattern, density or strength.
    let onChange: ([String: Any]) -> Void

    var body: some View {
        HStack(spacing: 18) {
            VStack(spacing: 6) {
                HStack(spacing: 6) { button("dots", "Dots", "Grip"); button("grid", "Grid", "Grid3x3") }
                HStack(spacing: 6) { button("lines", "Lines", "Lines"); button("plain", "Plain", "Square") }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pattern")
            VStack(spacing: 2) {
                PatternSlider(label: "Density", steps: densities, value: board.density) { onChange(["density": $0]) }
                PatternSlider(label: "Strength", steps: strengths, value: board.strength) { onChange(["strength": $0]) }
            }
            .modifier(Faded(on: board.pattern == "plain"))
        }
    }

    private func button(_ id: String, _ name: String, _ icon: String) -> some View {
        PatternButton(icon: icon, name: name, on: board.pattern == id) { onChange(["pattern": id]) }
    }

    private struct PatternButton: View {
        let icon: String, name: String
        let on: Bool
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Icon(icon, size: 17)
                    .foregroundStyle(on ? t.accent : hover ? t.text : t.text2)
                    .frame(width: 46, height: 38)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(on ? t.accentSoft : hover ? t.surfaceHover : t.surfaceSunk))
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.group).strokeBorder(on ? t.accent : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.group, group: "patterns", selectsOnFocus: true, selected: on))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .accessibilityLabel(name)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// A pattern's density or strength.
private struct PatternSlider: View {
    let label: String
    let steps: [(value: Double, name: String)]
    let value: Double
    let onChange: (Double) -> Void
    @Environment(\.tone) private var t

    private var index: Int { steps.indices.min { abs(steps[$0].value - value) < abs(steps[$1].value - value) } ?? 2 }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).foregroundStyle(t.text3)
                Spacer()
                Text(steps[index].name).foregroundStyle(t.text2)
            }
            .font(.jakarta(TypeSize.caption, 500))
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
            StepSlider(index: index, count: steps.count, onChange: { onChange(steps[$0].value) }, onDoubleClick: { onChange(1) }).environment(\.controlLabel, label)
        }
    }
}

/// Grayed out and off: a plain background has no marks to adjust.
private struct Faded: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.disabled(on).compositingGroup().opacity(on ? Disabled.opacity : 1).animation(.easeOut(duration: 0.12), value: on)
    }
}

/// Pattern, density, strength and colour, in the dock's background popover.
struct BackgroundControls: View {
    let id: String
    let board: Board
    /// The panel the colour popup sits beside.
    let host: CGRect
    /// pattern, density, strength or bgColor.
    let onChange: ([String: Any]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PatternControls(board: board, onChange: onChange)
            HStack(spacing: 6) {
                FillRow(id: id, color: board.bgColor, autoColor: board.bgColor, allowAuto: false, title: "Canvas color", swatches: boardSwatches, host: host,
                        onCommit: { c in if let c { onChange(["bgColor": c]) } },
                        onPreview: { c in onChange(["bgColor": c]) })
                ForEach(boardSwatches, id: \.self) { c in
                    Swatch(color: c, on: board.bgColor.uppercased() == c) { onChange(["bgColor": c]) }
                }
            }
        }
    }
}

/// Open Doodles (CC0) for the New canvas preview.
enum Doodles {
    private static var cache: [String: NSImage] = [:]
    static func image(_ name: String) -> Image {
        if let i = cache[name] { return Image(nsImage: i) }
        let file = "doodles/\(name).png"
        let url = Bundle.main.resourceURL?.appendingPathComponent(file)
        let img = url.flatMap(NSImage.init(contentsOf:))
            ?? NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Resources/\(file)"))
            ?? NSImage()
        cache[name] = img
        return Image(nsImage: img)
    }
}
