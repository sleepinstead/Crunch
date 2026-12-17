import AppKit
import QuartzCore

/// The native canvas: draws the board with Core Animation (one GPU layer per image, only those on
/// screen) and does everything on it with the Mac's own mouse, trackpad and text events: pan,
/// zoom, select, move, resize, rotate, marquee, snapping and text editing.
///
/// The interface (dock, panels, menus, dialogs) sits on top (UI/). The app model gives the canvas
/// the open board, settings and commands; the canvas reports back through `CanvasHost`.
@MainActor
protocol CanvasHost: AnyObject {
    /// Layers changed (batched; never mid-gesture).
    func canvasItemsChanged()
    func canvasSelectionChanged()
    func canvasGroupsChanged()
    func canvasLoaded()
    func canvasView(_ view: BoardView, settled: Bool)
    func canvasInteracting(_ on: Bool)
    func canvasTextTool(_ on: Bool)
    func canvasPending(_ count: Int)
    func canvasToast(_ text: String, error: Bool)
    /// A press on the canvas: menus and popovers close.
    func canvasPressed()
    /// A right-click: the interface shows its menu.
    func canvasMenu(at point: CGPoint, world: CGPoint, kind: String)
    /// Text editing ended: the window's keyboard goes back to the interface.
    func canvasEndedEditing()
    /// Whether a drag carries something the canvas can add (files, images, links).
    func canvasAccepts(_ pb: NSPasteboard) -> Bool
    /// Add what was dropped at a point in this view.
    func canvasDrop(_ pb: NSPasteboard, at point: CGPoint) -> Bool
}

final class CanvasView: NSView {
    weak var host: CanvasHost?

    private(set) var board: Board?
    private(set) var settings = CanvasSettings()
    private(set) var store: CanvasStore?
    private(set) var view = BoardView(x: 0, y: 0, zoom: 1)

    private let backgroundLayer = CALayer()
    private let pattern = PatternLayer()
    let world = StillLayer()
    let overlay = OverlayLayer()
    var live: [String: ItemLayer] = [:]
    private var placeholders: [String: [CALayer]] = [:]

    private var saveTimer: Timer?
    private var settleTimer: Timer?
    private var animation: Timer?
    private var smartBack: (from: BoardView, to: BoardView)?

    var gesture: Gesture?
    var spaceDown = false
    var textTool = false
    var hoverId: String? { didSet { if hoverId != oldValue { playHoveredVideo() } } }

    /// A video plays (muted, looped) while the pointer is over it and it's big enough to see.
    func playHoveredVideo() {
        let id = hoverId.flatMap { store?.items[$0]?.isVideo == true ? $0 : nil }
        for (k, l) in live { if k != id, let v = l as? VideoItemLayer, v.playing { v.stop() } }
        guard let id, let it = store?.items[id], let v = live[id] as? VideoItemLayer else { return }
        if min(it.w, it.h) * view.zoom >= 60 { v.play() }
    }
    var pointer: CGPoint?
    var editor: TextEditor?
    private var cursor = ""
    private(set) var interacting = false
    private var dragOver = false

    static let dockSpace = 88.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        backgroundLayer.actions = ["bounds": NSNull(), "position": NSNull()]
        backgroundLayer.backgroundColor = Colors.cg("#FFFFFF")
        layer?.addSublayer(backgroundLayer)
        layer?.addSublayer(pattern)
        world.anchorPoint = .zero
        world.position = .zero
        layer?.addSublayer(world)
        overlay.anchorPoint = .zero
        layer?.addSublayer(overlay)
        registerForDraggedTypes(Ingest.dropTypes)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var screenScale: Double { Double(window?.backingScaleFactor ?? 2) }
    var dark: Bool { board.map { Colors.isDark($0.bgColor) } ?? false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundLayer.frame = bounds
        pattern.frame = bounds
        overlay.frame = bounds
        CATransaction.commit()
        render(settled: true)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        for layer in [backgroundLayer, pattern, world, overlay] { layer.contentsScale = s }
        render(settled: true)
    }

