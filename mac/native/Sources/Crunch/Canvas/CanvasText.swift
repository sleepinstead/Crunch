import AppKit

/// Editing a text note in place, with the Mac's own text view (typing, selection, spelling),
/// drawn in the note's font at the current zoom.
final class TextEditor: NSTextView {
    let itemId: String
    let isNew: Bool
    let before: CanvasItem?
    var onEscape: (() -> Void)?

    init(itemId: String, isNew: Bool, before: CanvasItem?) {
        self.itemId = itemId
        self.isNew = isNew
        self.before = before
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        // The canvas sizes the editor to the text; it never grows by itself.
        isHorizontallyResizable = false
        isVerticallyResizable = false
        textContainerInset = .zero
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isContinuousSpellCheckingEnabled = true
        focusRingType = .none
        // macOS 14+ lets views draw outside their bounds; the highlight of a selected line
        // break would run across the canvas. Keep everything inside the note.
        if #available(macOS 14.0, *) { clipsToBounds = true }
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) { fatalError() }

    /// In a note, Return carries a bulleted list on; on an empty bullet it ends the list.
    var isNote = false
    override func insertNewline(_ sender: Any?) {
        let s = string as NSString, sel = selectedRange()
        guard isNote, sel.location <= s.length else { return super.insertNewline(sender) }
        let line = s.lineRange(for: NSRange(location: sel.location, length: 0))
        let text = s.substring(with: line).trimmingCharacters(in: .newlines)
        guard text.hasPrefix(NoteText.bullet) || text == "•" else { return super.insertNewline(sender) }
        if text.trimmingCharacters(in: .whitespaces) == "•" {
            insertText("", replacementRange: NSRange(location: line.location, length: (text as NSString).length))
        } else {
            insertText("\n" + NoteText.bullet, replacementRange: sel)
        }
    }

    // Escape leaves editing but keeps the note selected (Figma).
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

extension Fonts {
    /// The size a note's text takes up at zoom 1 (inline-block, white-space: pre,
    /// line-height 1.25, letter-spacing -0.01em, min-width 0.5em).
    static func measure(_ text: String, size: Double, weight: Double, family: String? = nil) -> CGSize {
        let font = Fonts.text(size: size, weight: weight, family: family)
        let lines = text.components(separatedBy: "\n")
        var width = 0.0
        for l in lines {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: [.font: font, .kern: -0.01 * size]))
            width = max(width, CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        return CGSize(width: max(width, size * 0.5), height: Double(lines.count) * size * 1.25)
    }
}

extension CanvasView: NSTextViewDelegate {
    /// New text box at a world point: the font size shows at the
    /// chosen text size whatever the zoom.
    func createText(at w: CGPoint) {
        guard let store else { return }
        let fontSize = settings.textSizePx / view.zoom
        let it = CanvasItem(id: UUID().uuidString.lowercased(), projectId: store.boardId, kind: "text", assetId: "", text: "", fontSize: fontSize,
                            x: w.x, y: w.y - fontSize * 0.65, w: 2, h: fontSize * 1.3, z: store.maxZ + 1, rotation: 0, src: "", naturalW: 0, naturalH: 0)
        store.newTextId = it.id
        store.show([it.id: it])
        store.select([it.id])
        setTextTool(false)
        beginEditor(it, isNew: true, before: nil)
    }

    func startEdit(_ id: String) {
        guard let store, let it = store.items[id], it.isText, !it.isLine else { return }
        finishEdit()
        store.newTextId = nil
        store.select([id])
        beginEditor(it, isNew: false, before: it)
        // A note is added to; plain text is replaced.
        if it.isBox { editor?.setSelectedRange(NSRange(location: ((it.text ?? "") as NSString).length, length: 0)) } else { editor?.selectAll(nil) }
    }

