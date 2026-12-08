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

struct CanvasDialog: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var d: CanvasDraft
    @State private var naming = true
    @State private var frame: CGRect = .zero

    init(draft: CanvasDraft) { _d = State(initialValue: draft) }

    private var isNew: Bool { d.id == nil }
    private func submit() { model.finish(d) }
    private func close() { model.canvasDialog = nil }

    /// The preview's side, which is also the popup's height inside its padding.
    private static let side: CGFloat = 344

    var body: some View {
        DialogBox(width: 700) {
            HStack(alignment: .top, spacing: 24) {
                preview
                VStack(spacing: 22) {
                    options
                    HStack(spacing: 8) {
                        Spacer()
                        Button("Cancel", action: close).buttonStyle(BtnStyle(kind: .secondary))
                        Button(isNew ? "Create canvas" : "Save", action: submit).buttonStyle(BtnStyle(kind: .primary))
                    }
                }
            }
            .frame(height: Self.side)
        }
        .accessibilityLabel(isNew ? "New canvas" : "Canvas settings")
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .focusScope("canvas", defaultAction: submit, initial: "canvas-name")
        .onDisappear { FillCenter.shared.close() }
    }

    // MARK: Preview

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            BackgroundArt(board: d.board, scale: 0.8)
            Group {
                sample(.sun, w: 78, h: 97).rotationEffect(.degrees(-4)).offset(x: -54, y: -36)
                sample(.bauhaus, w: 70, h: 87).rotationEffect(.degrees(3)).offset(x: 44, y: -50)
                sample(.waves, w: 88, h: 109).offset(x: 26, y: 48)
                Rectangle().fill(Color.hex(NoteStyle.hex("yellow"))).frame(width: 54, height: 54)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
                    .rotationEffect(.degrees(-3)).offset(x: -66, y: 62)
            }
            .scaleEffect(1.38)
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(white: 0.5, opacity: 0.22), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Preview")
    }

    private func sample(_ kind: Poster.Kind, w: CGFloat, h: CGFloat) -> some View {
        Poster(kind: kind).frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: model.settings.imageRadius))
            .shadow(color: .black.opacity(model.settings.imageShadow ? 0.28 : 0), radius: 7, y: 6)
    }

    // MARK: Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogField(placeholder: "Untitled", accessibilityName: "Name", text: $d.name, focused: $naming, tone: t, onSubmit: submit, onCancel: close)
                .modifier(FieldStyle(focused: naming))
                .focusItem("canvas-name", ring: false, onFocus: { naming = true }, focusedNow: naming)
            Spacer(minLength: 0)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(CanvasStyle.all) { s in
                    StyleButton(style: s, on: d.color.uppercased() == s.color && d.pattern == s.pattern && d.density == s.density && d.strength == s.strength) {
                        d.color = s.color
                        d.pattern = s.pattern
                        d.density = s.density
                        d.strength = s.strength
                    }
                }
            }
            Spacer(minLength: 0)
            PatternControls(board: d.board) { patch in
                if let v = patch["pattern"] as? String { d.pattern = v }
                if let v = patch["density"] as? Double { d.density = v }
                if let v = patch["strength"] as? Double { d.strength = v }
            }
            Spacer(minLength: 0)
            BackgroundColor(hex: $d.color, host: frame)
        }
        .frame(maxWidth: .infinity)
    }

    private struct StyleButton: View {
        let style: CanvasStyle
        let on: Bool
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            Button(action: action) {
                BackgroundArt(board: style.board, scale: 0.45)
                    .frame(height: 42)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color(white: 0.5, opacity: hover ? 0.5 : 0.28), lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: 13.5, style: .continuous).stroke(on ? t.accent : .clear, lineWidth: 2).padding(-3))
                    .animation(.easeOut(duration: 0.12), value: hover)
                    .contentShape(shape)
            }
            .buttonStyle(Plain(radius: 11, group: "styles", selected: on))
            .onHover { hover = $0 }
            .accessibilityLabel(style.id)
            .accessibilityAddTraits(on ? .isSelected : [])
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
