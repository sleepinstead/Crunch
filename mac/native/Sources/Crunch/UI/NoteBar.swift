import SwiftUI

// The bar over selected sticky notes and shapes, as in Freeform. Notes: a colour dot and "Aa".
// Shapes: fill, outline and "Aa" (lines: outline only). Each opens a panel.

extension AppModel {
    /// Where the bar goes: the selected notes on screen, or nil when it isn't shown.
    func updateNoteBar() {
        var next: CGRect?
        if let store = canvas.store, !interacting, !store.selection.isEmpty {
            let sel = store.selection.compactMap { store.items[$0] }
            if sel.allSatisfy({ $0.isBox && $0.selectable }), let b = Geo.boundsOf(sel) {
                let v = canvas.view
                next = CGRect(x: b.minX * v.zoom + v.x, y: b.minY * v.zoom + v.y, width: b.width * v.zoom, height: b.height * v.zoom)
            }
        }
        if next != noteBar { noteBar = next }
        if next == nil, noteMenu != nil, !interacting { noteMenu = nil }
    }
}

struct NoteBar: View {
    /// The panel opens under the bar, when there is no room over it.
    let below: Bool
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t

    /// The selected notes and shapes (the bar shows only when that's all that is selected).
    private var notes: [CanvasItem] { model.selectedItems.filter(\.isBox) }
    private var allNotes: Bool { !notes.isEmpty && notes.allSatisfy(\.isNote) }
    private var allShapes: Bool { !notes.isEmpty && notes.allSatisfy(\.isShape) }
    private var allLines: Bool { !notes.isEmpty && notes.allSatisfy(\.isLine) }
    private var anyLine: Bool { notes.contains(where: \.isLine) }
    private func same<T: Equatable>(_ f: (CanvasItem) -> T) -> T? {
        notes.first.flatMap { a in notes.allSatisfy { f($0) == f(a) } ? f(a) : nil }
    }
    private func set(_ f: [String: Any]) { model.cmd("noteStyle", f) }
    private func open(_ m: String) {
        withAnimation(Ease.standard(0.14, motion: model.motion)) { model.noteMenu = model.noteMenu == m ? nil : m }
    }

