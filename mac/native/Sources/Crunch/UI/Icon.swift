import SwiftUI

/// An interface icon: one of Apple's SF Symbols, chosen by the name the interface uses (the Lucide
/// names from the web version, kept as the icons' ids), or by "sf:" and a symbol's own name
/// ("sf:note.text"). On a Mac without that symbol it falls back to the Lucide drawing.
struct Icon: View {
    let name: String
    var size: CGFloat = 16

    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        if let symbol = Self.symbol(for: name) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.86, weight: .regular))
                .imageScale(.medium)
                .frame(width: size, height: size)
        } else {
            IconShape(name: name)
                .stroke(style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
        }
    }

    /// The SF Symbol for an icon, when this Mac has it.
    static func symbol(for name: String) -> String? {
        let s = name.hasPrefix("sf:") ? String(name.dropFirst(3)) : symbols[name]
        guard let s else { return nil }
        if let known = present[s] { return known ? s : nil }
        let ok = NSImage(systemSymbolName: s, accessibilityDescription: nil) != nil
        present[s] = ok
        return ok ? s : nil
    }
    /// Which symbols this Mac has (asked once each, on the main thread where icons are drawn).
    private static var present: [String: Bool] = [:]

    /// Each interface icon's SF Symbol.
    static let symbols: [String: String] = [
        "Ellipsis": "ellipsis",
        "Corners": "square.dashed",
        "CornerTL": "arrow.up.left",
        "CornerTR": "arrow.up.right",
        "CornerBR": "arrow.down.right",
        "CornerBL": "arrow.down.left",
        "Shadow": "square.filled.on.square",
        "House": "house",
        "Lines": "line.3.horizontal",
        "X": "xmark",
        "ArrowDownToLine": "arrow.down.to.line",
        "ArrowUpToLine": "arrow.up.to.line",
        "ClipboardPaste": "doc.on.clipboard",
        "Copy": "doc.on.doc",
        "CopyPlus": "plus.square.on.square",
        "ExternalLink": "arrow.up.right.square",
        "Image": "photo",
        "Link2": "link",
        "Maximize": "arrow.up.left.and.arrow.down.right",
        "RotateCcw": "arrow.counterclockwise",
        "RotateCw": "arrow.clockwise",
        "MousePointer2": "cursorarrow",
        "Trash2": "trash",
        "Group": "rectangle.3.group",
        "Ungroup": "rectangle.dashed",
        "Upload": "square.and.arrow.up",
        "Pipette": "eyedropper",
        "ChevronLeft": "chevron.left",
        "ChevronRight": "chevron.right",
        "ChevronDown": "chevron.down",
        "Check": "checkmark",
        "Grid3x3": "square.grid.3x3",
        "Grip": "line.3.horizontal",
        "Keyboard": "keyboard",
        "Settings": "gearshape",
        "Bold": "bold",
        "Italic": "italic",
        "Underline": "underline",
        "LayoutGrid": "square.grid.2x2",
        "ArrowUp": "arrow.up",
        "ArrowDown": "arrow.down",
        "List": "list.bullet",
        "AlignLeft": "text.alignleft",
        "AlignCenter": "text.aligncenter",
        "AlignRight": "text.alignright",
        "FoldVertical": "align.vertical.center",
        "Archive": "archivebox",
        "Minus": "minus",
        "Pencil": "pencil",
        "Plus": "plus",
        "Search": "magnifyingglass",
        "Square": "square",
        "ArrowRight": "arrow.right",
        "AlignCenterHorizontal": "align.vertical.center",
        "AlignCenterVertical": "align.horizontal.center",
        "AlignEndHorizontal": "align.vertical.bottom",
        "AlignEndVertical": "align.horizontal.right",
        "AlignHorizontalDistributeCenter": "distribute.horizontal.center",
        "AlignStartHorizontal": "align.vertical.top",
        "AlignStartVertical": "align.horizontal.left",
        "AlignVerticalDistributeCenter": "distribute.vertical.center",
        "BringToFront": "square.3.layers.3d.top.filled",
        "Eye": "eye",
        "EyeOff": "eye.slash",
        "Frame": "rectangle.3.group",
        "Layers": "square.3.layers.3d",
        "Lock": "lock",
        "LockOpen": "lock.open",
        "PanelLeft": "sidebar.left",
        "PanelLeftClose": "sidebar.left",
        "SendToBack": "square.3.layers.3d.bottom.filled",
        "SlidersHorizontal": "slider.horizontal.3",
        "Focus": "scope",
        "Blend": "circle.lefthalf.filled",
        "ImageOff": "photo.badge.exclamationmark",
        "Download": "square.and.arrow.down",
        "RefreshCw": "arrow.clockwise",
        "FolderOpen": "folder",
        "Info": "info.circle"
    ]
}

struct IconShape: Shape {
    let name: String
    private static var cache: [String: CGPath] = [:]

    func path(in rect: CGRect) -> Path {
        let base = Self.cache[name] ?? {
            let p = Self.build(name)
            Self.cache[name] = p
            return p
        }()
        var t = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 24, y: rect.height / 24)
        return Path(base.copy(using: &t) ?? base)
    }

    static func build(_ name: String) -> CGPath {
        let p = CGMutablePath()
        for (kind, a) in LucideData.icons[name] ?? [] {
            func n(_ k: String, _ d: Double = 0) -> Double { a[k].flatMap(Double.init) ?? d }
            switch kind {
            case "path": SVGPath.add(a["d"] ?? "", to: p)
            case "line":
                p.move(to: CGPoint(x: n("x1"), y: n("y1")))
                p.addLine(to: CGPoint(x: n("x2"), y: n("y2")))
            case "circle":
                let r = n("r")
                p.addEllipse(in: CGRect(x: n("cx") - r, y: n("cy") - r, width: r * 2, height: r * 2))
            case "rect":
                let r = CGRect(x: n("x"), y: n("y"), width: n("width"), height: n("height"))
                let rx = n("rx", n("ry")), ry = n("ry", rx)
                if rx > 0 { p.addRoundedRect(in: r, cornerWidth: min(rx, r.width / 2), cornerHeight: min(ry, r.height / 2)) } else { p.addRect(r) }
            default: break
            }
        }
        return p
    }
}

