import AppKit
import CoreText
import QuartzCore

// Shapes, after Freeform's basic set. A shape is a text layer with a `shape` style: like a sticky
// note its box is its own size and its text wraps inside (in the part of the outline text fits in),
// but it is drawn as an outline with a fill and a stroke. Lines and arrows have no text.

struct ShapeStyle: Codable, Equatable {
    var type: String
    /// nil: no fill (always, for lines).
    var fill: String?
    var stroke: String
    /// The stroke's width; 0: none (lines always have one).
    var width: Double

    var kind: ShapeKind { ShapeKind.of(type) }
    var isLine: Bool { kind.isLine }
}

struct ShapeKind {
    let id: String
    let name: String
    /// The outline on a 100 × 100 square, y down (nil: drawn by `ShapeKind.path`).
    let svg: String?
    /// Where text goes, as fractions of the box (x0, y0, x1, y1).
    let text: (Double, Double, Double, Double)

    var isLine: Bool { id == "line" || id == "arrow" }

    /// In the picker's order.
    static let all: [ShapeKind] = [
        .init(id: "line", name: "Line", svg: nil, text: (0, 0, 0, 0)),
        .init(id: "arrow", name: "Arrow", svg: nil, text: (0, 0, 0, 0)),
        .init(id: "square", name: "Square", svg: "M0 0H100V100H0Z", text: (0.06, 0.06, 0.94, 0.94)),
        .init(id: "rounded", name: "Rounded square", svg: nil, text: (0.08, 0.08, 0.92, 0.92)),
        .init(id: "circle", name: "Circle", svg: nil, text: (0.15, 0.15, 0.85, 0.85)),
        .init(id: "triangle", name: "Triangle", svg: "M50 0L100 100H0Z", text: (0.27, 0.45, 0.73, 0.9)),
        .init(id: "right-triangle", name: "Right triangle", svg: "M0 0L100 100H0Z", text: (0.06, 0.5, 0.5, 0.92)),
        .init(id: "diamond", name: "Diamond", svg: "M50 0L100 50L50 100L0 50Z", text: (0.25, 0.25, 0.75, 0.75)),
        .init(id: "pentagon", name: "Pentagon", svg: "M50 0L100 38L81 100H19L0 38Z", text: (0.2, 0.3, 0.8, 0.9)),
        .init(id: "hexagon", name: "Hexagon", svg: "M25 0H75L100 50L75 100H25L0 50Z", text: (0.2, 0.14, 0.8, 0.86)),
        .init(id: "star", name: "Star", svg: "M50 0L62.4 33.8L98.6 35.5L70.4 58.1L80.4 93L50 73L19.6 93L29.6 58.1L1.4 35.5L37.6 33.8Z", text: (0.33, 0.38, 0.67, 0.68)),
        .init(id: "heart", name: "Heart", svg: "M50 96C17 74 0 55 0 32C0 14 13 2 29 2C38 2 45 7 50 15C55 7 62 2 71 2C87 2 100 14 100 32C100 55 83 74 50 96Z", text: (0.2, 0.18, 0.8, 0.62)),
        .init(id: "bubble", name: "Speech bubble", svg: "M50 0C78 0 100 17 100 39C100 61 78 78 50 78C44 78 38 77 33 76L10 100L15 70C5 62 0 51 0 39C0 17 22 0 50 0Z", text: (0.14, 0.14, 0.86, 0.66)),
        .init(id: "arrow-shape", name: "Arrow shape", svg: "M0 30H60V5L100 50L60 95V70H0Z", text: (0.06, 0.32, 0.62, 0.68)),
        .init(id: "double-arrow", name: "Double arrow", svg: "M0 50L28 15V33H72V15L100 50L72 85V67H28V85Z", text: (0.28, 0.35, 0.72, 0.65)),
    ]
    static func of(_ id: String) -> ShapeKind { all.first { $0.id == id } ?? all[2] }