    var body: some View {
        VStack(spacing: 8) {
            if !below { panel }
            bar
            if below { panel }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(allShapes ? "Shape" : allNotes ? "Sticky note" : "Notes and shapes")
    }

    private var bar: some View {
        HStack(spacing: 2) {
            if allNotes {
                Button { open("color") } label: {
                    dot(same { $0.note?.color ?? "yellow" }).frame(width: Metric.icon, height: Metric.icon)
                }
                .buttonStyle(ChipStyle(on: model.noteMenu == "color"))
                .accessibilityLabel("Note color")
            }
            if allShapes {
                if !anyLine {
                    Button { open("fill") } label: {
                        hexDot(fills.count == 1 ? fills.first! : "mixed").frame(width: Metric.icon, height: Metric.icon)
                    }
                    .buttonStyle(ChipStyle(on: model.noteMenu == "fill"))
                    .accessibilityLabel("Fill")
                }
                Button { open("outline") } label: {
                    let strokeHex = same { $0.shape?.stroke ?? "#191919" }
                    OutlineMark(color: strokeHex.map { Color.hex($0) } ?? t.text,
                                width: same { $0.shape?.width ?? 0 } ?? 1.5, line: allLines,
                                faint: strokeHex.map { Colors.faint($0, onDark: t.dark) } ?? false)
                        .frame(width: Metric.icon, height: Metric.icon)
                }
                .buttonStyle(ChipStyle(on: model.noteMenu == "outline"))
                .accessibilityLabel(allLines ? "Line" : "Outline")
            }
            if !allLines {
                if allShapes { line }
                Button { open("text") } label: {
                    Text("Aa").font(.jakarta(TypeSize.emphasis, 600)).frame(width: Metric.icon, height: Metric.icon)
                }
                .buttonStyle(ChipStyle(on: model.noteMenu == "text"))
                .accessibilityLabel("Text style")
            }
        }
        .modifier(Card(t: t, padding: 4))
    }

    @ViewBuilder private var panel: some View {
        if let m = model.noteMenu {
            Group {
                switch m {
                case "color": colors
                case "fill": fillPanel
                case "outline": outlinePanel
                default: text
                }
            }
            .modifier(Card(t: t, padding: 6))
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: below ? .top : .bottom)))
        }
    }

    private func dot(_ color: String?, size: CGFloat = 18) -> some View {
        Circle()
            .fill(color.map { AnyShapeStyle(Color.hex(NoteStyle.hex($0))) }
                  ?? AnyShapeStyle(AngularGradient(colors: (NoteStyle.colors + [NoteStyle.colors[0]]).map { .hex($0.hex) }, center: .center)))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 1))
            .frame(width: size, height: size)
    }

    /// A shape's fill: a colour, none (a ring), or several.
    private func hexDot(_ hex: String?, size: CGFloat = 18) -> some View {
        ZStack {
            if hex == "mixed" {
                Circle().fill(AngularGradient(colors: (ShapeStyle.fills + [ShapeStyle.fills[0]]).map { .hex($0.hex) }, center: .center))
            } else if let hex {
                Circle().fill(Color.hex(hex))
            } else {
                // No fill: a ring with a slash.
                Circle().fill(t.surface)
                Path { p in p.move(to: CGPoint(x: size * 0.2, y: size * 0.8)); p.addLine(to: CGPoint(x: size * 0.8, y: size * 0.2)) }
                    .stroke(Color.hex("#E5484D"), lineWidth: 1.5)
            }
        }
        .overlay(Circle().strokeBorder(Color(white: 0.5, opacity: 0.4), lineWidth: 1))
        .frame(width: size, height: size)
    }

    /// The selected shapes' fills, as each is (nil: none).
    private var fills: Set<String?> { Set(notes.compactMap(\.shape).map { $0.fill?.uppercased() }) }

    private var fillPanel: some View {
        let now = fills.count == 1 ? fills.first! : "mixed"
        return VStack(alignment: .leading, spacing: 2) {
            // Two rows of seven: the thirteen colours, then no fill.
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(ShapeStyle.fills[(row * 7)..<min(ShapeStyle.fills.count, row * 7 + 7)], id: \.hex) { c in
                        NoteSwatch(name: c.name, on: now == c.hex, action: { set(["fill": c.hex]) }) { hexDot(c.hex, size: 20) }
                    }
                    if row == 1 {
                        NoteSwatch(name: "No fill", on: now == nil, action: { set(["fill": NSNull()]) }) { hexDot(nil, size: 20) }
                    }
                }
            }
        }
        .fixedSize()
    }

    private var outlinePanel: some View {
        let width = same { $0.shape?.width ?? 0 }
        let stroke = same { $0.shape?.stroke.uppercased() ?? "" }
        let showsStroke = anyLine || notes.contains { ($0.shape?.width ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 6) {
            WidthControl(value: width, least: anyLine ? 0.5 : 0) { set(["width": $0]) }
            HStack(spacing: 2) {
                ForEach(ShapeStyle.strokes, id: \.hex) { c in
                    NoteSwatch(name: c.name, on: showsStroke && stroke == c.hex, action: { set(["stroke": c.hex]) }) { hexDot(c.hex, size: 20) }
                }
            }
        }
        .fixedSize()
    }

    private var colors: some View {
        let now = same { $0.note?.color ?? "yellow" }
        return HStack(spacing: 2) {
            ForEach(NoteStyle.colors, id: \.id) { c in
                NoteSwatch(name: c.name, on: c.id == now, action: { set(["color": c.id]) }) { dot(c.id, size: 20) }
            }
        }
    }

    private var text: some View {
        let size = same { $0.fontSize ?? NoteStyle.fontSize }
        let bold = same { ($0.fontWeight ?? 500) >= 700 } == true
        let italic = same { $0.note?.italic == true } == true
        let underline = same { $0.note?.underline == true } == true
        let list = same { NoteText.isList($0.text ?? "") } == true
        let align = same { $0.note?.align ?? "center" }, valign = same { $0.note?.valign ?? "middle" }
        return VStack(spacing: 4) {
            // Two rows in the same two columns, so they line up: style | size, then alignment | position.
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    toggle("Bold", "Bold", bold) { set(["bold": !bold]) }
                        .disabled(!notes.contains { Fonts.hasWeights($0.fontFamily) })
                    toggle("Italic", "Italic", italic) { set(["italic": !italic]) }
                    toggle("Underline", "Underline", underline) { set(["underline": !underline]) }
                    toggle("List", "Bulleted list", list) { set(["list": !list]) }
                }
                .frame(width: Self.left, alignment: .leading)
                line
                HStack(spacing: 2) {
                    toggle("Minus", "Smaller text", false) { set(["size": step(size, -1)]) }
                    Text(size.map { "\(Int($0.rounded()))" } ?? "–").font(.jakarta(TypeSize.body, 500, tabular: true)).foregroundStyle(t.text)
                        .frame(maxWidth: .infinity).accessibilityLabel("Text size \(size.map { "\(Int($0.rounded()))" } ?? "mixed")")
                    toggle("Plus", "Larger text", false) { set(["size": step(size, 1)]) }
                }
                .frame(width: Self.right)
            }
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    toggle("AlignLeft", "Align left", align == "left") { set(["align": "left"]) }.frame(maxWidth: .infinity)
                    toggle("AlignCenter", "Align center", align == "center") { set(["align": "center"]) }.frame(maxWidth: .infinity)
                    toggle("AlignRight", "Align right", align == "right") { set(["align": "right"]) }.frame(maxWidth: .infinity)
                }
                .frame(width: Self.left)
                line
                HStack(spacing: 2) {
                    toggle("ArrowUpToLine", "Text at the top", valign == "top") { set(["valign": "top"]) }.frame(maxWidth: .infinity)
                    toggle("FoldVertical", "Text in the middle", valign == "middle") { set(["valign": "middle"]) }.frame(maxWidth: .infinity)
                    toggle("ArrowDownToLine", "Text at the bottom", valign == "bottom") { set(["valign": "bottom"]) }.frame(maxWidth: .infinity)
                }
                .frame(width: Self.right)
            }
        }
        .fixedSize()
    }

    /// The panel's two columns: four buttons, then three.
    private static let left = Metric.icon * 4 + 6
    private static let right = Metric.icon * 3 + 4

    private var line: some View { Rectangle().fill(t.border).frame(width: 1, height: 18).padding(.horizontal, 4) }

    private func toggle(_ icon: String, _ tip: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        IconButton(icon: icon, on: on, tip: tip, action: action)
    }

    /// The next size up or down.
    private func step(_ size: Double?, _ by: Int) -> Double {
        let now = size ?? NoteStyle.fontSize
        return by > 0 ? NoteStyle.sizes.first { $0 > now + 0.5 } ?? now : NoteStyle.sizes.last { $0 < now - 0.5 } ?? now
    }

    /// The dock's surface.
    private struct Card: ViewModifier {
        let t: Tone, padding: CGFloat
        func body(content: Content) -> some View {
            content.padding(padding)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).elevation(.panel, t, radius: Metric.Radius.panel))
        }
    }
}

