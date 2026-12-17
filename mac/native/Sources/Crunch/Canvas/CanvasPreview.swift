import AppKit
import QuartzCore

/// Pictures of canvases for the home page: everything on one, fitted into a square.
@MainActor
final class CanvasPreviews: ObservableObject {
    static let shared = CanvasPreviews()
    /// Pixels along a side: sharp at the largest card on a Retina screen.
    private static let side = 600

    @Published private(set) var images: [String: CGImage] = [:]
    /// What each picture shows, so one is only drawn again when that changes.
    private var drawn: [String: Int] = [:]
    private var pass: Task<Void, Never>?

    /// Bring every canvas's picture up to date, the most recent ones first.
    func refresh(_ projects: [Project], settings: CanvasSettings) {
        pass?.cancel()
        let ids = Set(projects.map(\.id))
        for id in images.keys where !ids.contains(id) { images[id] = nil; drawn[id] = nil }
        pass = Task {
            for p in projects {
                if Task.isCancelled { return }
                guard let data = try? await LibraryAPI.itemsData(p.id), !Task.isCancelled else { continue }
                var board = p.board
                board.view = BoardView(x: 0, y: 0, zoom: 1)  // where it was left doesn't matter here
                let radius = settings.imageRadius, shadow = settings.imageShadow
                var h = Hasher()
                h.combine(data); h.combine(p.pattern); h.combine(p.bgColor); h.combine(p.density); h.combine(board.strength); h.combine(radius); h.combine(shadow)
                let mark = h.finalize()
                guard drawn[p.id] != mark, let items = try? JSONDecoder().decode([CanvasItem].self, from: data) else { continue }
                let shown = items.filter { !$0.isHidden }.sorted { $0.z < $1.z }
                let fit = Self.fit(shown)
                // Decoding is the slow part: off the main thread.
                let pictures = await Task.detached(priority: .utility) { () -> [String: CGImage] in
                    var out: [String: CGImage] = [:]
                    for it in shown where !it.pictureSrc.isEmpty && out[it.pictureSrc] == nil {
                        if Task.isCancelled { break }
                        out[it.pictureSrc] = ImageStore.shared.still(it.pictureSrc, size: ImageStore.bucket(for: max(it.w, it.h) * fit.zoom * 2))
                    }
                    return out
                }.value
                if Task.isCancelled { return }
                images[p.id] = Self.draw(board, shown, pictures: pictures, fit: fit, radius: radius, shadow: shadow)
                drawn[p.id] = mark
            }
        }
    }

    /// Points along a side (the picture has twice as many pixels).
    private static var points: Double { Double(side) / 2 }

    /// The view that shows every layer in the square: a margin all round, and never closer than
    /// a canvas with little on it would look.
    private static func fit(_ items: [CanvasItem]) -> BoardView {
        let b = Geo.boundsOf(items) ?? .zero
        let longest = Double(max(b.width, b.height)) * 1.1
        let z = points / max(longest, 700)
        return BoardView(x: points / 2 - b.midX * z, y: points / 2 - b.midY * z, zoom: z)
    }

    private static func draw(_ board: Board, _ items: [CanvasItem], pictures: [String: CGImage], fit: BoardView, radius: Double, shadow: Bool) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Points from the top left, as on the canvas.
        ctx.translateBy(x: 0, y: CGFloat(side))
        ctx.scaleBy(x: 2, y: -2)
        paint(ctx, size: CGSize(width: points, height: points), board, items, pictures: pictures, fit: fit, radius: radius, shadow: shadow, pixels: 2)
        return ctx.makeImage()
    }

    /// Draws the canvas's ground and its layers into a context set up in points from the top left.
    /// `pixels` is how many device pixels a point is (for shadows).
    static func paint(_ ctx: CGContext, size: CGSize, _ board: Board, _ items: [CanvasItem], pictures: [String: CGImage], fit: BoardView,
                      radius: Double, shadow: Bool, pixels: Double, background: Bool = true) {
        ctx.interpolationQuality = .high
        if background {
            ctx.setFillColor(Colors.cg(board.bgColor))
            ctx.fill(CGRect(origin: .zero, size: size))
            PatternLayer.draw(board, in: ctx, size: size, scale: max(0.45, fit.zoom))
        }
        ctx.translateBy(x: fit.x, y: fit.y)
        ctx.scaleBy(x: fit.zoom, y: fit.zoom)
        let dark = Colors.isDark(board.bgColor)
        for it in items {
            ctx.saveGState()
            ctx.translateBy(x: it.x + it.w / 2, y: it.y + it.h / 2)
            ctx.rotate(by: it.degrees * .pi / 180)
            ctx.translateBy(x: -it.w / 2, y: -it.h / 2)
            ctx.setAlpha(it.opacity ?? 1)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let box = CGRect(x: 0, y: 0, width: it.w, height: it.h)
            if it.isShape {
                ShapeItemLayer.draw(it, in: ctx, dark: dark)
            } else if it.isNote {
                let k = fit.zoom * pixels
                ctx.setShadow(offset: CGSize(width: 0, height: -3 * k), blur: 8 * k, color: CGColor(gray: 0, alpha: 0.28))
                ctx.setFillColor(Colors.cg(it.note?.hex ?? NoteStyle.hex("yellow")))
                ctx.fill(box)
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                NoteItemLayer.draw(it, in: ctx)
            } else if it.isText {
                TextItemLayer.draw(it, dark: dark, in: ctx)
            } else if it.isFile {
                let k = fit.zoom * pixels
                ctx.setShadow(offset: CGSize(width: 0, height: -3 * k), blur: 12 * k, color: CGColor(gray: 0, alpha: 0.12))
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: it.radii(0)[0], cornerHeight: it.radii(0)[0], transform: nil))
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.scaleBy(x: it.w / FileCard.size.width, y: it.h / FileCard.size.height)
                FileCard.draw(it, preview: pictures[it.pictureSrc], in: ctx)
            } else {
                let shape = CGPath.rounded(box, it.radii(radius))
                if it.shadow ?? shadow {
                    let k = fit.zoom * pixels
                    ctx.saveGState()
                    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 28 * k, color: CGColor(gray: 0, alpha: 0.28))
                    ctx.addPath(shape)
                    ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
                    ctx.fillPath()
                    ctx.restoreGState()
                }
                ctx.addPath(shape)
                ctx.clip()
                if let img = pictures[it.pictureSrc] {
                    FileCard.drawFitted(img, in: box, ctx: ctx, fill: true)
                } else {
                    ctx.setFillColor(CGColor(gray: 0.5, alpha: it.isVideo ? 0.35 : 0.12))
                    ctx.fill(box)
                }
                if it.isVideo { Self.playMark(in: box, ctx: ctx) }
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }

    /// A video's play mark, as the canvas draws it: a dark round badge with a triangle (y down).
    static func playMark(in box: CGRect, ctx: CGContext) {
        let s = min(56, max(20, min(box.width, box.height) * 0.2))
        let c = CGPoint(x: box.midX, y: box.midY)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.45))
        ctx.fillEllipse(in: CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s))
        let t = s * 0.36
        ctx.move(to: CGPoint(x: c.x - t * 0.38, y: c.y - t / 2))
        ctx.addLine(to: CGPoint(x: c.x + t * 0.62, y: c.y))
        ctx.addLine(to: CGPoint(x: c.x - t * 0.38, y: c.y + t / 2))
        ctx.closePath()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()
    }
}