    // MARK: Board

    /// The interface opened a board or changed its look or the settings.
    func show(board new: Board, settings newSettings: CanvasSettings) {
        let switched = new.id != board?.id
        let looks = switched || new.bgColor != board?.bgColor || new.pattern != board?.pattern || new.density != board?.density || new.strength != board?.strength
        let settingsChanged = newSettings != settings
        let recolored = newSettings.accent != settings.accent
        if switched {
            finishEdit()
            flushView()
            Saver.shared.flush()
        }
        board = new
        settings = newSettings
        if looks {
            CATransaction.begin()
            CATransaction.setAnimationDuration(switched ? 0 : 0.25)
            backgroundLayer.backgroundColor = Colors.cg(new.bgColor)
            CATransaction.commit()
            pattern.configure(new)
        }
        if looks || recolored { overlay.setTone(dark: dark, accent: newSettings.accent) }
        if switched {
            animation?.invalidate()
            smartBack = nil
            gesture = nil
            textTool = false
            hoverId = nil
            for l in live.values { l.removeFromSuperlayer() }
            live = [:]
            for ls in placeholders.values { ls.forEach { $0.removeFromSuperlayer() } }
            placeholders = [:]
            view = new.view
            // A board saved outside the zoom range opens at its limit, on the same spot.
            let z = BoardView.clamp(view.zoom)
            if z != view.zoom {
                let w = Double(bounds.width) / 2, h = Double(bounds.height) / 2, k = z / view.zoom
                view = BoardView(x: w - (w - view.x) * k, y: h - (h - view.y) * k, zoom: z)
            }
            host?.canvasView(view, settled: false)
            open(board: new.id)
        } else if looks || settingsChanged {
            for l in live.values { l.appearance(radius: settings.imageRadius, shadow: settings.imageShadow, dark: dark) }
        }
        render(settled: true)
    }

    private func open(board id: String) {
        loadedSent = false
        let store = CanvasStore(boardId: id)
        self.store = store
        store.onItems = { [weak self] change, reset in self?.itemsChanged(change, reset: reset) }
        store.onSelection = { [weak self] sel in self?.selectionChanged(sel) }
        store.onGroups = { [weak self] groups in self?.sendGroups(groups) }
        store.onToast = { [weak self] text, error in self?.toast(text, error: error) }
        store.load { [weak self] in
            guard let self, self.store === store else { return }
            // Text boxes fit their text in the font as drawn now (a font that changed between
            // versions, or text saved before its font was measured).
            self.remeasureText(store.sorted.filter(\.isText).map(\.id))
            // A new board: put the content (or the world origin) in the middle of the screen.
            if self.view.x == 0, self.view.y == 0, self.view.zoom == 1 {
                let w = Double(self.bounds.width), h = Double(self.bounds.height)
                if let b = Geo.boundsOf(store.sorted) {
                    let z = BoardView.clamp(min((w - 128) / b.width, (h - 128 - Self.dockSpace) / b.height, 1))
                    self.setView(BoardView(x: w / 2 - b.midX * z, y: (h - Self.dockSpace) / 2 - b.midY * z, zoom: z), settled: true)
                }
                else { self.setView(BoardView(x: w / 2, y: (h - Self.dockSpace) / 2, zoom: 1), settled: true) }
            }
        }
    }

    /// Fetch the board's layers again (after they changed elsewhere, e.g. restored from Recently deleted).
    func reload() {
        store?.forgetHistory()
        store?.resync()
    }

    var items: [CanvasItem] { store?.sorted ?? [] }

    // MARK: State → layers and the interface

    private func itemsChanged(_ change: Change, reset: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reset {
            for (id, l) in live where store?.items[id] == nil { l.removeFromSuperlayer(); live[id] = nil }
            for (id, l) in live { if let it = store?.items[id] { l.update(it) } }
        } else {
            for (id, it) in change {
                guard let l = live[id] else { continue }
                if let it, it.kind == l.item.kind { l.update(it) } else { l.removeFromSuperlayer(); live[id] = nil }
            }
        }
        cull(settled: gesture == nil)
        drawOverlay()
        CATransaction.commit()
        itemsDirty = true
        scheduleSync()
    }