private struct NoteSwatch<Dot: View>: View {
    let name: String, on: Bool
    let action: () -> Void
    @ViewBuilder let dot: () -> Dot
    @Environment(\.tone) private var t
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            dot()
                .overlay(Circle().stroke(on ? t.text : .clear, lineWidth: 1.5).padding(-3.5))
                .scaleEffect(hover ? 1.1 : 1)
                .animation(.easeOut(duration: 0.12), value: hover)
                .frame(width: Metric.icon, height: Metric.icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 15))
        .onHover { hover = $0 }
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// An outline's width: a slider and the number, 0 (none) to 20 pt. A drag is one change, made on release.
private struct WidthControl: View {
    let value: Double?
    let least: Double
    let apply: (Double) -> Void
    @Environment(\.tone) private var t
    @State private var live: Double?
    @State private var text = ""
    @FocusState private var typing: Bool
    private static let most = 20.0

    var body: some View {
        let shown = live ?? value ?? 0
        HStack(spacing: 8) {
            Text("Width").font(.jakarta(TypeSize.caption, 600)).foregroundStyle(t.text2)
            Slider(value: Binding(get: { shown }, set: { live = ($0 * 2).rounded() / 2 }), in: least...Self.most) { editing in
                if !editing, let v = live { apply(v); live = nil }
            }
            .controlSize(.small)
            .tint(t.accent)
            .frame(width: 150)
            .accessibilityLabel("Outline width")
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.jakarta(TypeSize.caption, 600, tabular: true))
                .multilineTextAlignment(.trailing)
                .frame(width: 30)
                .padding(.horizontal, 6).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(t.surfaceSunk))
                .focused($typing)
                .onSubmit { commit() }
                .onChange(of: typing) { if !$0 { commit() } }
                .accessibilityLabel("Outline width in points")
            Text("pt").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3)
        }
        .onAppear { text = Self.format(shown) }
        .onChange(of: shown) { if !typing { text = Self.format($0) } }
    }

    private func commit() {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")) else { text = Self.format(value ?? 0); return }
        let clamped = min(Self.most, max(least, v))
        text = Self.format(clamped)
        if clamped != value { apply(clamped) }
    }
    private static func format(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }
}

