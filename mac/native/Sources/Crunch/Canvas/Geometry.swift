import CoreGraphics
import Foundation

/// Canvas geometry: bounds, hit testing, snapping, alignment and where new images go. It keeps
/// the exact rules of Crunch 1.x, so boards made then behave the same.
enum Geo {
    static let rad = Double.pi / 180

    static func aabb(_ i: CanvasItem) -> CGRect { i.bounds }

    static func boundsOf(_ items: [CanvasItem]) -> CGRect? {
        guard !items.isEmpty else { return nil }
        var x1 = Double.infinity, y1 = Double.infinity, x2 = -Double.infinity, y2 = -Double.infinity
        for it in items {
            let b = it.bounds
            x1 = min(x1, b.minX); y1 = min(y1, b.minY); x2 = max(x2, b.maxX); y2 = max(y2, b.maxY)
        }
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    static func normDeg(_ d: Double) -> Double {
        let n = ((((d + 180).truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)) - 180
        return abs(n) < 1e-6 ? 0 : n
    }

    // MARK: Align and distribute (groups move as one unit, like Figma)

    private static func units(_ items: [CanvasItem]) -> [[CanvasItem]] {
        var order: [String] = []
        var map: [String: [CanvasItem]] = [:]
        for it in items {
            let key = (it.groupId?.isEmpty == false ? it.groupId! : it.id)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(it)
        }
        return order.map { map[$0]! }
    }

    private static func shift(_ unit: [CanvasItem], _ dx: Double, _ dy: Double) -> [CanvasItem] {
        unit.map { var i = $0; i.x += dx; i.y += dy; return i }
    }

    static func align(_ items: [CanvasItem], _ mode: String) -> [CanvasItem] {
        let all = units(items)
        guard all.count >= 2, let b = boundsOf(items) else { return items }
        return all.flatMap { u -> [CanvasItem] in
            let a = boundsOf(u)!
            let dx: Double = mode == "left" ? b.minX - a.minX : mode == "right" ? b.maxX - a.maxX : mode == "hcenter" ? b.midX - a.midX : 0
            let dy: Double = mode == "top" ? b.minY - a.minY : mode == "bottom" ? b.maxY - a.maxY : mode == "vcenter" ? b.midY - a.midY : 0
            return shift(u, dx, dy)
        }
    }

    /// Equal gaps between units along an axis (needs 3+).
    static func distribute(_ items: [CanvasItem], horizontal: Bool) -> [CanvasItem] {
        var all = units(items).map { (u: $0, b: boundsOf($0)!) }
        guard all.count >= 3 else { return items }
        let pos: (CGRect) -> Double = { horizontal ? $0.minX : $0.minY }
        let size: (CGRect) -> Double = { horizontal ? $0.width : $0.height }
        all.sort { pos($0.b) < pos($1.b) }
        let first = all[0].b, last = all[all.count - 1].b
        let span = pos(last) + size(last) - pos(first)
        let total = all.reduce(0) { $0 + size($1.b) }
        let gap = (span - total) / Double(all.count - 1)
        var cursor = pos(first)
        return all.flatMap { e -> [CanvasItem] in
            let d = cursor - pos(e.b)
            cursor += size(e.b) + gap
            return horizontal ? shift(e.u, d, 0) : shift(e.u, 0, d)
        }
    }

    // MARK: Smart snapping

    struct Guide { var vertical: Bool; var pos: Double; var from: Double; var to: Double }  // vertical = axis "x"
    struct GapMark { var horizontal: Bool; var a: Double; var b: Double; var at: Double }   // horizontal = axis "x"
    struct Snap { var dx = 0.0; var dy = 0.0; var guides: [Guide] = []; var gaps: [GapMark] = [] }

    private static func overlaps(_ a1: Double, _ a2: Double, _ b1: Double, _ b2: Double) -> Bool { a1 < b2 && a2 > b1 }

    /// Axis helpers: P = position, S = size, Q/T = the other axis.
    private struct Axis {
        let h: Bool
        func p(_ r: CGRect) -> Double { h ? r.minX : r.minY }
        func s(_ r: CGRect) -> Double { h ? r.width : r.height }
        func q(_ r: CGRect) -> Double { h ? r.minY : r.minX }
        func t(_ r: CGRect) -> Double { h ? r.height : r.width }
    }

    /// Snap a moving box to other boxes: edges and centres line up, and equal spacing between
    /// neighbours (both "centred between two" and "same gap as next door").
    static func snapMove(_ box: CGRect, _ others: [CGRect], tol: Double, spacing useSpacing: Bool = true) -> Snap {
        var bestX: Double?, bestY: Double?
        func consider(_ horizontal: Bool, _ d: Double) {
            guard abs(d) <= tol else { return }
            if horizontal { if bestX == nil || abs(d) < abs(bestX!) { bestX = d } } else { if bestY == nil || abs(d) < abs(bestY!) { bestY = d } }
        }
        let bx = [box.minX, box.midX, box.maxX], by = [box.minY, box.midY, box.maxY]
        for o in others {
            for line in [o.minX, o.midX, o.maxX] { for p in bx { consider(true, line - p) } }
            for line in [o.minY, o.midY, o.maxY] { for p in by { consider(false, line - p) } }
        }
        func spacing(_ horizontal: Bool) {
            let A = Axis(h: horizontal)
            let row = others.filter { overlaps(A.q($0), A.q($0) + A.t($0), A.q(box), A.q(box) + A.t(box)) }
            let mid = A.p(box) + A.s(box) / 2
            let before = row.filter { A.p($0) + A.s($0) <= mid }.sorted { A.p($1) + A.s($1) < A.p($0) + A.s($0) }
            let after = row.filter { A.p($0) >= mid }.sorted { A.p($0) < A.p($1) }
            let L = before.first, R = after.first
            if let L, let R { consider(horizontal, (A.p(L) + A.s(L) + A.p(R) - A.s(box)) / 2 - A.p(box)) }
            var gaps: [Double] = []
            let sorted = row.sorted { A.p($0) < A.p($1) }
            if sorted.count > 1 {
                for i in 1..<sorted.count {
                    let g = A.p(sorted[i]) - (A.p(sorted[i - 1]) + A.s(sorted[i - 1]))
                    if g > 0 { gaps.append(g) }
                }
            }
            for g in gaps {
                if let L { consider(horizontal, A.p(L) + A.s(L) + g - A.p(box)) }
                if let R { consider(horizontal, A.p(R) - g - A.s(box) - A.p(box)) }
            }
        }
        if useSpacing { spacing(true); spacing(false) }
        let dx = bestX ?? 0, dy = bestY ?? 0
        let moved = box.offsetBy(dx: dx, dy: dy)
        let g = guidesFor(moved, others, showX: bestX != nil, showY: bestY != nil, showGaps: useSpacing)
        return Snap(dx: dx, dy: dy, guides: g.guides, gaps: g.gaps)
    }

    /// Lines and gap markers that hold for a box at its final position.
    static func guidesFor(_ box: CGRect, _ others: [CGRect], showX: Bool = true, showY: Bool = true, showGaps: Bool = true) -> (guides: [Guide], gaps: [GapMark]) {
        let eps = 0.5
        var guides: [Guide] = [], gaps: [GapMark] = []
        if showX {
            for p in [box.minX, box.midX, box.maxX] {
                let hits = others.filter { o in [o.minX, o.midX, o.maxX].contains { abs($0 - p) < eps } }
                if !hits.isEmpty {
                    guides.append(Guide(vertical: true, pos: p, from: min(box.minY, hits.map(\.minY).min()!), to: max(box.maxY, hits.map(\.maxY).max()!)))
                }
            }
        }
        if showY {
            for p in [box.minY, box.midY, box.maxY] {
                let hits = others.filter { o in [o.minY, o.midY, o.maxY].contains { abs($0 - p) < eps } }
                if !hits.isEmpty {
                    guides.append(Guide(vertical: false, pos: p, from: min(box.minX, hits.map(\.minX).min()!), to: max(box.maxX, hits.map(\.maxX).max()!)))
                }
            }
        }
        for horizontal in [true, false] {
            if !showGaps || (horizontal && !showX) || (!horizontal && !showY) { continue }
            let A = Axis(h: horizontal)
            let row = others.filter { overlaps(A.q($0), A.q($0) + A.t($0), A.q(box), A.q(box) + A.t(box)) }
            let mid = A.p(box) + A.s(box) / 2
            let L = row.filter { A.p($0) + A.s($0) <= mid }.sorted { A.p($1) + A.s($1) < A.p($0) + A.s($0) }.first
            let R = row.filter { A.p($0) >= mid }.sorted { A.p($0) < A.p($1) }.first
            let gl = L.map { A.p(box) - (A.p($0) + A.s($0)) } ?? .nan
            let gr = R.map { A.p($0) - (A.p(box) + A.s(box)) } ?? .nan
            let at = A.q(box) + A.t(box) / 2
            let even = L != nil && R != nil && abs(gl - gr) < eps
            if even, gl > 0, let L, let R {
                gaps.append(GapMark(horizontal: horizontal, a: A.p(L) + A.s(L), b: A.p(box), at: at))
                gaps.append(GapMark(horizontal: horizontal, a: A.p(box) + A.s(box), b: A.p(R), at: at))
            } else if let L, gl > 0 {
                let LL = row.filter { $0 != L && A.p($0) + A.s($0) <= A.p(L) }.sorted { A.p($1) + A.s($1) < A.p($0) + A.s($0) }.first
                if let LL, abs(A.p(L) - (A.p(LL) + A.s(LL)) - gl) < eps {
                    gaps.append(GapMark(horizontal: horizontal, a: A.p(LL) + A.s(LL), b: A.p(L), at: at))
                    gaps.append(GapMark(horizontal: horizontal, a: A.p(L) + A.s(L), b: A.p(box), at: at))
                }
            }
            if !even, let R, gr > 0 {
                let RR = row.filter { $0 != R && A.p($0) >= A.p(R) + A.s(R) }.sorted { A.p($0) < A.p($1) }.first
                if let RR, abs(A.p(RR) - (A.p(R) + A.s(R)) - gr) < eps {
                    gaps.append(GapMark(horizontal: horizontal, a: A.p(box) + A.s(box), b: A.p(R), at: at))
                    gaps.append(GapMark(horizontal: horizontal, a: A.p(R) + A.s(R), b: A.p(RR), at: at))
                }
            }
        }
        return (guides, gaps)
    }

    /// Snap one moving edge (during resize) to the nearest line within tolerance.
    static func snapEdge(_ edge: Double, horizontal: Bool, _ others: [CGRect], tol: Double) -> Double? {
        var best: Double?
        for o in others {
            let lines = horizontal ? [o.minX, o.midX, o.maxX] : [o.minY, o.midY, o.maxY]
            for l in lines where abs(l - edge) <= tol && (best == nil || abs(l - edge) < abs(best! - edge)) { best = l }
        }
        return best
    }

    // MARK: Hit tests and placement

    /// Does the (possibly rotated) item actually overlap an axis-aligned rect?
    static func hitsRect(_ i: CanvasItem, _ r: CGRect) -> Bool {
        let a = i.bounds
        guard a.minX < r.maxX, a.maxX > r.minX, a.minY < r.maxY, a.maxY > r.minY else { return false }
        guard i.degrees != 0 else { return true }
        let t = i.degrees * rad
        let cx = i.x + i.w / 2, cy = i.y + i.h / 2
        let pts = [(r.minX, r.minY), (r.maxX, r.minY), (r.maxX, r.maxY), (r.minX, r.maxY)]
        for (ax, half) in [((cos(t), sin(t)), i.w / 2), ((-sin(t), cos(t)), i.h / 2)] {
            let c = cx * ax.0 + cy * ax.1
            let proj = pts.map { $0.0 * ax.0 + $0.1 * ax.1 }
            if proj.max()! < c - half || proj.min()! > c + half { return false }
        }
        return true
    }

    /// Is a world point inside the (possibly rotated) item?
    static func contains(_ it: CanvasItem, _ p: CGPoint) -> Bool {
        let cx = it.x + it.w / 2, cy = it.y + it.h / 2
        let r = -it.degrees * rad
        let dx = p.x - cx, dy = p.y - cy
        let lx = dx * cos(r) - dy * sin(r), ly = dx * sin(r) + dy * cos(r)
        return abs(lx) <= it.w / 2 && abs(ly) <= it.h / 2
    }

    /// Lay new images out in tidy rows of equal height, centred on a point.
    static func layout(_ sizes0: [CGSize], center: CGPoint, zoom: Double, gapPx: Double = 20, scale: Double = 1) -> [CGRect] {
        let single = sizes0.count == 1
        let rowH = (single ? 420 : 300) * scale / zoom
        let maxW = (single ? 560 : 520) * scale / zoom
        let gap = gapPx / zoom
        let sizes = sizes0.map { a -> CGSize in
            let s = min(1, rowH / a.height, maxW / a.width)
            return CGSize(width: a.width * s, height: a.height * s)
        }
        let n = Double(sizes0.count)
        let rowLimit = max(maxW, min(n, ceil(sqrt(n * 1.4))) * (rowH * 1.1 + gap))
        var rows: [[Int]] = [[]]
        var rowW = 0.0
        for (i, s) in sizes.enumerated() {
            if !rows[rows.count - 1].isEmpty && rowW + gap + s.width > rowLimit {
                rows.append([i]); rowW = s.width
            } else {
                rows[rows.count - 1].append(i)
                rowW += (rows[rows.count - 1].count > 1 ? gap : 0) + s.width
            }
        }
        let rowHeights = rows.map { r in r.map { sizes[$0].height }.max() ?? 0 }
        let totalH = rowHeights.reduce(0, +) + gap * Double(rows.count - 1)
        var out = Array(repeating: CGRect.zero, count: sizes.count)
        var y = center.y - totalH / 2
        for (ri, r) in rows.enumerated() {
            let width = r.reduce(0) { $0 + sizes[$1].width } + gap * Double(r.count - 1)
            var x = center.x - width / 2
            for i in r {
                out[i] = CGRect(x: x, y: y + (rowHeights[ri] - sizes[i].height) / 2, width: sizes[i].width, height: sizes[i].height)
                x += sizes[i].width + gap
            }
            y += rowHeights[ri] + gap
        }
        return out
    }

    /// Shift a block of rects to the nearest spot (spiralling outward) where it covers nothing.
    static func avoidOverlap(_ rects: [CGRect], existing: [CGRect], zoom: Double, gapPx: Double = 20) -> [CGRect] {
        guard let first = rects.first, !existing.isEmpty else { return rects }
        let block = rects.dropFirst().reduce(first) { $0.union($1) }
        let gap = gapPx / zoom
        func hits(_ dx: Double, _ dy: Double) -> Bool {
            existing.contains { e in
                block.minX + dx < e.maxX + gap && block.minX + dx + block.width + gap > e.minX &&
                    block.minY + dy < e.maxY + gap && block.minY + dy + block.height + gap > e.minY
            }
        }
        if !hits(0, 0) { return rects }
        let step = max(40 / zoom, min(block.width, block.height) / 4)
        for ring in 1..<60 {
            let n = ring * 8
            var best: (dx: Double, dy: Double)?
            for k in 0..<n {
                let a = Double(k) / Double(n) * .pi * 2
                let dx = cos(a) * Double(ring) * step, dy = sin(a) * Double(ring) * step
                if !hits(dx, dy), best == nil || abs(dy) < abs(best!.dy) { best = (dx, dy) }
            }
            if let best { return rects.map { $0.offsetBy(dx: best.dx, dy: best.dy) } }
        }
        return rects
    }
}