/// A small SVG path-data parser (all commands, arcs included).
enum SVGPath {
    static func add(_ d: String, to path: CGMutablePath) {
        var tokens: [String] = []
        var cur = ""
        func flush() { if !cur.isEmpty { tokens.append(cur); cur = "" } }
        let chars = Array(d)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isLetter && c != "e" && c != "E" { flush(); tokens.append(String(c)) }
            else if c == "," || c == " " || c == "\n" || c == "\t" { flush() }
            else if c == "-" && !cur.isEmpty && !(cur.last == "e" || cur.last == "E") { flush(); cur.append(c) }
            else if c == "." && cur.contains(".") && !(cur.contains("e") || cur.contains("E")) { flush(); cur.append(c) }
            else { cur.append(c) }
            i += 1
        }
        flush()

        var idx = 0
        var cmd: Character = "M"
        var p = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint?
        var lastQuad: CGPoint?
        func num() -> Double { defer { idx += 1 }; return Double(tokens[idx]) ?? 0 }
        func hasNum() -> Bool { idx < tokens.count && Double(tokens[idx]) != nil }
        // Arc flags may be written together ("a2 2 0 0 0 2 2" or "a2 2 0 002 2").
        func flag() -> Double {
            let t = tokens[idx]
            if t.count > 1, let f = t.first, f == "0" || f == "1" {
                tokens[idx] = String(t.dropFirst())
                return f == "1" ? 1 : 0
            }
            return num()
        }
        while idx < tokens.count {
            if let c = tokens[idx].first, tokens[idx].count == 1, c.isLetter { cmd = c; idx += 1 }
            let rel = cmd.isLowercase
            let base = rel ? p : .zero
            switch cmd.uppercased().first! {
            case "M":
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.move(to: p); start = p
                cmd = rel ? "l" : "L"
                lastCtrl = nil; lastQuad = nil
            case "L":
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.addLine(to: p); lastCtrl = nil; lastQuad = nil
            case "H":
                p = CGPoint(x: (rel ? p.x : 0) + num(), y: p.y)
                path.addLine(to: p); lastCtrl = nil; lastQuad = nil
            case "V":
                p = CGPoint(x: p.x, y: (rel ? p.y : 0) + num())
                path.addLine(to: p); lastCtrl = nil; lastQuad = nil
            case "C":
                let c1 = CGPoint(x: base.x + num(), y: base.y + num())
                let c2 = CGPoint(x: base.x + num(), y: base.y + num())
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.addCurve(to: p, control1: c1, control2: c2); lastCtrl = c2; lastQuad = nil
            case "S":
                let c1 = lastCtrl.map { CGPoint(x: 2 * p.x - $0.x, y: 2 * p.y - $0.y) } ?? p
                let c2 = CGPoint(x: base.x + num(), y: base.y + num())
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.addCurve(to: p, control1: c1, control2: c2); lastCtrl = c2; lastQuad = nil
            case "Q":
                let c = CGPoint(x: base.x + num(), y: base.y + num())
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.addQuadCurve(to: p, control: c); lastQuad = c; lastCtrl = nil
            case "T":
                let c = lastQuad.map { CGPoint(x: 2 * p.x - $0.x, y: 2 * p.y - $0.y) } ?? p
                p = CGPoint(x: base.x + num(), y: base.y + num())
                path.addQuadCurve(to: p, control: c); lastQuad = c; lastCtrl = nil
            case "A":
                let rx = num(), ry = num(), rot = num()
                let large = flag(), sweep = flag()
                let to = CGPoint(x: base.x + num(), y: base.y + num())
                arc(path, from: p, to: to, rx: rx, ry: ry, rotation: rot, large: large != 0, sweep: sweep != 0)
                p = to; lastCtrl = nil; lastQuad = nil
            case "Z":
                path.closeSubpath(); p = start; lastCtrl = nil; lastQuad = nil
            default:
                idx += 1
            }
            if cmd.uppercased() != "Z", !hasNum(), idx < tokens.count, Double(tokens[idx]) == nil, tokens[idx].count != 1 { idx += 1 }
        }
    }

    /// SVG elliptical arc (endpoint form) as cubic Béziers.
    private static func arc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rx0: Double, ry ry0: Double, rotation: Double, large: Bool, sweep: Bool) {
        if p0 == p1 { return }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let l = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if l > 1 { rx *= sqrt(l); ry *= sqrt(l) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p0.x + p1.x) / 2
        let cy = sinP * cx1 + cosP * cy1 + (p0.y + p1.y) / 2
        func ang(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let t1 = ang(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dt = ang((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let segs = Int(ceil(abs(dt) / (.pi / 2)))
        let step = dt / Double(segs)
        var t = t1
        for _ in 0..<segs {
            let a = 4.0 / 3 * tan(step / 4)
            let c0 = cos(t), s0 = sin(t), c1 = cos(t + step), s1 = sin(t + step)
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: cx + rx * x * cosP - ry * y * sinP, y: cy + rx * x * sinP + ry * y * cosP)
            }
            path.addCurve(to: pt(c1, s1), control1: pt(c0 - a * s0, s0 + a * c0), control2: pt(c1 + a * s1, s1 - a * c1))
            t += step
        }
    }
}
