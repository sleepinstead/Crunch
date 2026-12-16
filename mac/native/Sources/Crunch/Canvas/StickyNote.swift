import AppKit
import CoreText
import QuartzCore

// Sticky notes, after Freeform's: a 200 pt square of coloured paper whose bottom corners lift off
// the board. A note is a text layer with a `note` style: its box is its own size (not its text's),
// its text wraps inside, and shrinks when there is too much of it.

struct NoteStyle: Codable, Equatable {
    var color = "yellow"
    var align = "center"     // left | center | right
    var valign = "middle"    // top | middle | bottom
    var italic = false
    var underline = false

    /// Freeform's seven colours.
    static let colors: [(id: String, name: String, hex: String)] = [
        ("purple", "Purple", "#DC85F8"), ("red", "Red", "#ED756D"), ("orange", "Orange", "#F3B34A"), ("yellow", "Yellow", "#FAE27E"),
        ("green", "Green", "#97DD97"), ("blue", "Blue", "#83D8FE"), ("gray", "Gray", "#CFCFCF"),
    ]
    static func hex(_ id: String) -> String { colors.first { $0.id == id }?.hex ?? "#FAE27E" }
    var hex: String { Self.hex(color) }

    /// The colour the next note gets: the last one chosen.
    static var next: String {
        get { UserDefaults.standard.string(forKey: "crunch.note.color").flatMap { c in colors.contains { $0.id == c } ? c : nil } ?? "yellow" }
        set { UserDefaults.standard.set(newValue, forKey: "crunch.note.color") }
    }

    static let side = 200.0
    static let minSide = 48.0
    static let fontSize = 18.0
    static let sizes: [Double] = [10, 12, 14, 18, 24, 30, 36, 48, 64, 96]
}

/// A note's text, wrapped and sized to fit its box.
enum NoteText {
    /// Between the paper's edge and the text.
    static let inset = 12.0
    private static let smallest = 5.0

    static func font(_ it: CanvasItem, size: Double) -> CTFont {
        let f = Fonts.text(size: size, weight: it.fontWeight ?? 500, family: it.fontFamily)
        guard it.note?.italic == true else { return f }
        // The bundled fonts have no italics: slant them.
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(f, size, &slant, nil)
    }

    /// A shape's text is white on a dark fill (or, with no fill, on a dark canvas), unless it has a
    /// colour of its own.
    static func color(_ it: CanvasItem, dark: Bool = false) -> CGColor {
        if let c = it.color { return Colors.cg(c) }
        if let s = it.shape {
            if let f = s.fill { return Colors.cg(Colors.isDark(f) ? "#FFFFFF" : "#191919") }
            return Colors.cg(dark ? "#EDEDEC" : "#191919")
        }
        return Colors.cg("#191919")
    }

    /// Where the text goes in the box (item coordinates, y down): inside a note's margin, or the part
    /// of a shape's outline text fits in.
    static func area(_ it: CanvasItem) -> CGRect {
        if let s = it.shape { return s.kind.textArea(CGSize(width: it.w, height: it.h), stroke: s.width) }
        return CGRect(x: inset, y: inset, width: max(1, it.w - inset * 2), height: max(1, it.h - inset * 2))
    }

