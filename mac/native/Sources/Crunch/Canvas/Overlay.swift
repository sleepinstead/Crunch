import AppKit
import QuartzCore

/// Everything drawn over the images in screen points, so lines stay 1 px sharp at any zoom:
/// selection boxes and handles, the hover outline, marquee, snap guides, size and angle labels,
/// and the drop highlight.
final class OverlayLayer: StillLayer {
    struct Tone {
        let accent: CGColor, accentText: CGColor, accentSoft: CGColor, primary: CGColor, primaryText: CGColor
        static func of(dark: Bool, accent hex: String) -> Tone {
            let c = Colors.accent(hex, dark: dark)
            func accent(_ a: Double) -> CGColor { CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: a) }
            let on: CGColor = Colors.wantsBlack(on: c) ? .black : .white
            return Tone(accent: accent(1), accentText: on, accentSoft: accent(dark ? 0.14 : 0.08),
                        primary: Colors.cg(dark ? "#f2f2f1" : "#171717"), primaryText: Colors.cg(dark ? "#161616" : "#ffffff"))
        }
    }

    private let hover = CAShapeLayer()
    private let boxes = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let marquee = CAShapeLayer()
    private let guides = CAShapeLayer()
    private let gapLines = CAShapeLayer()
    private let gapPills = CAShapeLayer()
    private var gapLabels: [CATextLayer] = []
    private let sizeLabel = Pill()
    private let angleLabel = Pill()
    private let dropRing = CAShapeLayer()
    private var tone = Tone.of(dark: false, accent: "")

    override init() {
        super.init()
        for l in [hover, boxes, handles, marquee, guides, gapLines, gapPills, dropRing] {
            l.actions = ["path": NSNull(), "hidden": NSNull(), "strokeColor": NSNull(), "fillColor": NSNull()]
            l.fillColor = nil
            addSublayer(l)
        }
        addSublayer(sizeLabel)
        addSublayer(angleLabel)
        hover.lineWidth = 1.5
        boxes.lineWidth = 1
        handles.lineWidth = 1
        handles.fillColor = .white
        marquee.lineWidth = 1
        guides.lineWidth = 1
        guides.strokeColor = Colors.cg("#f24822")
        gapLines.lineWidth = 1
        gapLines.strokeColor = Colors.cg("#ff24bd")
        gapPills.fillColor = Colors.cg("#ff24bd")
        dropRing.lineWidth = 2
        sizeLabel.isHidden = true
        angleLabel.isHidden = true
        setTone(dark: false, accent: "")
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func setTone(dark: Bool, accent: String) {
        tone = Tone.of(dark: dark, accent: accent)
        hover.strokeColor = tone.accent
        boxes.strokeColor = tone.accent
        handles.strokeColor = tone.accent
        marquee.strokeColor = tone.accent
        marquee.fillColor = tone.accentSoft
        dropRing.strokeColor = tone.accent
        dropRing.fillColor = tone.accentSoft
        sizeLabel.colors(background: tone.accent, text: tone.accentText)
        angleLabel.colors(background: tone.primary, text: tone.primaryText)
    }

    /// Corners of an item in screen points: nw, ne, se, sw.
    static func corners(_ it: CanvasItem, _ v: BoardView) -> [CGPoint] {
        let t = it.degrees * Geo.rad
        let cx = it.x + it.w / 2, cy = it.y + it.h / 2
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sy in
            let lx = sx * it.w / 2, ly = sy * it.h / 2
            let wx = cx + lx * cos(t) - ly * sin(t), wy = cy + lx * sin(t) + ly * cos(t)
            return CGPoint(x: wx * v.zoom + v.x, y: wy * v.zoom + v.y)
        }
    }

    private static func polygon(_ pts: [CGPoint], into path: CGMutablePath) {
        path.addLines(between: pts)
        path.closeSubpath()
    }

    /// The hover outline follows the image's shape: an inset line, rounded like the image.
    func setHover(_ it: CanvasItem?, view v: BoardView, radius: Double) {
        guard let it else { hover.path = nil; return }
        let w = it.w * v.zoom, h = it.h * v.zoom
        let inset = 0.75
        let r = max(0, (it.isText ? 0 : radius) * v.zoom - inset)
        let rect = CGRect(x: -w / 2 + inset, y: -h / 2 + inset, width: max(0, w - 2 * inset), height: max(0, h - 2 * inset))
        var t = CGAffineTransform(translationX: (it.x + it.w / 2) * v.zoom + v.x, y: (it.y + it.h / 2) * v.zoom + v.y).rotated(by: it.degrees * Geo.rad)
        hover.path = CGPath(roundedRect: rect, cornerWidth: min(r, rect.width / 2), cornerHeight: min(r, rect.height / 2), transform: &t)
    }

    /// Selection boxes; corner handles for one unlocked layer (or the group box of several).
    func setSelection(_ sel: [CanvasItem], view v: BoardView, editing: String?, handlesOn: Bool) {
        let boxPath = CGMutablePath(), handlePath = CGMutablePath()
        func handle(at p: CGPoint, angle: Double) {
            var t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: angle)
            handlePath.addPath(CGPath(roundedRect: CGRect(x: -4, y: -4, width: 8, height: 8), cornerWidth: 1, cornerHeight: 1, transform: &t))
        }
        for it in sel { Self.polygon(Self.corners(it, v).map(Self.crisp), into: boxPath) }
        if sel.count == 1, let it = sel.first, editing != it.id, !it.isLocked, handlesOn {
            for c in Self.corners(it, v) { handle(at: c, angle: it.degrees * Geo.rad) }
        } else if sel.count > 1, let b = Geo.boundsOf(sel), handlesOn {
            let r = CGRect(x: b.minX * v.zoom + v.x, y: b.minY * v.zoom + v.y, width: b.width * v.zoom, height: b.height * v.zoom)
            boxPath.addRect(Self.crisp(r))
            for p in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] { handle(at: p, angle: 0) }
        }
        boxes.path = sel.isEmpty ? nil : boxPath
        handles.path = handlePath.isEmpty ? nil : handlePath
    }

    /// Half-pixel alignment keeps 1 px lines on the pixel grid.
    private static func crisp(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x * 2).rounded() / 2, y: (p.y * 2).rounded() / 2) }
    private static func crisp(_ r: CGRect) -> CGRect { CGRect(x: r.minX.rounded() + 0.5, y: r.minY.rounded() + 0.5, width: r.width.rounded(), height: r.height.rounded()) }

    func setMarquee(_ r: CGRect?, view v: BoardView) {
        guard let r else { marquee.path = nil; return }
        let s = CGRect(x: r.minX * v.zoom + v.x, y: r.minY * v.zoom + v.y, width: r.width * v.zoom, height: r.height * v.zoom)
        marquee.path = CGPath(rect: s.insetBy(dx: 0.5, dy: 0.5), transform: nil)
    }

    func setSnap(_ snap: Geo.Snap?, view v: BoardView) {
        let g = CGMutablePath(), gl = CGMutablePath(), gp = CGMutablePath()
        gapLabels.forEach { $0.removeFromSuperlayer() }
        gapLabels = []
        if let snap {
            for guide in snap.guides {
                let p = (guide.pos * v.zoom + (guide.vertical ? v.x : v.y)).rounded() + 0.5
                let a = guide.from * v.zoom + (guide.vertical ? v.y : v.x), b = guide.to * v.zoom + (guide.vertical ? v.y : v.x)
                if guide.vertical { g.move(to: CGPoint(x: p, y: a)); g.addLine(to: CGPoint(x: p, y: b)) } else { g.move(to: CGPoint(x: a, y: p)); g.addLine(to: CGPoint(x: b, y: p)) }
            }
            for gap in snap.gaps {
                let a = gap.a * v.zoom + (gap.horizontal ? v.x : v.y)
                let b = gap.b * v.zoom + (gap.horizontal ? v.x : v.y)
                let at = (gap.at * v.zoom + (gap.horizontal ? v.y : v.x)).rounded() + 0.5
                let mid = (a + b) / 2
                let label = "\(Int((gap.b - gap.a).rounded()))"
                if gap.horizontal {
                    gl.move(to: CGPoint(x: a, y: at)); gl.addLine(to: CGPoint(x: b, y: at))
                    gl.move(to: CGPoint(x: a, y: at - 4)); gl.addLine(to: CGPoint(x: a, y: at + 4))
                    gl.move(to: CGPoint(x: b, y: at - 4)); gl.addLine(to: CGPoint(x: b, y: at + 4))
                    let r = CGRect(x: mid - 14, y: at + 6, width: 28, height: 16)
                    gp.addRoundedRect(in: r, cornerWidth: 3, cornerHeight: 3)
                    gapLabels.append(Self.label(label, in: r))
                } else {
                    gl.move(to: CGPoint(x: at, y: a)); gl.addLine(to: CGPoint(x: at, y: b))
                    gl.move(to: CGPoint(x: at - 4, y: a)); gl.addLine(to: CGPoint(x: at + 4, y: a))
                    gl.move(to: CGPoint(x: at - 4, y: b)); gl.addLine(to: CGPoint(x: at + 4, y: b))
                    let r = CGRect(x: at + 6, y: mid - 8, width: 28, height: 16)
                    gp.addRoundedRect(in: r, cornerWidth: 3, cornerHeight: 3)
                    gapLabels.append(Self.label(label, in: r))
                }
            }
        }
        guides.path = g.isEmpty ? nil : g
        gapLines.path = gl.isEmpty ? nil : gl
        gapPills.path = gp.isEmpty ? nil : gp
        gapLabels.forEach { addSublayer($0) }
    }

    private static func label(_ s: String, in r: CGRect) -> CATextLayer {
        let t = CATextLayer()
        t.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        t.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        t.string = NSAttributedString(string: s, attributes: [.font: Fonts.jakarta(size: 10, weight: 600), .foregroundColor: CGColor.white])
        t.alignmentMode = .center
        t.frame = CGRect(x: r.minX, y: r.minY + 2, width: r.width, height: r.height - 2)
        return t
    }

    /// "W × H" pinned under the selection's bottom edge and turned with it (like Figma).
    func setSize(_ sel: [CanvasItem]?, view v: BoardView) {
        guard let sel, !sel.isEmpty else { sizeLabel.isHidden = true; return }
        var x: Double, y: Double, deg = 0.0, w: Double, h: Double
        if sel.count == 1, let one = sel.first {
            deg = one.degrees
            var side = 1.0
            if abs(deg) > 90 { deg = deg > 0 ? deg - 180 : deg + 180; side = -1 }
            let t = one.degrees * Geo.rad
            let oy = side * one.h / 2
            x = one.x + one.w / 2 - oy * sin(t)
            y = one.y + one.h / 2 + oy * cos(t)
            w = one.w; h = one.h
        } else {
            let b = Geo.boundsOf(sel)!
            x = b.midX; y = b.maxY; w = b.width; h = b.height
        }
        sizeLabel.text("\(Int(w.rounded())) × \(Int(h.rounded()))", size: 11, padX: 6, padY: 2, radius: 4)
        // rotate(deg) translate(-50%, 8px), from the anchor point.
        let s = sizeLabel.bounds.size
        var t = CATransform3DMakeTranslation(x * v.zoom + v.x, y * v.zoom + v.y, 0)
        t = CATransform3DRotate(t, deg * Geo.rad, 0, 0, 1)
        t = CATransform3DTranslate(t, -s.width / 2, 8, 0)
        sizeLabel.anchorPoint = .zero
        sizeLabel.position = .zero
        sizeLabel.transform = t
        sizeLabel.isHidden = false
    }

    func setAngle(_ deg: Double?, at p: CGPoint) {
        guard let deg else { angleLabel.isHidden = true; return }
        angleLabel.text("\(Int(deg.rounded()))°", size: 11, padX: 7, padY: 3, radius: 6)
        angleLabel.anchorPoint = .zero
        angleLabel.transform = CATransform3DIdentity
        angleLabel.position = CGPoint(x: p.x + 14, y: p.y + 14)
        angleLabel.isHidden = false
    }

    func setDropRing(_ on: Bool) {
        dropRing.path = on ? CGPath(roundedRect: bounds.insetBy(dx: 11, dy: 11), cornerWidth: 15, cornerHeight: 15, transform: nil) : nil
    }
}

/// A small rounded label (size and angle readouts).
final class Pill: StillLayer {
    private let textLayer = CATextLayer()
    private var textColor: CGColor = .white
    override init() {
        super.init()
        textLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        addSublayer(textLayer)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func colors(background: CGColor, text: CGColor) {
        backgroundColor = background
        textColor = text
    }

    func text(_ s: String, size: Double, padX: Double, padY: Double, radius: Double) {
        let font = Fonts.jakarta(size: size, weight: 600, tabular: true)
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: textColor])
        let line = CTLineCreateWithAttributedString(str)
        let width = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        let lineH = ceil(size * 1.4)
        textLayer.string = str
        textLayer.frame = CGRect(x: padX, y: padY, width: width + 1, height: lineH)
        bounds = CGRect(x: 0, y: 0, width: width + 1 + padX * 2, height: lineH + padY * 2)
        cornerRadius = radius
    }
}
