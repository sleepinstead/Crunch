import AppKit

/// A press-drag-release on the canvas.
final class Gesture {
    enum Kind { case pan, move, resize, rotate, groupResize, marquee }
    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }

    var start = CGPoint.zero        // screen point where it began
    var screen = CGPoint.zero       // latest screen point
    var startView = BoardView(x: 0, y: 0, zoom: 1)
    var started = false             // pan: moved past the threshold
    // move
    var worldStart = CGPoint.zero
    var origIds: [String] = []
    var ids: [String] = []
    var base: [String: CanvasItem] = [:]
    var before: Change = [:]
    var moved = false
    var alt = false
    var reduceTo: [String]?
    // resize / rotate / group resize
    var id = ""
    var item: CanvasItem?
    var ax = 0.0, ay = 0.0
    var dirX = 0.0, dirY = 0.0
    var ratio = 1.0
    var bw = 0.0, bh = 0.0
    var cx = 0.0, cy = 0.0
    var startAngle = 0.0
    var angle: Double?
    // marquee
    var marqueeBase: Set<String> = []
    var marqueeRect: CGRect?
    // snapping
    var others: [CGRect]?
    var snap: Geo.Snap?
}

/// What is under the pointer on the selection.
enum HandleHit {
    case corner(String, dirX: Double, dirY: Double)   // id or "__group"
    case edge(String, dirX: Double, dirY: Double)
    case rotate(String, corner: String)

    var cursor: String {
        switch self {
        case .corner(_, let x, let y): return x * y > 0 ? "nwse-resize" : "nesw-resize"
        case .edge(_, let x, _): return x != 0 ? "ew-resize" : "ns-resize"
        case .rotate(_, let c): return "rot-\(c)"
        }
    }
}

extension CanvasView {
    // MARK: Hit testing the selection's handles (screen space)

    func handle(at p: CGPoint) -> HandleHit? {
        guard let store, editor == nil || store.selection.count > 1 else { return nil }
        let sel = store.sorted.filter { store.selection.contains($0.id) }
        if sel.count == 1, let it = sel.first {
            guard !it.isLocked, editor?.itemId != it.id else { return nil }
            // The pointer in the layer's own (unrotated) frame, in screen points from its centre.
            let c = toScreen(CGPoint(x: it.x + it.w / 2, y: it.y + it.h / 2))
            let t = -it.degrees * Geo.rad
            let dx = p.x - c.x, dy = p.y - c.y
            let lx = dx * cos(t) - dy * sin(t), ly = dx * sin(t) + dy * cos(t)
            let hw = it.w * view.zoom / 2, hh = it.h * view.zoom / 2
            return hitBox(lx: lx, ly: ly, hw: hw, hh: hh, id: it.id, edges: it.w * view.zoom > 40 && it.h * view.zoom > 40, rotate: true)
        } else if sel.count > 1, let b = Geo.boundsOf(sel) {
            let r = CGRect(x: b.minX * view.zoom + view.x, y: b.minY * view.zoom + view.y, width: b.width * view.zoom, height: b.height * view.zoom)
            return hitBox(lx: p.x - r.midX, ly: p.y - r.midY, hw: r.width / 2, hh: r.height / 2, id: "__group", edges: true, rotate: false)
        }
        return nil
    }