    static func attributes(_ it: CanvasItem, size: Double, dark: Bool = false) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font(it, size: size), .kern: -0.01 * size, .foregroundColor: color(it, dark: dark)]
        if it.note?.underline == true { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    private static func wrap(_ text: String, width: Double, _ attrs: [NSAttributedString.Key: Any]) -> [CTLine] {
        var out: [CTLine] = []
        for para in text.components(separatedBy: "\n") {
            let s = NSAttributedString(string: para, attributes: attrs)
            let setter = CTTypesetterCreateWithAttributedString(s)
            var at = 0
            repeat {
                let n = max(1, CTTypesetterSuggestLineBreak(setter, at, width))
                out.append(CTTypesetterCreateLine(setter, CFRange(location: at, length: min(n, s.length - at))))
                at += n
            } while at < s.length
        }
        return out
    }

    struct Fitted { let size: Double; let lines: [CTLine]; var height: Double { Double(lines.count) * size * 1.25 } }

    /// The text at its own size, or the largest smaller one whose lines fit the note without
    /// breaking a word.
    static func fit(_ it: CanvasItem, text: String, dark: Bool = false) -> Fitted {
        let box = area(it)
        let w = max(1, box.width), h = max(1, box.height)
        let words = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        func fits(_ size: Double) -> Fitted? {
            let a = attributes(it, size: size, dark: dark)
            for word in words where Double(word.utf16.count) * size > w {
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: a))
                if CTLineGetTypographicBounds(l, nil, nil, nil) > w { return nil }
            }
            let f = Fitted(size: size, lines: wrap(text, width: w, a))
            return f.height <= h + 0.5 ? f : nil
        }
        let full = it.fontSize ?? NoteStyle.fontSize
        if let f = fits(full) { return f }
        var lo = min(smallest, full), hi = full
        var best: Fitted?
        while hi - lo > 0.25 {
            let mid = (lo + hi) / 2
            if let f = fits(mid) { best = f; lo = mid } else { hi = mid }
        }
        return best ?? Fitted(size: lo, lines: wrap(text, width: w, attributes(it, size: lo, dark: dark)))
    }

    /// Where the text starts, from the note's top.
    static func top(_ it: CanvasItem, height: Double) -> Double {
        let box = area(it)
        let room = box.height - height
        switch it.note?.valign {
        case "top": return box.minY
        case "bottom": return box.minY + max(0, room)
        default: return box.minY + max(0, room / 2)
        }
    }

    // MARK: Bullets (in the text itself)

    static let bullet = "• "
    static func isList(_ text: String) -> Bool {
        let lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return !lines.isEmpty && lines.allSatisfy { $0.hasPrefix(bullet) || $0 == "•" }
    }
    static func setList(_ text: String, _ on: Bool) -> String {
        if text.isEmpty { return on ? bullet : "" }
        return text.components(separatedBy: "\n").map { l in
            if on { return l.hasPrefix(bullet) || l.trimmingCharacters(in: .whitespaces).isEmpty ? l : bullet + l }
            return l.hasPrefix(bullet) ? String(l.dropFirst(bullet.count)) : l == "•" ? "" : l
        }.joined(separator: "\n")
    }
}

/// A note on the board: its paper, the lifted shadow under it and its text.
final class NoteItemLayer: ItemLayer {
    /// Under the bottom edge: the corners cast a longer shadow than the middle.
    private let curl = StillLayer()
    private let paper = StillLayer()
    private let ink = Ink()
    private var drawnScale: CGFloat = 0

    private final class Ink: StillLayer {
        weak var owner: NoteItemLayer?
        override func draw(in ctx: CGContext) { owner?.drawText(in: ctx) }
    }