    /// Each outline parsed once (a `static let` is built once, safely, whichever thread asks first:
    /// previews are drawn off the main thread).
    private static let parsed: [String: CGPath] = {
        var out: [String: CGPath] = [:]
        for k in all { if let svg = k.svg { let p = CGMutablePath(); SVGPath.add(svg, to: p); out[svg] = p } }
        return out
    }()
    private static func unit(_ svg: String) -> CGPath {
        if let p = parsed[svg] { return p }
        let p = CGMutablePath()
        SVGPath.add(svg, to: p)
        return p
    }

    /// How far in from the box's edge an outline (or a line's round end) of this width is drawn,
    /// so that all of it stays inside the box: the box is what is selected, snapped and exported.
    static func inset(_ size: CGSize, stroke: Double) -> Double {
        max(0, min(stroke / 2, size.width / 2 - 0.5, size.height / 2 - 0.5))
    }

    /// The outline in a box of this size, y down, drawn in from the edge by half a stroke this wide.
    /// A line runs across the middle.
    func path(_ size: CGSize, stroke: Double = 0) -> CGPath {
        let w = max(size.width, 0.1), h = max(size.height, 0.1)
        let p = CGMutablePath()
        if isLine {
            // A line is thin across: its ends come in, its middle stays put.
            let s = max(0, min(stroke / 2, w / 2 - 0.5))
            p.move(to: CGPoint(x: s, y: h / 2))
            p.addLine(to: CGPoint(x: w - s, y: h / 2))
            return p
        }
        let s = Self.inset(size, stroke: stroke)
        let r = CGRect(x: s, y: s, width: max(0.1, w - 2 * s), height: max(0.1, h - 2 * s))
        switch id {
        case "rounded":
            let c = min(r.width, r.height) * 0.2
            p.addRoundedRect(in: r, cornerWidth: c, cornerHeight: c)
        case "circle":
            p.addEllipse(in: r)
        default:
            var t = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width / 100, y: r.height / 100)
            return Self.unit(svg ?? "M0 0H100V100H0Z").copy(using: &t) ?? p
        }
        return p
    }

    /// An arrow's head at the line's right end, as open strokes (its tip clear of the box's edge).
    static func head(_ size: CGSize, width: Double) -> CGPath {
        let p = CGMutablePath()
        let len = min(max(12, width * 4.5), size.width * 0.45)
        let tip = CGPoint(x: size.width - max(0, min(width / 2, size.width / 2 - 0.5)), y: size.height / 2), a = 32 * Double.pi / 180
        p.move(to: CGPoint(x: tip.x - len * cos(a), y: tip.y - len * sin(a)))
        p.addLine(to: tip)
        p.addLine(to: CGPoint(x: tip.x - len * cos(a), y: tip.y + len * sin(a)))
        return p
    }

    /// The part of a box this size that its text fits in, clear of a stroke this wide.
    func textArea(_ size: CGSize, stroke: Double) -> CGRect {
        let (x0, y0, x1, y1) = text
        let pad = max(8, stroke / 2 + 6)
        let r = CGRect(x: size.width * x0, y: size.height * y0, width: size.width * (x1 - x0), height: size.height * (y1 - y0))
        let inner = r.insetBy(dx: min(pad, r.width / 4), dy: min(pad / 2, r.height / 4))
        return inner.width > 1 && inner.height > 1 ? inner : r
    }
}

extension ShapeStyle {
    /// What a new shape gets: the last fill chosen, no outline; lines a dark 3 pt stroke.
    static func new(_ type: String) -> ShapeStyle {
        let kind = ShapeKind.of(type)
        if kind.isLine { return ShapeStyle(type: kind.id, fill: nil, stroke: nextStroke, width: 3) }
        return ShapeStyle(type: kind.id, fill: nextFill, stroke: "#191919", width: 0)
    }