    /// Handles: 8 px squares with a 6 px wider grip; edges: 8 px strips centred on each side;
    /// rotate zones: 22 px squares just outside each corner.
    private func hitBox(lx: Double, ly: Double, hw: Double, hh: Double, id: String, edges: Bool, rotate: Bool) -> HandleHit? {
        for (sx, sy) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] where abs(lx - sx * hw) <= 10 && abs(ly - sy * hh) <= 10 {
            return .corner(id, dirX: sx, dirY: sy)
        }
        if edges {
            if abs(ly + hh) <= 4, abs(lx) <= hw { return .edge(id, dirX: 0, dirY: -1) }
            if abs(ly - hh) <= 4, abs(lx) <= hw { return .edge(id, dirX: 0, dirY: 1) }
            if abs(lx + hw) <= 4, abs(ly) <= hh { return .edge(id, dirX: -1, dirY: 0) }
            if abs(lx - hw) <= 4, abs(ly) <= hh { return .edge(id, dirX: 1, dirY: 0) }
        }
        if rotate {
            // translate(±85%): the zone spans 18.7 px outside the corner to 3.3 px inside.
            for (sx, sy, name) in [(-1.0, -1.0, "nw"), (1, -1, "ne"), (1, 1, "se"), (-1, 1, "sw")] {
                let ox = (lx - sx * hw) * sx, oy = (ly - sy * hh) * sy
                if ox >= -3.3, ox <= 18.7, oy >= -3.3, oy <= 18.7 { return .rotate(id, corner: name) }
            }
        }
        return nil
    }

    // MARK: Mouse

    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        pointer = p
        updateHover(at: p)
    }
    override func mouseEntered(with e: NSEvent) { pointer = convert(e.locationInWindow, from: nil) }
    override func mouseExited(with e: NSEvent) {
        pointer = nil
        if hoverId != nil { hoverId = nil; drawOverlay() }
    }

    func updateHover(at p: CGPoint) {
        guard gesture == nil else { return }
        if spaceDown { setCursor("grab"); return }
        if p.y < Self.titleStrip, window?.styleMask.contains(.fullScreen) == false {
            setCursor("")
            if hoverId != nil { hoverId = nil; drawOverlay() }
            return
        }
        if let h = handle(at: p) {
            setCursor(h.cursor)
            if hoverId != nil { hoverId = nil; drawOverlay() }
            return
        }
        setCursor(textTool ? "text" : "")
        let id = item(at: p)?.id
        if id != hoverId { hoverId = id; drawOverlay() }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        // The strip along the top edge moves the window, as a title bar would.
        if p.y < Self.titleStrip, gesture == nil, editor == nil, let w = window, !w.styleMask.contains(.fullScreen) {
            host?.canvasPressed()
            if e.clickCount == 2 {
                // System Settings › Desktop & Dock › "Double-click a window's title bar to".
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { w.performMiniaturize(nil) } else if action != "None" { w.performZoom(nil) }
            } else {
                w.performDrag(with: e)
            }
            return
        }
        host?.canvasPressed()
        if let editor, editor.frame.contains(p) { return }
        finishEdit()
        press(at: p, button: 0, mods: e.modifierFlags)
    }
    /// Height of the window-dragging strip at the top.
    static let titleStrip: CGFloat = 28

    override func mouseDragged(with e: NSEvent) { continueGesture(at: convert(e.locationInWindow, from: nil), mods: e.modifierFlags) }
    /// Shift pressed or released mid-gesture applies at once (rotation snaps to 15° without
    /// waiting for the pointer to move), as in Figma.
    func modifiersChanged(_ mods: NSEvent.ModifierFlags) {
        guard gesture != nil, let w = window else { return }
        continueGesture(at: convert(w.mouseLocationOutsideOfEventStream, from: nil), mods: mods)
    }
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        endGesture()
        if e.clickCount == 2 { doubleClick(at: p, mods: e.modifierFlags) }
        updateHover(at: p)
    }

    // Middle button drags pan.
    override func otherMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        host?.canvasPressed()
        finishEdit()
        press(at: p, button: 1, mods: e.modifierFlags)
    }
    override func otherMouseDragged(with e: NSEvent) { continueGesture(at: convert(e.locationInWindow, from: nil), mods: e.modifierFlags) }
    override func otherMouseUp(with e: NSEvent) { endGesture() }

    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        host?.canvasPressed()
        finishEdit()
        guard gesture == nil, let store else { return }
        if let it = item(at: p) {
            // A grouped layer brings its group, as a left click does.
            if !store.selection.contains(it.id) { store.select(store.withGroups([it.id])) }
            showMenu(at: p, kind: "item")
        } else {
            showMenu(at: p, kind: "canvas")
        }
    }

    /// The right-click menu is drawn by the interface.
    private func showMenu(at p: CGPoint, kind: String) {
        host?.canvasMenu(at: p, world: toWorld(p), kind: kind)
    }

    // MARK: Gestures

    func press(at p: CGPoint, button: Int, mods: NSEvent.ModifierFlags) {
        guard let store, store.loaded, gesture == nil else { return }
        stopAnimation()
        if textTool && button == 0 && !spaceDown {
            if let it = item(at: p), it.isText, !it.isLine { startEdit(it.id) } else { createText(at: toWorld(p)) }
            return
        }
        if button == 1 || spaceDown {
            let g = Gesture(.pan)
            g.start = p
            g.startView = view
            g.started = true
            gesture = g
            setCursor("grabbing")
            setInteracting(true)
            return
        }
        if let h = handle(at: p) {
            switch h {
            case .corner("__group", let dx, let dy), .edge("__group", let dx, let dy):
                // Scale every selected image together from the opposite side of the group box.
                let sel = store.selectedItems
                guard let b = Geo.boundsOf(sel) else { return }
                let g = Gesture(.groupResize)
                g.dirX = dx; g.dirY = dy
                g.ax = dx < 0 ? b.maxX : dx > 0 ? b.minX : b.midX
                g.ay = dy < 0 ? b.maxY : dy > 0 ? b.minY : b.midY
                g.bw = b.width; g.bh = b.height
                g.base = Dictionary(uniqueKeysWithValues: sel.map { ($0.id, $0) })
                gesture = g
            case .corner(let id, let dx, let dy), .edge(let id, let dx, let dy):
                guard let it = store.items[id] else { return }
                // The anchor is the opposite corner, in world space (accounting for rotation).
                let r = it.degrees * Geo.rad
                let ox = -dx * it.w / 2, oy = -dy * it.h / 2
                let g = Gesture(.resize)
                g.id = id; g.item = it; g.dirX = dx; g.dirY = dy; g.ratio = it.w / it.h
                g.ax = it.x + it.w / 2 + ox * cos(r) - oy * sin(r)
                g.ay = it.y + it.h / 2 + ox * sin(r) + oy * cos(r)
                gesture = g
            case .rotate(let id, _):
                guard let it = store.items[id] else { return }
                let w = toWorld(p)
                let g = Gesture(.rotate)
                g.id = id; g.item = it
                g.cx = it.x + it.w / 2; g.cy = it.y + it.h / 2
                g.startAngle = atan2(w.y - g.cy, w.x - g.cx)
                gesture = g
            }
            setCursor(h.cursor)
            setInteracting(true)
            return
        }
        if let it = item(at: p) {
            // ⌘-click picks one item inside a group; a plain click picks the whole group.
            let unit: Set<String> = mods.contains(.command) || mods.contains(.control) ? [it.id] : store.withGroups([it.id])
            var sel = store.selection
            var reduceTo: [String]?
            if mods.contains(.shift) {
                if unit.isSubset(of: sel) {
                    store.select(sel.subtracting(unit))
                    return
                }
                sel.formUnion(unit)
            } else if !sel.contains(it.id) {
                sel = unit
            } else if sel.count > unit.count {
                reduceTo = Array(unit)
            }
            store.select(sel)
            let ids = sel.filter { store.items[$0] != nil }
            let g = Gesture(.move)
            g.start = p
            g.worldStart = toWorld(p)
            g.origIds = Array(ids)
            g.ids = Array(ids)
            g.base = Dictionary(uniqueKeysWithValues: ids.compactMap { id in store.items[id].map { (id, $0) } })
            g.alt = mods.contains(.option)
            g.reduceTo = reduceTo
            gesture = g
            return
        }
        let g = Gesture(.marquee)
        g.start = p
        g.worldStart = toWorld(p)
        g.marqueeBase = mods.contains(.shift) ? store.selection : []
        if !mods.contains(.shift) { store.select([]) }
        gesture = g
    }

    func continueGesture(at p: CGPoint, mods: NSEvent.ModifierFlags) {
        guard let g = gesture, let store else { return }
        g.screen = p
        let snapOK = settings.snapping && !(mods.contains(.command) || mods.contains(.control))
        switch g.kind {
        case .pan:
            setView(BoardView(x: g.startView.x + p.x - g.start.x, y: g.startView.y + p.y - g.start.y, zoom: view.zoom), settled: false)
        case .move:
            if !g.moved {
                guard hypot(p.x - g.start.x, p.y - g.start.y) >= 3 else { return }
                g.moved = true
                setInteracting(true)
                var z = store.maxZ
                let order = g.ids.sorted { (g.base[$0]?.z ?? 0) < (g.base[$1]?.z ?? 0) }
                if g.alt {
                    // ⌥-drag duplicates.
                    let originals = order.compactMap { g.base[$0] }
                    let copies = store.remapGroups(originals.map { var c = $0; c.id = UUID().uuidString.lowercased(); z += 1; c.z = z; return c }, originals: originals)
                    g.ids = copies.map(\.id)
                    g.base = Dictionary(uniqueKeysWithValues: copies.map { ($0.id, $0) })
                    g.before = Dictionary(uniqueKeysWithValues: copies.map { ($0.id, nil as CanvasItem?) })
                    store.select(Set(g.ids))
                } else {
                    for id in order {
                        g.before[id] = g.base[id]
                        g.base[id]?.z = { z += 1; return z }()
                    }
                }
            }
            // Track the pointer in world space so zooming mid-drag doesn't make images jump.
            let w = toWorld(p)
            var dx = w.x - g.worldStart.x, dy = w.y - g.worldStart.y
            if snapOK {
                if g.others == nil {
                    g.others = store.sorted.filter { !$0.isHidden && !g.ids.contains($0.id) && !g.origIds.contains($0.id) }.map(\.bounds)
                }
                let moved = g.ids.compactMap { g.base[$0] }.map { var c = $0; c.x += dx; c.y += dy; return c }
                if let box = Geo.boundsOf(moved) {
                    let snap = Geo.snapMove(box, g.others!, tol: 6 / view.zoom, spacing: settings.snapSpacing)
                    dx += snap.dx; dy += snap.dy
                    g.snap = snap.guides.isEmpty && snap.gaps.isEmpty ? nil : snap
                }
            } else { g.snap = nil }
            var change: Change = [:]
            for id in g.ids { if var b = g.base[id] { b.x += dx; b.y += dy; change[id] = b } }
            store.show(change)
        case .resize:
            guard let before = g.item else { return }
            let w0 = toWorld(p)
            let a = before.degrees * Geo.rad
            let c = cos(a), s = sin(a)
            // Pointer relative to the anchor, in the image's own (unrotated) frame.
            let dx = w0.x - g.ax, dy = w0.y - g.ay
            let sx = (dx * c + dy * s) * g.dirX
            let sy = (-dx * s + dy * c) * g.dirY
            let r = g.ratio
            if before.isBox {
                resizeNote(g, before, sx: sx, sy: sy, keepShape: mods.contains(.shift), snapOK: snapOK)
                drawOverlay()
                return
            }
            let minW = 16 / view.zoom
            var w: Double
            if g.dirY == 0 { w = max(minW, sx) } else if g.dirX == 0 { w = max(minW, sy) * r } else { w = max(minW, (sx + sy / r) / (1 + 1 / (r * r))) }
            var h = w / r
            if snapOK && before.degrees == 0 {
                if g.others == nil { g.others = store.sorted.filter { !$0.isHidden && $0.id != g.id }.map(\.bounds) }
                let others = g.others!
                let tol = 6 / view.zoom
                let ex = g.dirX != 0 ? Geo.snapEdge(g.ax + g.dirX * w, horizontal: true, others, tol: tol) : nil
                let ey = g.dirY != 0 ? Geo.snapEdge(g.ay + g.dirY * h, horizontal: false, others, tol: tol) : nil
                let dX = ex.map { abs($0 - (g.ax + g.dirX * w)) } ?? .infinity
                let dY = ey.map { abs($0 - (g.ay + g.dirY * h)) } ?? .infinity
                if dX <= dY, let ex { w = max(minW, (ex - g.ax) * g.dirX) } else if let ey { w = max(minW, (ey - g.ay) * g.dirY) * r }
                h = w / r
                let rect = CGRect(x: g.dirX != 0 ? (g.dirX > 0 ? g.ax : g.ax - w) : g.ax - w / 2,
                                  y: g.dirY != 0 ? (g.dirY > 0 ? g.ay : g.ay - h) : g.ay - h / 2, width: w, height: h)
                let gd = Geo.guidesFor(rect, others, showX: ex != nil && dX <= dY, showY: ey != nil && dY < dX)
                g.snap = gd.guides.isEmpty ? nil : Geo.Snap(guides: gd.guides)
            } else { g.snap = nil }
            let hx = g.dirX * w / 2, hy = g.dirY * h / 2
            let cx = g.ax + hx * c - hy * s, cy = g.ay + hx * s + hy * c
            var next = before
            next.w = w; next.h = h; next.x = cx - w / 2; next.y = cy - h / 2
            if before.isText { next.fontSize = (before.fontSize ?? 24) * (w / before.w) }
            store.show([g.id: next])
        case .groupResize:
            let w0 = toWorld(p)
            let sx = (w0.x - g.ax) * g.dirX, sy = (w0.y - g.ay) * g.dirY
            let r = g.bw / g.bh
            let minW = 16 / view.zoom
            var w: Double
            if g.dirY == 0 { w = max(minW, sx) } else if g.dirX == 0 { w = max(minW, sy) * r } else { w = max(minW, (sx + sy / r) / (1 + 1 / (r * r))) }
            let k = w / g.bw
            var change: Change = [:]
            for it in g.base.values {
                let cx = g.ax + (it.x + it.w / 2 - g.ax) * k, cy = g.ay + (it.y + it.h / 2 - g.ay) * k
                var n = it
                n.w = it.w * k; n.h = it.h * k; n.x = cx - n.w / 2; n.y = cy - n.h / 2
                if it.isText && !it.isBox { n.fontSize = (it.fontSize ?? 24) * k }
                change[it.id] = n
            }
            store.show(change)
        case .rotate:
            guard let before = g.item else { return }
            let w = toWorld(p)
            var deg = before.degrees + (atan2(w.y - g.cy, w.x - g.cx) - g.startAngle) / Geo.rad
            if mods.contains(.shift) { deg = (deg / 15).rounded() * 15 } else {
                // Gentle magnet at right angles.
                let right = (deg / 90).rounded() * 90
                if abs(deg - right) < 2.5 { deg = right }
            }
            deg = Geo.normDeg(deg)
            g.angle = deg
            var next = before
            next.rotation = deg
            store.show([g.id: next])
        case .marquee:
            let w = toWorld(p)
            let rect = CGRect(x: min(g.worldStart.x, w.x), y: min(g.worldStart.y, w.y), width: abs(w.x - g.worldStart.x), height: abs(w.y - g.worldStart.y))
            if rect.width * view.zoom < 3 && rect.height * view.zoom < 3 { return }
            if g.marqueeRect == nil { setInteracting(true) }
            g.marqueeRect = rect
            var hit = g.marqueeBase
            let touched = store.sorted.filter { $0.selectable && Geo.hitsRect($0, rect) }.map(\.id)
            hit.formUnion(store.withGroups(Set(touched)))
            store.select(hit)
        }
        drawOverlay()
    }

    /// Notes take any shape: each side moves on its own (⇧ on a corner keeps the proportions), and
    /// their text stays its size. `sx`, `sy`: the pointer from the opposite side, in the note's frame.
    private func resizeNote(_ g: Gesture, _ before: CanvasItem, sx: Double, sy: Double, keepShape: Bool, snapOK: Bool) {
        guard let store else { return }
        let least = before.isShape ? ShapeStyle.minSide : NoteStyle.minSide
        var w = g.dirX == 0 ? before.w : max(least, sx)
        var h = g.dirY == 0 ? before.h : max(least, sy)
        let locked = keepShape && g.dirX != 0 && g.dirY != 0
        if locked {
            let k = max((sx + sy / g.ratio) / (1 + 1 / (g.ratio * g.ratio)) / before.w, least / min(before.w, before.h))
            w = before.w * k; h = before.h * k
        }
        g.snap = nil
        if snapOK && !locked && before.degrees == 0 {
            if g.others == nil { g.others = store.sorted.filter { !$0.isHidden && $0.id != g.id }.map(\.bounds) }
            let others = g.others!, tol = 6 / view.zoom
            let ex = g.dirX != 0 ? Geo.snapEdge(g.ax + g.dirX * w, horizontal: true, others, tol: tol) : nil
            let ey = g.dirY != 0 ? Geo.snapEdge(g.ay + g.dirY * h, horizontal: false, others, tol: tol) : nil
            if let ex { w = max(least, (ex - g.ax) * g.dirX) }
            if let ey { h = max(least, (ey - g.ay) * g.dirY) }
            let rect = CGRect(x: g.dirX != 0 ? (g.dirX > 0 ? g.ax : g.ax - w) : g.ax - w / 2,
                              y: g.dirY != 0 ? (g.dirY > 0 ? g.ay : g.ay - h) : g.ay - h / 2, width: w, height: h)
            let gd = Geo.guidesFor(rect, others, showX: ex != nil, showY: ey != nil)
            if !gd.guides.isEmpty { g.snap = Geo.Snap(guides: gd.guides) }
        }
        let a = before.degrees * Geo.rad, c = cos(a), s = sin(a)
        let hx = g.dirX * w / 2, hy = g.dirY * h / 2
        var next = before
        next.w = w; next.h = h
        next.x = g.ax + hx * c - hy * s - w / 2
        next.y = g.ay + hx * s + hy * c - h / 2
        store.show([g.id: next])
    }

    func endGesture() {
        guard let g = gesture, let store else { return }
        gesture = nil
        setInteracting(false)
        switch g.kind {
        case .pan:
            render(settled: true)
        case .move:
            if g.moved {
                store.commit(before: g.before, after: Dictionary(uniqueKeysWithValues: g.ids.map { ($0, store.items[$0]) }))
            } else if let r = g.reduceTo {
                store.select(Set(r))
            }
        case .groupResize:
            let ids = Array(g.base.keys)
            if ids.contains(where: { store.items[$0]?.w != g.base[$0]?.w }) {
                store.commit(before: g.base.mapValues { Optional($0) }, after: Dictionary(uniqueKeysWithValues: ids.map { ($0, store.items[$0]) }))
            }
            remeasureText(ids)
        case .resize:
            if let now = store.items[g.id], let before = g.item, now.w != before.w || now.h != before.h {
                store.commit(before: [g.id: before], after: [g.id: now])
            }
            remeasureText([g.id])
        case .rotate:
            if let now = store.items[g.id], let before = g.item, now.rotation != before.rotation {
                store.commit(before: [g.id: before], after: [g.id: now])
            }
        case .marquee:
            break
        }
        drawOverlay()
        setCursor(spaceDown ? "grab" : "")
    }

    /// Esc during a drag, resize, rotate or marquee puts everything back. True if there was one.
    @discardableResult
    func cancelGesture() -> Bool {
        guard let g = gesture, let store else { return false }
        gesture = nil
        setInteracting(false)
        switch g.kind {
        case .move:
            if g.moved { store.show(g.before) }
            store.select(Set(g.origIds))
        case .groupResize: store.show(g.base.mapValues { Optional($0) })
        case .resize, .rotate: if let before = g.item { store.show([g.id: before]) }
        case .marquee: store.select(g.marqueeBase)
        case .pan: setView(BoardView(x: g.startView.x, y: g.startView.y, zoom: view.zoom), settled: true)
        }
        drawOverlay()
        setCursor(spaceDown ? "grab" : "")
        return true
    }

    func doubleClick(at p: CGPoint, mods: NSEvent.ModifierFlags) {
        guard let store, handle(at: p) == nil, let it = item(at: p) else { return }
        // Double-click a grouped item while its group is selected: select just that item.
        if it.groupId?.isEmpty == false, store.selection.count > 1, store.withGroups([it.id]).isSubset(of: store.selection) {
            store.select([it.id])
            return
        }
        if it.isLine { return }
        // A video plays full size, with sound (Quick Look); a file opens in its app.
        if it.isVideo { Media.quickLook([it]); return }
        if it.isFile { Media.open(it); return }
        if it.isText { startEdit(it.id) } else { fit(it.bounds, maxZoom: max(1, it.naturalW / it.w)) }
    }

    // MARK: Space held down (from UI/Keys.swift)

    func setSpace(_ down: Bool) {
        spaceDown = down
        guard gesture?.kind != .pan else { return }
        setCursor(down ? "grab" : "")
        if !down, let p = pointer { updateHover(at: p) }
    }
}