/// The outline button's mark: a rounded square (a line, for lines) drawn in the outline's colour and width.
private struct OutlineMark: View {
    let color: Color, width: Double, line: Bool
    /// The colour would vanish on the bar (white on light, black on dark): it gets a grey edge.
    var faint = false
    var body: some View {
        Canvas { ctx, size in
            let w = CGFloat(min(3, max(1.2, width == 0 ? 1.2 : width / 1.6)))
            let edge = GraphicsContext.Shading.color(Color(white: 0.5, opacity: 0.6))
            if line {
                var p = Path(); p.move(to: CGPoint(x: 3, y: size.height - 3)); p.addLine(to: CGPoint(x: size.width - 3, y: 3))
                if faint { ctx.stroke(p, with: edge, style: StrokeStyle(lineWidth: w + 1.6, lineCap: .round)) }
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round))
            } else {
                let r = CGRect(x: 2.5, y: 2.5, width: size.width - 5, height: size.height - 5)
                if width == 0 {
                    // No outline: a grey square with a red slash, like "no fill".
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 3.5), with: .color(Color(white: 0.5, opacity: 0.7)), style: StrokeStyle(lineWidth: 1.4))
                    var slash = Path(); slash.move(to: CGPoint(x: 1.5, y: size.height - 1.5)); slash.addLine(to: CGPoint(x: size.width - 1.5, y: 1.5))
                    ctx.stroke(slash, with: .color(Color.hex("#E5484D")), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                } else {
                    if faint { ctx.stroke(Path(roundedRect: r, cornerRadius: 3.5), with: edge, style: StrokeStyle(lineWidth: w + 1.6)) }
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 3.5), with: .color(color), style: StrokeStyle(lineWidth: w))
                }
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// Centred over the notes, clear of their handles; at the window's top when they reach it.
struct NoteBarPlace: Layout {
    let rect: CGRect
    let below: Bool
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        let s = v.sizeThatFits(.unspecified)
        let x = max(8, min(rect.midX - s.width / 2, bounds.width - s.width - 8))
        // The bar itself stays put whichever way its panel opens.
        let y = rect.minY - 16 - (below ? Self.bar : s.height)
        v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + max(8, min(y, bounds.height - 74 - s.height))), anchor: .topLeading, proposal: ProposedViewSize(s))
    }
    private static let bar = Metric.icon + 8
    /// Is there too little room above the bar for its panel?
    static func below(_ r: CGRect) -> Bool { r.minY < 150 }
}

/// Apple's sidebar symbol (sidebar.left), from its SF Symbols template.
struct SidebarGlyph: Shape {
    private static let base: CGPath = {
        let p = CGMutablePath()
        SVGPath.add("M39.3066-5.32227L46.1914-5.32227L46.1914-64.9414L39.3066-64.9414ZM26.6113 0.390625L84.668 0.390625C94.6777 0.390625 100.342-5.66406 100.342-16.5039L100.342-53.9062C100.342-64.7461 94.6777-70.8008 84.668-70.8008L26.6113-70.8008C15.8203-70.8008 9.76562-64.7461 9.76562-53.9062L9.76562-16.5039C9.76562-5.66406 15.8203 0.390625 26.6113 0.390625ZM26.6113-6.68945C20.3613-6.68945 16.7969-10.2051 16.7969-16.5039L16.7969-53.9062C16.7969-60.2051 20.3613-63.7207 26.6113-63.7207L83.4961-63.7207C89.7949-63.7207 93.3105-60.2051 93.3105-53.9062L93.3105-16.5039C93.3105-10.2051 89.7949-6.68945 83.4961-6.68945ZM31.9336-49.5605C33.252-49.5605 34.375-50.7324 34.375-52.002C34.375-53.2715 33.252-54.3457 31.9336-54.3457L24.2676-54.3457C22.998-54.3457 21.875-53.2715 21.875-52.002C21.875-50.7324 22.998-49.5605 24.2676-49.5605ZM31.9336-39.7949C33.252-39.7949 34.375-40.918 34.375-42.2363C34.375-43.5059 33.252-44.5801 31.9336-44.5801L24.2676-44.5801C22.998-44.5801 21.875-43.5059 21.875-42.2363C21.875-40.918 22.998-39.7949 24.2676-39.7949ZM31.9336-30.0293C33.252-30.0293 34.375-31.1523 34.375-32.4219C34.375-33.6914 33.252-34.7656 31.9336-34.7656L24.2676-34.7656C22.998-34.7656 21.875-33.6914 21.875-32.4219C21.875-31.1523 22.998-30.0293 24.2676-30.0293Z", to: p)
        return p
    }()
    func path(in rect: CGRect) -> Path {
        let b = Self.base.boundingBoxOfPath
        let k = min(rect.width / b.width, rect.height / b.height)
        var t = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: k, y: k).translatedBy(x: -b.midX, y: -b.midY)
        return Path(Self.base.copy(using: &t) ?? Self.base)
    }
}