    override init(item: CanvasItem) {
        super.init(item: item)
        // A faint shadow all round.
        shadowColor = .black
        shadowOpacity = 0.14
        shadowRadius = 3
        shadowOffset = .zero
        curl.shadowColor = .black
        curl.shadowOpacity = 0.28
        curl.shadowRadius = 2.5
        curl.shadowOffset = .zero
        ink.owner = self
        ink.isOpaque = false
        ink.needsDisplayOnBoundsChange = true
        ink.masksToBounds = true
        addSublayer(curl)
        addSublayer(paper)
        addSublayer(ink)
        update(item)
        ink.setNeedsDisplay()
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        let old = item
        super.update(new)
        paper.backgroundColor = Colors.cg(new.note?.hex ?? NoteStyle.hex("yellow"))
        for l in [curl, paper, ink] { l.frame = bounds }
        shadowPath = CGPath(rect: bounds, transform: nil)
        let w = bounds.width, h = bounds.height
        let drop = min(7, h * 0.1), side = min(2, w * 0.02)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: side, y: h / 2))
        p.addLine(to: CGPoint(x: w - side, y: h / 2))
        p.addLine(to: CGPoint(x: w - side, y: h + drop))
        p.addQuadCurve(to: CGPoint(x: side, y: h + drop), control: CGPoint(x: w / 2, y: h - drop))
        p.closeSubpath()
        curl.shadowPath = p
        if new.text != old.text || new.fontSize != old.fontSize || new.fontWeight != old.fontWeight || new.fontFamily != old.fontFamily
            || new.color != old.color || new.note != old.note || new.w != old.w || new.h != old.h { ink.setNeedsDisplay() }
    }

    /// While its text is being edited the editor draws it; the paper stays.
    var editing = false { didSet { ink.isHidden = editing } }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        let ideal = screenScale * max(1, pow(2, ceil(log2(max(zoom, 0.01)))))
        let cap = 4096 / max(1, max(item.w, item.h))
        let scale = CGFloat(min(ideal, max(screenScale, cap)))
        if scale != drawnScale, settled || scale > drawnScale {
            drawnScale = scale
            ink.contentsScale = scale
            ink.setNeedsDisplay()
        }
    }

    private func drawText(in ctx: CGContext) {
        ctx.saveGState()
        if !ink.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: item.h)
            ctx.scaleBy(x: 1, y: -1)
        }
        Self.draw(item, in: ctx)
        ctx.restoreGState()
    }

    /// The note's text from its top left corner, y down.
    static func draw(_ item: CanvasItem, in ctx: CGContext, dark: Bool = false) {
        guard let text = item.text, !text.isEmpty else { return }
        let f = NoteText.fit(item, text: text, dark: dark)
        let font = NoteText.font(item, size: f.size)
        let lineHeight = f.size * 1.25
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let halfLeading = (lineHeight - (ascent + descent)) / 2
        let box = NoteText.area(item)
        let top = NoteText.top(item, height: f.height), room = box.width
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, line) in f.lines.enumerated() {
            let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            let x: Double
            switch item.note?.align {
            case "left": x = box.minX
            case "right": x = box.minX + room - width
            default: x = box.minX + (room - width) / 2
            }
            ctx.textPosition = CGPoint(x: x, y: top + Double(i) * lineHeight + halfLeading + ascent)
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }

    /// A new note: it settles onto the board.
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
    /// A new note in the middle of the view, ready to type in.
    func createNote(at point: CGPoint? = nil) {
        guard let store, store.loaded else { return }
        finishEdit()
        if textTool { setTextTool(false) }
        let side = NoteStyle.side
        let c = point ?? toWorld(CGPoint(x: bounds.midX, y: (bounds.height - Self.dockSpace) / 2))
        var x = c.x - side / 2, y = c.y - side / 2
        // Not exactly on top of another one.
        while store.sorted.contains(where: { $0.isNote && abs($0.x - x) < 1 && abs($0.y - y) < 1 }) { x += 24; y += 24 }
        var style = NoteStyle()
        style.color = NoteStyle.next
        let it = CanvasItem(id: UUID().uuidString.lowercased(), projectId: store.boardId, kind: "text", assetId: "", text: "", fontSize: NoteStyle.fontSize,
                            note: style, x: x, y: y, w: side, h: side, z: store.maxZ + 1, rotation: 0, src: "", naturalW: 0, naturalH: 0)
        store.newTextId = nil
        store.commit(before: [it.id: nil], after: [it.id: it])
        store.select([it.id])
        render(settled: true)
        if !settings.reduceMotion, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { (live[it.id] as? NoteItemLayer)?.appear() }
        startEdit(it.id)
    }

    /// Change the selected notes from their bar: color, align, valign, italic, underline, bold,
    /// size or list. One undo step; a note being edited stays so.
    func styleNotes(_ f: [String: Any]) {
        guard let store else { return }
        let typing = editor.flatMap { e in store.items[e.itemId]?.isBox == true ? (e.itemId, e.selectedRange()) : nil }
        if editor != nil { finishEdit() }
        let ids = store.selection.filter { store.items[$0]?.isBox == true && store.items[$0]?.isLocked == false }
        if let c = f["color"] as? String { NoteStyle.next = c }
        if let c = f["fill"] as? String { ShapeStyle.nextFill = c }
        if let c = f["stroke"] as? String { ShapeStyle.nextStroke = c }
        store.patch(Array(ids)) { old in
            var it = old
            if it.isNote, let c = f["color"] as? String { it.note?.color = c }
            if var s = it.shape {
                // A shape's fill (null: none), outline colour and width.
                if !s.isLine, f.keys.contains("fill") { s.fill = f["fill"] as? String }
                if let c = f["stroke"] as? String {
                    s.stroke = c
                    if s.width == 0 { s.width = 3 }
                }
                if let w = f["width"] as? Double { s.width = s.isLine ? max(0.5, w) : max(0, w) }
                it.shape = s
                // A shape's text keeps the style the bar shows (left, top…) in `note`.
                if it.note == nil { it.note = NoteStyle() }
            }
            if let a = f["align"] as? String, it.note != nil { it.note?.align = a }
            if let a = f["valign"] as? String { it.note?.valign = a }
            if let b = f["italic"] as? Bool { it.note?.italic = b }
            if let b = f["underline"] as? Bool { it.note?.underline = b }
            if let b = f["bold"] as? Bool { it.fontWeight = b ? 700 : 500 }
            if let s = f["size"] as? Double { it.fontSize = s }
            if let l = f["list"] as? Bool { it.text = NoteText.setList(it.text ?? "", l) }
            return it
        }
        if let (id, range) = typing, store.items[id] != nil {
            startEdit(id)
            let n = (editor?.string as NSString?)?.length ?? 0
            if f["list"] == nil { editor?.setSelectedRange(NSRange(location: min(range.location, n), length: min(range.length, max(0, n - range.location)))) }
        }
    }
}
