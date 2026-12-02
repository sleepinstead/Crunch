import AppKit

/// The canvas's pointers: the system's own for hand and resize, and Crunch's rotate arrows
/// for the four corners.
enum CanvasCursors {
    private static var rotate: [String: NSCursor] = [:]

    static func cursor(_ name: String) -> NSCursor {
        switch name {
        case "grab": return .openHand
        case "grabbing": return .closedHand
        case "text": return .iBeam
        case "ew-resize": return .resizeLeftRight
        case "ns-resize": return .resizeUpDown
        case "nwse-resize": return diagonal(nwse: true)
        case "nesw-resize": return diagonal(nwse: false)
        case let r where r.hasPrefix("rot-"): return rotation(String(r.dropFirst(4)))
        default: return .arrow
        }
    }

    /// macOS has diagonal resize cursors but no public API for them; these draw the same two-headed
    /// arrow at 45°.
    private static var diagonals: [Bool: NSCursor] = [:]
    private static func diagonal(nwse: Bool) -> NSCursor {
        if let c = diagonals[nwse] { return c }
        let img = NSImage(size: NSSize(width: 24, height: 24), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: 12, y: 12)
            ctx.rotate(by: (nwse ? 45 : -45) * .pi / 180)
            let p = CGMutablePath()
            // A horizontal double arrow, rotated.
            p.move(to: CGPoint(x: -8, y: 0)); p.addLine(to: CGPoint(x: -4, y: -4)); p.addLine(to: CGPoint(x: -4, y: -1.5))
            p.addLine(to: CGPoint(x: 4, y: -1.5)); p.addLine(to: CGPoint(x: 4, y: -4)); p.addLine(to: CGPoint(x: 8, y: 0))
            p.addLine(to: CGPoint(x: 4, y: 4)); p.addLine(to: CGPoint(x: 4, y: 1.5)); p.addLine(to: CGPoint(x: -4, y: 1.5))
            p.addLine(to: CGPoint(x: -4, y: 4)); p.closeSubpath()
            ctx.addPath(p); ctx.setStrokeColor(.white); ctx.setLineWidth(2.4); ctx.setLineJoin(.round); ctx.strokePath()
            ctx.addPath(p); ctx.setFillColor(.black); ctx.fillPath()
            return true
        }
        let c = NSCursor(image: img, hotSpot: NSPoint(x: 12, y: 12))
        diagonals[nwse] = c
        return c
    }

    private static func rotation(_ corner: String) -> NSCursor {
        if let c = rotate[corner] { return c }
        let angle: CGFloat = ["ne": 0, "se": 90, "sw": 180, "nw": 270][corner] ?? 0
        let arc = "M6.2 7.06A12 12 0 0 1 16.94 17.8"
        let heads = "M2.2 7 6.4 4.3v5.4z M17 21.8 14.3 17.6h5.4z"
        let img = NSImage(size: NSSize(width: 24, height: 24), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: 12, y: 12)
            ctx.rotate(by: angle * .pi / 180)
            ctx.translateBy(x: -12, y: -12)
            let a = CGMutablePath(), h = CGMutablePath()
            SVGPath.add(arc, to: a)
            SVGPath.add(heads, to: h)
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(a); ctx.setStrokeColor(.white); ctx.setLineWidth(4.4); ctx.strokePath()
            ctx.addPath(h); ctx.setLineWidth(2.6); ctx.strokePath()
            ctx.addPath(h); ctx.setFillColor(.white); ctx.fillPath()
            let ink = CGColor(srgbRed: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255, alpha: 1)
            ctx.addPath(a); ctx.setStrokeColor(ink); ctx.setLineWidth(1.6); ctx.strokePath()
            ctx.addPath(h); ctx.setLineWidth(0.4); ctx.strokePath()
            ctx.addPath(h); ctx.setFillColor(ink); ctx.fillPath()
            return true
        }
        let c = NSCursor(image: img, hotSpot: NSPoint(x: 12, y: 12))
        rotate[corner] = c
        return c
    }
}