    private var syncTimer: Timer?
    private var itemsDirty = false
    private var selectionDirty = false
    private var loadedSent = false

    /// The interface hears about layer and selection changes at most ten times a second, and not
    /// while a gesture runs (once when it ends): the sidebar never slows a drag down.
    func scheduleSync() {
        guard syncTimer == nil else { return }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.syncTimer = nil
                if self.gesture != nil { self.scheduleSync(); return }
                if self.itemsDirty { self.itemsDirty = false; self.host?.canvasItemsChanged() }
                if self.selectionDirty { self.selectionDirty = false; self.host?.canvasSelectionChanged() }
                if self.store?.loaded == true, !self.loadedSent { self.loadedSent = true; self.host?.canvasLoaded() }
            }
        }
    }

    private func selectionChanged(_ sel: Set<String>) {
        drawOverlay()
        selectionDirty = true
        scheduleSync()
    }

    private func sendGroups(_ groups: [String: String]) { host?.canvasGroupsChanged() }

    func toast(_ text: String, error: Bool = false) { host?.canvasToast(text, error: error) }

    func setInteracting(_ on: Bool) {
        guard on != interacting else { return }
        interacting = on
        host?.canvasInteracting(on)
        drawOverlay()
    }

    /// The pointer over the canvas.
    func setCursor(_ c: String) {
        guard c != cursor else { return }
        cursor = c
        CanvasCursors.cursor(c).set()
    }

    override func cursorUpdate(with event: NSEvent) { CanvasCursors.cursor(cursor).set() }

    // MARK: Drawing

    /// CRUNCH_PERF=1 logs how long canvas updates take on the main thread.
    private static let perf = ProcessInfo.processInfo.environment["CRUNCH_PERF"] != nil
    private static var perfTimes: [Double] = []
    private static var perfSince = CACurrentMediaTime()

    func render(settled: Bool) {
        let t0 = Self.perf ? CACurrentMediaTime() : 0
        defer {
            if Self.perf {
                Self.perfTimes.append((CACurrentMediaTime() - t0) * 1000)
                if CACurrentMediaTime() - Self.perfSince > 2 {
                    let s = Self.perfTimes.sorted()
                    NSLog("Crunch perf: %d updates, median %.2f ms, p95 %.2f ms, max %.2f ms, %d layers", s.count, s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!, live.count)
                    Self.perfTimes = []
                    Self.perfSince = CACurrentMediaTime()
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var t = CATransform3DMakeTranslation(view.x, view.y, 0)
        t = CATransform3DScale(t, view.zoom, view.zoom, 1)
        world.sublayerTransform = t
        pattern.place(view)
        cull(settled: settled)
        drawOverlay()
        positionEditor()
        CATransaction.commit()
    }

    /// Only layers on screen (plus a margin) exist; the rest are dropped with their bitmaps.
    /// Selected and edited layers always are.
    private func cull(settled: Bool) {
        guard bounds.width > 0, let store else { return }
        let z = view.zoom
        let visible = CGRect(x: -view.x / z, y: -view.y / z, width: Double(bounds.width) / z, height: Double(bounds.height) / z)
        let area = visible.insetBy(dx: -visible.width * 0.25, dy: -visible.height * 0.25)
        var keep = Set<String>()
        for it in store.sorted where !it.isHidden && (it.bounds.intersects(area) || store.selection.contains(it.id)) {
            keep.insert(it.id)
            let layer: ItemLayer
            if let l = live[it.id] {
                layer = l
            } else {
                layer = it.isShape ? ShapeItemLayer(item: it) : it.isNote ? NoteItemLayer(item: it) : it.isText ? TextItemLayer(item: it)
                    : it.isVideo ? VideoItemLayer(item: it) : it.isFile ? FileItemLayer(item: it) : ImageItemLayer(item: it)
                layer.contentsScale = CGFloat(screenScale)
                layer.appearance(radius: settings.imageRadius, shadow: settings.imageShadow, dark: dark)
                world.addSublayer(layer)
                live[it.id] = layer
            }
            // The editor stands in for text being edited; a note keeps its paper.
            let editing = editor?.itemId == it.id
            if let n = layer as? NoteItemLayer { n.editing = editing } else if let s = layer as? ShapeItemLayer { s.editing = editing } else { layer.isHidden = editing }
            layer.refresh(zoom: z, screenScale: screenScale, settled: settled)
        }
        for (id, l) in live where !keep.contains(id) {
            l.removeFromSuperlayer()
            live[id] = nil
        }
    }

    func drawOverlay() {
        guard let store else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let sel = store.sorted.filter { store.selection.contains($0.id) }
        let marquee = gesture?.kind == .marquee ? gesture?.marqueeRect : nil
        overlay.setSelection(sel, view: view, editing: editor?.itemId, handlesOn: true)
        let hovered = (interacting || gesture != nil) ? nil : hoverId.flatMap { store.items[$0] }
        overlay.setHover(hovered.flatMap { editor?.itemId == $0.id ? nil : $0 }, view: view, radius: settings.imageRadius)
        overlay.setMarquee(marquee, view: view)
        overlay.setSnap(gesture?.snap, view: view)
        overlay.setAngle(gesture?.kind == .rotate ? gesture?.angle : nil, at: gesture?.screen ?? .zero)
        overlay.setDropRing(dragOver)
        CATransaction.commit()
    }

    // MARK: View

    func setView(_ v: BoardView, settled: Bool) {
        view = v
        render(settled: settled)
        host?.canvasView(v, settled: false)
        scheduleSave()
        settleTimer?.invalidate()
        if settled {
            host?.canvasView(v, settled: true)
        } else {
            // When the gesture pauses, load the right sharpness for the new zoom.
            settleTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in self?.render(settled: true) }
        }
    }

    private func scheduleSave() {
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in self?.flushView() }
    }

    /// Save the view now (before switching boards or quitting).
    func flushView(wait: Bool = false) {
        guard let t = saveTimer, let board else { return }
        t.invalidate()
        saveTimer = nil
        CanvasAPI.saveView(board: board.id, view: view, wait: wait)
        host?.canvasView(view, settled: true)
    }

    /// Everything waiting to be saved, written now (quitting).
    func flushAll() {
        finishEdit()
        flushView(wait: true)
        Saver.shared.flush()
    }

    func toWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - view.x) / view.zoom, y: (p.y - view.y) / view.zoom) }
    func toScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * view.zoom + view.x, y: p.y * view.zoom + view.y) }

    func zoom(at p: CGPoint, to zoom: Double, settled: Bool = false) {
        let z = BoardView.clamp(zoom)
        let wx = (p.x - view.x) / view.zoom, wy = (p.y - view.y) / view.zoom
        setView(BoardView(x: p.x - wx * z, y: p.y - wy * z, zoom: z), settled: settled)
    }

    /// Ease to a view: 320 ms, cubic out, zooming about the centre.
    func animate(to target: BoardView) {
        animation?.invalidate()
        let w = Double(bounds.width), h = Double(bounds.height)
        let from = view
        let c0 = CGPoint(x: (w / 2 - from.x) / from.zoom, y: (h / 2 - from.y) / from.zoom)
        let c1 = CGPoint(x: (w / 2 - target.x) / target.zoom, y: (h / 2 - target.y) / target.zoom)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || settings.reduceMotion
        let duration = reduce ? 0 : 0.32
        let start = CACurrentMediaTime()
        func frame() -> Bool {
            let t = duration > 0 ? min(1, (CACurrentMediaTime() - start) / duration) : 1
            let e = 1 - pow(1 - t, 3)
            let z = from.zoom * pow(target.zoom / from.zoom, e)
            let cx = c0.x + (c1.x - c0.x) * e, cy = c0.y + (c1.y - c0.y) * e
            setView(BoardView(x: w / 2 - cx * z, y: h / 2 - cy * z, zoom: z), settled: t >= 1)
            return t < 1
        }
        guard frame() else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            guard self != nil, frame() else { t.invalidate(); return }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = timer
    }

    func stopAnimation() {
        animation?.invalidate()
        animation = nil
    }

    func fit(_ b: CGRect, maxZoom: Double) {
        let w = Double(bounds.width), h = Double(bounds.height), pad = 64.0
        let z = BoardView.clamp(min((w - pad * 2) / b.width, (h - pad * 2 - Self.dockSpace) / b.height, maxZoom))
        animate(to: BoardView(x: w / 2 - b.midX * z, y: (h - Self.dockSpace) / 2 - b.midY * z, zoom: z))
    }

    func zoomBy(_ f: Double) {
        let w = Double(bounds.width), h = Double(bounds.height)
        let z = BoardView.clamp(view.zoom * f)
        let wx = (w / 2 - view.x) / view.zoom, wy = (h / 2 - view.y) / view.zoom
        animate(to: BoardView(x: w / 2 - wx * z, y: h / 2 - wy * z, zoom: z))
    }

    /// Zoom to 100% returns to where the canvas started: origin centred on screen.
    func zoomTo(_ zoom: Double) {
        let w = Double(bounds.width), h = Double(bounds.height)
        animate(to: BoardView(x: w / 2, y: (h - Self.dockSpace) / 2, zoom: BoardView.clamp(zoom)))
    }

    func zoomToFit() {
        guard let store else { return }
        let sel = store.sorted.filter { store.selection.contains($0.id) }
        if let b = Geo.boundsOf(sel.isEmpty ? store.sorted : sel) { fit(b, maxZoom: 1) } else { zoomTo(1) }
    }

    func focus(ids: [String]) {
        if let b = Geo.boundsOf(items.filter { ids.contains($0.id) }) { fit(b, maxZoom: max(1, view.zoom)) }
    }

    // MARK: Trackpad and wheel

    override func scrollWheel(with e: NSEvent) {
        stopAnimation()
        smartBack = nil
        let p = convert(e.locationInWindow, from: nil)
        let precise = e.hasPreciseScrollingDeltas  // trackpad or Magic Mouse
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Mouse wheels move in lines; WebKit counts 40 points per line.
        let unit = precise ? 1.0 : 40.0
        let settled = e.phase == .ended || e.momentumPhase == .ended || (!precise && e.phase == [] && e.momentumPhase == [])
        let wheelZooms = !precise && settings.wheel == "zoom" && !mods.contains(.shift)
        if mods.contains(.command) || mods.contains(.control) || wheelZooms {
            let dy = max(-60, min(60, Double(e.scrollingDeltaY) * unit))
            zoom(at: p, to: view.zoom * exp(dy * 0.012), settled: false)
        } else {
            var dx = Double(e.scrollingDeltaX) * unit, dy = Double(e.scrollingDeltaY) * unit
            if mods.contains(.shift), dx == 0 { dx = dy; dy = 0 }
            if dx == 0, dy == 0 { return }
            setView(BoardView(x: view.x + dx, y: view.y + dy, zoom: view.zoom), settled: false)
        }
        // Mid-drag, the dragged layers follow the pointer through pan and zoom.
        if gesture != nil { continueGesture(at: p, mods: mods) }
        if settled { render(settled: true) }
    }

    /// Pinch: zoom toward the fingers.
    override func magnify(with e: NSEvent) {
        stopAnimation()
        smartBack = nil
        let p = convert(e.locationInWindow, from: nil)
        zoom(at: p, to: view.zoom * (1 + Double(e.magnification)), settled: e.phase == .ended || e.phase == .cancelled)
        if gesture != nil { continueGesture(at: p, mods: e.modifierFlags) }
    }

    /// Two-finger double-tap: zoom to the image under the fingers (or everything); again to go back.
    override func smartMagnify(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let back = smartBack, view == back.to {
            smartBack = nil
            animate(to: back.from)
            return
        }
        guard let b = item(at: p)?.bounds ?? Geo.boundsOf(items) else { return }
        let w = Double(bounds.width), h = Double(bounds.height), pad = 64.0
        let z = BoardView.clamp(min((w - pad * 2) / b.width, (h - pad * 2 - Self.dockSpace) / b.height, max(1, view.zoom)))
        let to = BoardView(x: w / 2 - b.midX * z, y: (h - Self.dockSpace) / 2 - b.midY * z, zoom: z)
        smartBack = (view, to)
        animate(to: to)
    }

    /// The topmost layer that takes clicks under a point in this view (not locked, not hidden).
    func item(at p: CGPoint) -> CanvasItem? {
        let w = toWorld(p)
        return items.reversed().first { $0.selectable && Geo.contains($0, w) }
    }

    // MARK: Drag and drop

    /// Files, images and links dropped on the canvas are added where they land.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragOver = host?.canvasAccepts(sender.draggingPasteboard) ?? false
        drawOverlay()
        return dragOver ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dragOver ? .copy : [] }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragOver = false
        drawOverlay()
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { dragOver }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragOver = false
        drawOverlay()
        let p = convert(sender.draggingLocation, from: nil)
        return host?.canvasDrop(sender.draggingPasteboard, at: p) ?? false
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        if dragOver {
            dragOver = false
            drawOverlay()
        }
    }

    // MARK: Adding images (UI/Ingest.swift reads the clipboard or drop and uploads; these show it)

    /// Grey shimmering boxes where new images will appear while they upload.
    func addPlaceholders(id: String, count: Int, at: CGPoint?, exact: Bool) {
        let rects = placement(sizes: Array(repeating: CGSize(width: 4, height: 3), count: count), at: at, exact: exact)
        let layers = rects.map { r -> CALayer in
            let l = StillLayer()
            l.frame = r
            l.cornerRadius = 4 / view.zoom
            let g = CAGradientLayer()
            g.frame = l.bounds
            g.startPoint = CGPoint(x: 0, y: 0.4)
            g.endPoint = CGPoint(x: 1, y: 0.6)
            let a = CGColor(gray: 0.5, alpha: 0.08), b = CGColor(gray: 0.5, alpha: 0.16)
            g.colors = [a, a, b, a, a]
            g.locations = [0, 0.1, 0.17, 0.23, 1]
            g.cornerRadius = l.cornerRadius
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = [-0.2, -0.1, -0.03, 0.03, 1] as [NSNumber]
            anim.toValue = [0, 1.03, 1.1, 1.17, 1.2] as [NSNumber]
            anim.duration = 1.3
            anim.repeatCount = .infinity
            g.add(anim, forKey: "shimmer")
            l.addSublayer(g)
            l.zPosition = 1e15
            world.addSublayer(l)
            return l
        }
        placeholders[id] = layers
        host?.canvasPending(placeholders.values.reduce(0) { $0 + $1.count })
    }

    func removePlaceholders(id: String) {
        placeholders.removeValue(forKey: id)?.forEach { $0.removeFromSuperlayer() }
        host?.canvasPending(placeholders.values.reduce(0) { $0 + $1.count })
    }

    /// Where new images go: tidy rows centred on a point (the pointer, the
    /// drop, or the middle of the screen), moved to free space unless dropped at an exact spot.
    private func placement(sizes: [CGSize], at: CGPoint?, exact: Bool) -> [CGRect] {
        let w = Double(bounds.width), h = Double(bounds.height)
        let center = at ?? CGPoint(x: (w / 2 - view.x) / view.zoom, y: ((h - Self.dockSpace) / 2 - view.y) / view.zoom)
        let rects = Geo.layout(sizes, center: center, zoom: view.zoom, gapPx: settings.gapPx, scale: settings.sizeScale)
        return exact ? rects : Geo.avoidOverlap(rects, existing: items.map(\.bounds), zoom: view.zoom, gapPx: settings.gapPx)
    }

    struct NewAsset: Decodable {
        let id: String; let src: String; let width: Double; let height: Double; let sourceUrl: String?
        var kind = "image"
        var name: String? = nil
        var bytes: Double? = nil
        var mime: String? = nil
        var thumb: String? = nil

        /// The size it is laid out at: an image's or video's own, or a file card's.
        var size: CGSize { kind == "file" || width < 1 || height < 1 ? (kind == "file" ? FileCard.size : CGSize(width: 1280, height: 720)) : CGSize(width: width, height: height) }
    }

    func addAssets(_ assets: [NewAsset], at: CGPoint?, exact: Bool) {
        guard let store, !assets.isEmpty else { return }
        let rects = placement(sizes: assets.map(\.size), at: at, exact: exact)
        let created = add(assets, rects, to: store)
        store.select(Set(created.map(\.id)))
        // If the new images landed off-screen, glide them into view.
        if let b = Geo.boundsOf(created) { reveal(b) }
    }

    /// Images that finished uploading after another canvas was opened: they still go on theirs,
    /// as it was seen then.
    func addAssets(_ assets: [NewAsset], at: CGPoint?, exact: Bool, left store: CanvasStore, view v: BoardView) {
        let w = Double(bounds.width), h = Double(bounds.height)
        let center = at ?? CGPoint(x: (w / 2 - v.x) / v.zoom, y: ((h - Self.dockSpace) / 2 - v.y) / v.zoom)
        let rects = Geo.layout(assets.map(\.size), center: center, zoom: v.zoom, gapPx: settings.gapPx, scale: settings.sizeScale)
        _ = add(assets, exact ? rects : Geo.avoidOverlap(rects, existing: store.sorted.map(\.bounds), zoom: v.zoom, gapPx: settings.gapPx), to: store)
    }

    private func add(_ assets: [NewAsset], _ rects: [CGRect], to store: CanvasStore) -> [CanvasItem] {
        var z = store.maxZ
        let created: [CanvasItem] = zip(assets, rects).map { a, r in
            z += 1
            var it = CanvasItem(id: UUID().uuidString.lowercased(), projectId: store.boardId, kind: a.kind, assetId: a.id,
                                x: r.minX, y: r.minY, w: r.width, h: r.height, z: z, rotation: 0, src: a.src, thumb: a.thumb,
                                naturalW: a.size.width, naturalH: a.size.height, sourceUrl: a.sourceUrl)
            it.fileName = a.name
            it.fileBytes = a.bytes
            it.mime = a.mime
            return it
        }
        store.commit(before: Dictionary(uniqueKeysWithValues: created.map { ($0.id, nil as CanvasItem?) }),
                     after: Dictionary(uniqueKeysWithValues: created.map { ($0.id, Optional($0)) }))
        return created
    }

    /// Glides the view just enough to show a box (or fits it when it's bigger than the screen).
    func reveal(_ b: CGRect) {
        let v = view
        let sx1 = b.minX * v.zoom + v.x, sy1 = b.minY * v.zoom + v.y
        let sx2 = sx1 + b.width * v.zoom, sy2 = sy1 + b.height * v.zoom
        let vw = Double(bounds.width), vh = Double(bounds.height) - Self.dockSpace
        if sx1 < 0 || sy1 < 0 || sx2 > vw || sy2 > vh {
            if b.width * v.zoom > vw - 64 || b.height * v.zoom > vh - 64 { fit(b, maxZoom: v.zoom) } else {
                let dx = sx1 < 32 ? 32 - sx1 : sx2 > vw - 32 ? vw - 32 - sx2 : 0
                let dy = sy1 < 32 ? 32 - sy1 : sy2 > vh - 16 ? vh - 16 - sy2 : 0
                animate(to: BoardView(x: v.x + dx, y: v.y + dy, zoom: v.zoom))
            }
        }
    }
}