    static let fills: [(name: String, hex: String)] = [
        ("Blue", "#6AB0F3"), ("Sky", "#BFE0FF"), ("Green", "#7FCB8E"), ("Mint", "#CDEFD4"), ("Yellow", "#FFD84D"), ("Butter", "#FFF1B8"),
        ("Orange", "#FF9F5A"), ("Red", "#F2665E"), ("Pink", "#F7A8C4"), ("Purple", "#A78BF0"), ("Gray", "#C4C4C0"), ("White", "#FFFFFF"), ("Black", "#191919"),
    ]
    static let strokes: [(name: String, hex: String)] = [
        ("Black", "#191919"), ("Gray", "#8A8A86"), ("White", "#FFFFFF"), ("Blue", "#2383E2"), ("Red", "#E5484D"), ("Orange", "#F27B1F"), ("Green", "#2F9E58"),
    ]
    static let widths: [(name: String, value: Double)] = [("None", 0), ("Thin", 1.5), ("Medium", 3), ("Thick", 6)]

    /// The fill and line colour the next shape gets: the last ones chosen.
    static var nextFill: String {
        get { UserDefaults.standard.string(forKey: "crunch.shape.fill").flatMap { Colors.rgb($0) != nil ? $0 : nil } ?? "#6AB0F3" }
        set { UserDefaults.standard.set(newValue, forKey: "crunch.shape.fill") }
    }
    static var nextStroke: String {
        get { UserDefaults.standard.string(forKey: "crunch.shape.stroke").flatMap { Colors.rgb($0) != nil ? $0 : nil } ?? "#191919" }
        set { UserDefaults.standard.set(newValue, forKey: "crunch.shape.stroke") }
    }

    static let side = 160.0
    static let lineSize = CGSize(width: 240, height: 32)
    static let minSide = 16.0
}

/// A shape layer that never animates its changes.
private final class StillShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

/// A shape on the board: its outline, an arrow's head and its text.
final class ShapeItemLayer: ItemLayer {
    private let outline = StillShape()
    private let head = StillShape()
    private let ink = Ink()
    private var drawnScale: CGFloat = 0
    /// The canvas is dark: text in a shape without fill is light.
    private var dark = false

    private final class Ink: StillLayer {
        weak var owner: ShapeItemLayer?
        override func draw(in ctx: CGContext) { owner?.drawText(in: ctx) }
    }

    override init(item: CanvasItem) {
        super.init(item: item)
        for s in [outline, head] {
            s.lineJoin = .round
            s.lineCap = .round
            addSublayer(s)
        }
        head.fillColor = nil
        ink.owner = self
        ink.isOpaque = false
        ink.needsDisplayOnBoundsChange = true
        addSublayer(ink)
        update(item)
        ink.setNeedsDisplay()
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        let old = item
        super.update(new)
        let style = new.shape ?? ShapeStyle.new("square")
        let size = CGSize(width: new.w, height: new.h)
        for l in [outline, head, ink] { l.frame = bounds }
        let stroke = style.isLine ? max(0.5, style.width) : style.width
        outline.path = style.kind.path(size, stroke: stroke)
        outline.fillColor = style.isLine ? nil : style.fill.map { Colors.cg($0) }
        outline.strokeColor = stroke > 0 ? Colors.cg(style.stroke) : nil
        outline.lineWidth = stroke
        head.isHidden = style.kind.id != "arrow"
        if !head.isHidden {
            head.path = ShapeKind.head(size, width: stroke)
            head.strokeColor = Colors.cg(style.stroke)
            head.lineWidth = stroke
        }
        if new.text != old.text || new.fontSize != old.fontSize || new.fontWeight != old.fontWeight || new.fontFamily != old.fontFamily
            || new.color != old.color || new.note != old.note || new.shape != old.shape || new.w != old.w || new.h != old.h { ink.setNeedsDisplay() }
    }

    override func appearance(radius: Double, shadow: Bool, dark: Bool) {
        if dark != self.dark {
            self.dark = dark
            ink.setNeedsDisplay()
        }
    }