    private func beginEditor(_ it: CanvasItem, isNew: Bool, before: CanvasItem?) {
        let ed = TextEditor(itemId: it.id, isNew: isNew, before: before)
        ed.delegate = self
        ed.insertionPointColor = NSColor(cgColor: OverlayLayer.Tone.of(dark: dark, accent: settings.accent).accent) ?? .controlAccentColor
        ed.onEscape = { [weak self] in self?.finishEdit() }
        ed.string = it.text ?? ""
        ed.isNote = it.isBox
        editor = ed
        addSubview(ed)
        styleEditor()
        render(settled: true)
        window?.makeFirstResponder(ed)
    }

    /// Font, colour and line height for the note, at the current zoom.
    private func styleEditor() {
        guard let ed = editor, let it = store?.items[ed.itemId] else { return }
        let size = (it.isBox ? NoteText.fit(it, text: ed.string, dark: dark).size : it.fontSize ?? 24) * view.zoom
        let font = (it.isBox ? NoteText.font(it, size: size) : Fonts.text(size: size, weight: it.fontWeight ?? 500, family: it.fontFamily)) as NSFont
        let color = NSColor(cgColor: it.isBox ? NoteText.color(it, dark: dark) : it.color.map { Colors.cg($0) } ?? Colors.cg(dark ? "#EDEDEC" : "#191919")) ?? .labelColor
        let para = NSMutableParagraphStyle()
        if let n = it.note { para.alignment = n.align == "left" ? .left : n.align == "right" ? .right : .center }
        para.minimumLineHeight = size * 1.25
        para.maximumLineHeight = size * 1.25
        // CSS centres the glyphs in the line box; TextKit puts the extra height above them.
        let halfLeading = (size * 1.25 - (font.ascender - font.descender)) / 2
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: -0.01 * size, .paragraphStyle: para, .baselineOffset: halfLeading]
        if it.note?.underline == true { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        // An empty note's caret follows its alignment too.
        ed.defaultParagraphStyle = para
        if it.isBox { ed.insertionPointColor = color }
        ed.typingAttributes = attrs
        ed.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: (ed.string as NSString).length))
        ed.selectedTextAttributes = [.backgroundColor: NSColor(cgColor: OverlayLayer.Tone.of(dark: dark, accent: settings.accent).accent)?.withAlphaComponent(0.25) ?? .selectedTextBackgroundColor]
    }

    private var editorZoom: Double { get { objc_getAssociatedObject(self, &editorZoomKey) as? Double ?? 0 } set { objc_setAssociatedObject(self, &editorZoomKey, newValue, .OBJC_ASSOCIATION_RETAIN) } }

    /// Keep the editor on the note as the view pans and zooms.
    func positionEditor() {
        guard let ed = editor, let it = store?.items[ed.itemId] else { return }
        if it.isBox { positionNoteEditor(ed, it); return }
        if editorZoom != view.zoom { editorZoom = view.zoom; styleEditor() }
        let size = Fonts.measure(ed.string, size: it.fontSize ?? 24, weight: it.fontWeight ?? 500, family: it.fontFamily)
        let w = size.width * view.zoom + 2, h = size.height * view.zoom
        let c = toScreen(CGPoint(x: it.x + it.w / 2, y: it.y + it.h / 2))
        ed.frameCenterRotation = 0
        ed.minSize = NSSize(width: w, height: h)
        ed.maxSize = NSSize(width: w, height: h)
        ed.frame = CGRect(x: c.x - it.w * view.zoom / 2, y: c.y - it.h * view.zoom / 2, width: w, height: h)
        if it.degrees != 0 { ed.frameCenterRotation = -it.degrees }
    }

    /// A note's editor covers the note: its text wraps inside and starts where the note puts it.
    private func positionNoteEditor(_ ed: TextEditor, _ it: CanvasItem) {
        let f = NoteText.fit(it, text: ed.string), z = view.zoom
        // Restyled when the text's size on screen changes (zooming, or shrinking to fit).
        let shown = f.size * z
        if editorZoom != shown { editorZoom = shown; styleEditor() }
        let c = toScreen(CGPoint(x: it.x + it.w / 2, y: it.y + it.h / 2))
        let box = NSSize(width: it.w * z, height: it.h * z)
        ed.frameCenterRotation = 0
        ed.minSize = box
        ed.maxSize = box
        let area = NoteText.area(it)
        ed.textContainer?.size = NSSize(width: max(1, area.width * z), height: .greatestFiniteMagnitude)
        // A text view rounds its inset down: the fraction moves the view, so the text doesn't jump.
        let left = area.minX * z, top = NoteText.top(it, height: f.height) * z
        ed.textContainerInset = NSSize(width: left.rounded(.down), height: top.rounded(.down))
        ed.frame = CGRect(x: c.x - box.width / 2 + left - left.rounded(.down), y: c.y - box.height / 2 + top - top.rounded(.down), width: box.width, height: box.height)
        if it.degrees != 0 { ed.frameCenterRotation = -it.degrees }
    }

    /// Text boxes grow with their content; the stored size follows (saved with the text).
    func textDidChange(_ notification: Notification) {
        guard let ed = editor, let store, var it = store.items[ed.itemId] else { return }
        if it.isBox {
            it.text = ed.string
            store.show([it.id: it])
            positionEditor()
            return
        }
        let size = Fonts.measure(ed.string, size: it.fontSize ?? 24, weight: it.fontWeight ?? 500, family: it.fontFamily)
        it.w = size.width
        it.h = size.height
        it.text = ed.string
        store.show([it.id: it])
        positionEditor()
    }

    /// Stop editing: save the text (one undo step), or remove the note if it is empty.
    func finishEdit() {
        guard let ed = editor, let store else { return }
        editor = nil
        editorZoom = 0
        let raw = ed.string
        ed.removeFromSuperview()
        host?.canvasEndedEditing()
        let id = ed.itemId
        defer { render(settled: true) }
        guard var it = store.items[id] else { return }
        if it.isBox {
            // A note or shape keeps its size, and stays when it is empty.
            guard let before = ed.before, before.text != raw else { return }
            it.text = raw
            store.commit(before: [id: before], after: [id: it])
            return
        }
        var text = raw
        if text.hasSuffix("\n") { text.removeLast() }
        let isNew = store.newTextId == id
        store.newTextId = nil
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if isNew {
                store.show([id: nil])
                store.select([])
            } else if let before = ed.before {
                store.commit(before: [id: before], after: [id: nil])
                store.select([])
            }
            return
        }
        if !isNew, let before = ed.before, before.text == text {
            if before.w != it.w || before.h != it.h { store.show([id: before]) }
            return
        }
        let size = Fonts.measure(text, size: it.fontSize ?? 24, weight: it.fontWeight ?? 500, family: it.fontFamily)
        it.text = text
        it.w = size.width
        it.h = size.height
        store.commit(before: [id: isNew ? nil : ed.before], after: [id: it])
    }

    /// After a resize, fit text boxes to the size their text actually takes (no undo step).
    func remeasureText(_ ids: [String]) {
        guard let store else { return }
        var change: Change = [:]
        for id in ids {
            guard var it = store.items[id], it.isText, !it.isBox else { continue }
            let size = Fonts.measure(it.text ?? "", size: it.fontSize ?? 24, weight: it.fontWeight ?? 500, family: it.fontFamily)
            if abs(size.width - it.w) > 0.5 || abs(size.height - it.h) > 0.5 {
                it.w = size.width
                it.h = size.height
                change[id] = it
            }
        }
        if !change.isEmpty { store.apply(change) }
    }

    func setTextTool(_ on: Bool) {
        textTool = on
        host?.canvasTextTool(on)
        if let p = pointer { updateHover(at: p) } else { setCursor(on ? "text" : "") }
    }
}

private var editorZoomKey = 0