    /// While its text is being edited the editor draws it; the outline stays.
    var editing = false { didSet { ink.isHidden = editing } }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        let ideal = screenScale * max(1, pow(2, ceil(log2(max(zoom, 0.01)))))
        let cap = 4096 / max(1, max(item.w, item.h))
        let scale = CGFloat(min(ideal, max(screenScale, cap)))
        if scale != drawnScale, settled || scale > drawnScale {
            drawnScale = scale
            ink.contentsScale = scale
            outline.contentsScale = scale
            head.contentsScale = scale
            ink.setNeedsDisplay()
        }
    }

    private func drawText(in ctx: CGContext) {
        guard item.text?.isEmpty == false else { return }
        ctx.saveGState()
        if !ink.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: item.h)
            ctx.scaleBy(x: 1, y: -1)
        }
        NoteItemLayer.draw(item, in: ctx, dark: dark)
        ctx.restoreGState()
    }

    /// The shape from its top left corner, y down, for previews and exports.
    static func draw(_ it: CanvasItem, in ctx: CGContext, dark: Bool = false) {
        guard let style = it.shape else { return }
        let size = CGSize(width: it.w, height: it.h)
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        let stroke = style.isLine ? max(0.5, style.width) : style.width
        let path = style.kind.path(size, stroke: stroke)
        if let f = style.fill, !style.isLine {
            ctx.addPath(path)
            ctx.setFillColor(Colors.cg(f))
            ctx.fillPath()
        }
        if stroke > 0 {
            ctx.setStrokeColor(Colors.cg(style.stroke))
            ctx.setLineWidth(stroke)
            ctx.addPath(path)
            if style.kind.id == "arrow" { ctx.addPath(ShapeKind.head(size, width: stroke)) }
            ctx.strokePath()
        }
        ctx.restoreGState()
        NoteItemLayer.draw(it, in: ctx, dark: dark)
    }

    /// A new shape: it settles onto the board.
    func appear() {
        let scale = CASpringAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.86
        scale.toValue = 1
        scale.stiffness = 420
        scale.damping = 26
        scale.duration = scale.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = Float(item.opacity ?? 1)
        fade.duration = 0.12
        add(scale, forKey: "appear")
        add(fade, forKey: "appearFade")
    }
}

extension CanvasView {
    /// A new shape in the middle of the view (or at a point), selected.
    func createShape(_ type: String, at point: CGPoint? = nil) {
        guard let store, store.loaded else { return }
        finishEdit()
        if textTool { setTextTool(false) }
        var style = ShapeStyle.new(type)
        // A dark line would vanish on a dark canvas.
        if style.isLine, dark, Colors.isDark(style.stroke) { style.stroke = "#EDEDEC" }
        let size = style.isLine ? ShapeStyle.lineSize : CGSize(width: ShapeStyle.side, height: ShapeStyle.side)
        let c = point ?? toWorld(CGPoint(x: bounds.midX, y: (bounds.height - Self.dockSpace) / 2))
        var x = c.x - size.width / 2, y = c.y - size.height / 2
        // Not exactly on top of another one.
        while store.sorted.contains(where: { $0.isShape && abs($0.x - x) < 1 && abs($0.y - y) < 1 }) { x += 24; y += 24 }
        let it = CanvasItem(id: UUID().uuidString.lowercased(), projectId: store.boardId, kind: "text", assetId: "", text: "", fontSize: NoteStyle.fontSize,
                            fontWeight: 600, note: NoteStyle(), shape: style, x: x, y: y, w: size.width, h: size.height, z: store.maxZ + 1,
                            rotation: 0, src: "", naturalW: 0, naturalH: 0)
        store.newTextId = nil
        store.commit(before: [it.id: nil], after: [it.id: it])
        store.select([it.id])
        render(settled: true)
        if !settings.reduceMotion, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { (live[it.id] as? ShapeItemLayer)?.appear() }
    }
}
