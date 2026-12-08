import Foundation
import QuartzCore

/// The board's dots or grid. The pattern belongs to the board: it pans and zooms with it, locked to
/// the images, the way Freeform's does. Only the spacing follows the zoom exactly; the marks keep to
/// the sizes and strengths measured from Freeform (`Look`), so they stay fine up close and fade to
/// an even texture from afar.
final class PatternLayer: StillLayer {
    /// How a mark looks at a zoom, measured from Freeform on a white board: dots are 2 pt up to 100%,
    /// grow to 5 pt at 400%, and are strongest around 100–125%.
    private static let look: [(zoom: Double, dot: Double, ink: Double)] = [
        (0.10, 1.1, 0.090), (0.25, 2.0, 0.106), (0.50, 2.0, 0.149), (0.75, 2.0, 0.200), (1.00, 2.0, 0.250),
        (1.25, 2.5, 0.250), (1.50, 3.0, 0.239), (2.00, 4.0, 0.218), (3.00, 4.5, 0.191), (4.00, 5.0, 0.169),
    ]
    static func look(at zoom: Double) -> (dot: Double, ink: Double) {
        let l = look
        guard zoom > l[0].zoom else { return (l[0].dot, l[0].ink) }
        for (a, b) in zip(l, l.dropFirst()) where zoom <= b.zoom {
            let t = (zoom - a.zoom) / (b.zoom - a.zoom)
            return (a.dot + (b.dot - a.dot) * t, a.ink + (b.ink - a.ink) * t)
        }
        return (l[l.count - 1].dot, l[l.count - 1].ink)
    }

    /// The spacing at 100% and the default density.
    private static let dotStep = 25.0, gridStep = 32.0
    /// Dots closer together than this are drawn in blocks (`block`): one layer per dot would be
    /// tens of thousands of them.
    private static let blockBelow = 12.0

    private let rows = CAReplicatorLayer()
    private let cols = CAReplicatorLayer()
    private let mark = StillLayer()
    private let vLines = CAReplicatorLayer()
    private let hLines = CAReplicatorLayer()
    private let vLine = StillLayer()
    private let hLine = StillLayer()

    private var kind = "plain"
    private var dark = false
    private var density = 1.0
    private var strength = 1.0
    private var origin = CGPoint.zero  // where the board's (0, 0), a dot or a grid crossing, is on screen
    private var zoom = 1.0
    private var drawn: Block?          // the block `mark` shows now; nil while it is a single dot

    override init() {
        super.init()
        masksToBounds = true
        for r in [rows, cols, vLines, hLines] { r.actions = ["instanceTransform": NSNull(), "instanceCount": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()] }
        cols.addSublayer(mark)
        rows.addSublayer(cols)
        vLines.addSublayer(vLine)
        hLines.addSublayer(hLine)
        addSublayer(rows)
        addSublayer(vLines)
        addSublayer(hLines)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ b: Board) {
        kind = b.pattern
        dark = Colors.isDark(b.bgColor)
        density = b.density > 0 ? b.density : 1
        strength = b.strength
        rows.isHidden = kind != "dots"
        vLines.isHidden = kind != "grid"
        hLines.isHidden = kind != "grid" && kind != "lines"
        layoutPattern()
    }

    /// Follow the board's view.
    func place(_ view: BoardView) {
        origin = CGPoint(x: view.x, y: view.y)
        zoom = view.zoom
        layoutPattern()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        layoutPattern()
    }

    private func layoutPattern() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let spread = pow(density, 0.8)
        let look = Self.look(at: zoom)
        if kind == "dots" {
            let d = look.dot * min(1, pow(density, -0.3))
            layoutDots(step: Self.dotStep / spread * zoom, diameter: d, ink: min(1, look.ink * strength))
        } else if kind == "grid" || kind == "lines" {
            // Lines follow the dots: half their width, and stronger or fainter in step with them.
            let at100 = Self.look(at: 1)
            layoutGrid(step: Self.gridStep / spread * zoom, width: look.dot / 2, ink: min(1, Self.lineInk(kind, dark: dark) * strength * look.ink / at100.ink))
        }
    }

    /// Ruled lines alone are a little stronger than a grid's.
    private static func lineInk(_ kind: String, dark: Bool) -> Double { (dark ? 0.07 : 0.065) * (kind == "lines" ? 1.5 : 1) }

    /// The pattern as a picture (previews of a canvas), `scale` times its size at 100%. Marks that
    /// would crowd together are thinned out, every second one at a time.
    static func draw(_ b: Board, in ctx: CGContext, size: CGSize, scale: CGFloat) {
        let dark = Colors.isDark(b.bgColor), spread = pow(b.density > 0 ? b.density : 1, 0.8)
        var step = (b.pattern == "dots" ? dotStep : gridStep) / spread * Double(scale)
        while step < 7 { step *= 2 }
        let ox = (size.width / 2).truncatingRemainder(dividingBy: step), oy = (size.height / 2).truncatingRemainder(dividingBy: step)
        switch b.pattern {
        case "dots":
            let d = max(0.9, 2 * min(1.2, Double(scale)))
            ctx.setFillColor(CGColor(gray: dark ? 1 : 0, alpha: min(1, 0.25 * b.strength)))
            for x in stride(from: ox, through: size.width, by: step) {
                for y in stride(from: oy, through: size.height, by: step) { ctx.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)) }
            }
        case "grid", "lines":
            ctx.setFillColor(CGColor(gray: dark ? 1 : 0, alpha: min(1, lineInk(b.pattern, dark: dark) * b.strength)))
            for y in stride(from: oy, through: size.height, by: step) { ctx.fill(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)) }
            if b.pattern == "grid" { for x in stride(from: ox, through: size.width, by: step) { ctx.fill(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)) } }
        default: break
        }
    }

    /// Where the first repeat goes (before the visible edge) and how many reach past the far one.
    private func repeats(_ start: CGFloat, _ step: CGFloat, _ length: CGFloat) -> (first: CGFloat, count: Int) {
        let r = start.truncatingRemainder(dividingBy: step)
        let first = (r < 0 ? r + step : r) - step
        return (first, Int(ceil((length - first) / step)) + 1)
    }

    private func layoutDots(step: Double, diameter: Double, ink: Double) {
        let w = bounds.width, h = bounds.height
        rows.frame = CGRect(x: 0, y: 0, width: w, height: h)
        cols.frame = rows.bounds
        var pitch = step
        if step >= Self.blockBelow {
            drawn = nil
            mark.contents = nil
            mark.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            mark.cornerRadius = diameter / 2
            mark.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            mark.backgroundColor = CGColor(gray: dark ? 1 : 0, alpha: ink)
        } else {
            let b = Block(step: step, diameter: diameter, ink: ink, white: dark, scale: max(1, contentsScale))
            if b != drawn {
                drawn = b
                mark.contents = b.image()
                mark.cornerRadius = 0
                mark.backgroundColor = nil
                // The block's first dot is on its corner: it sits where a single dot would.
                mark.anchorPoint = .zero
                mark.bounds = CGRect(x: 0, y: 0, width: b.side, height: b.side)
            }
            pitch = b.side
        }
        let x = repeats(origin.x, pitch, w), y = repeats(origin.y, pitch, h)
        cols.instanceCount = x.count
        cols.instanceTransform = CATransform3DMakeTranslation(pitch, 0, 0)
        rows.instanceCount = y.count
        rows.instanceTransform = CATransform3DMakeTranslation(0, pitch, 0)
        // Blocks start on a whole pixel, so they aren't blurred.
        let s = drawn == nil ? 0 : max(1, contentsScale)
        mark.position = s == 0 ? CGPoint(x: x.first, y: y.first) : CGPoint(x: (x.first * s).rounded() / s, y: (y.first * s).rounded() / s)
    }

    private func layoutGrid(step: Double, width: Double, ink: Double) {
        let w = bounds.width, h = bounds.height
        let color = CGColor(gray: dark ? 1 : 0, alpha: ink)
        vLine.backgroundColor = color
        hLine.backgroundColor = color
        vLines.frame = CGRect(x: 0, y: 0, width: w, height: h)
        hLines.frame = vLines.frame
        let x = repeats(origin.x, step, w), y = repeats(origin.y, step, h)
        vLines.instanceCount = x.count
        vLines.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
        hLines.instanceCount = y.count
        hLines.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
        vLine.frame = CGRect(x: x.first - width / 2, y: 0, width: width, height: h)
        hLine.frame = CGRect(x: 0, y: y.first - width / 2, width: w, height: width)
    }

    /// A square of closely spaced dots in one bitmap that repeats seamlessly: the dots on its edges
    /// wrap round to the opposite edge.
    private struct Block: Equatable {
        let step: Double, diameter: Double, ink: Double, white: Bool, scale: CGFloat

        /// Dots along a side: of the counts that make a block 96–192 pt, the one nearest a whole
        /// number of pixels, so the bitmap isn't stretched.
        var count: Int {
            let lo = max(1, Int(ceil(96 / step))), hi = max(lo, Int(192 / step))
            func off(_ n: Int) -> Double { let p = Double(n) * step * Double(scale); return abs(p - p.rounded()) }
            return (lo...hi).min { off($0) < off($1) } ?? lo
        }
        var side: CGFloat { CGFloat(Double(count) * step) }

        func image() -> CGImage? {
            let n = count, px = max(1, Int((Double(side) * Double(scale)).rounded()))
            let pitch = Double(px) / Double(n), r = diameter / 2 * Double(scale)
            let reach = Int(ceil(r + 1)), size = reach * 2 + 1
            // The dot's coverage at each of 4 × 4 positions within a pixel, to stamp from.
            let sub = 4
            var stamps = [Float](repeating: 0, count: sub * sub * size * size)
            for sy in 0..<sub { for sx in 0..<sub {
                let cx = Double(sx) / Double(sub), cy = Double(sy) / Double(sub)
                for y in 0..<size { for x in 0..<size {
                    let dx = Double(x - reach) + 0.5 - cx, dy = Double(y - reach) + 0.5 - cy
                    stamps[((sy * sub + sx) * size + y) * size + x] = Float(min(1, max(0, r - (dx * dx + dy * dy).squareRoot() + 0.5)))
                } }
            } }
            var cover = [Float](repeating: 0, count: px * px)
            let spots: [(at: Int, sub: Int)] = (0..<n).map { i in
                let q = Int((Double(i) * pitch * Double(sub)).rounded())
                return (q / sub, q % sub)
            }
            cover.withUnsafeMutableBufferPointer { c in stamps.withUnsafeBufferPointer { st in
                for a in spots { for b in spots {
                    let base = (a.sub * sub + b.sub) * size
                    for y in 0..<size {
                        let row = ((a.at + y - reach) % px + px) % px * px
                        for x in 0..<size {
                            let v = st[(base + y) * size + x]
                            if v > 0 { c[row + ((b.at + x - reach) % px + px) % px] += v }
                        }
                    }
                } }
            } }
            // Premultiplied: black keeps its colour at 0, white's is its alpha.
            var bytes = [UInt8](repeating: 0, count: px * px * 4)
            for i in 0..<(px * px) where cover[i] > 0 {
                let a = UInt8((Double(min(1, cover[i])) * ink * 255).rounded())
                if white { bytes[i * 4] = a; bytes[i * 4 + 1] = a; bytes[i * 4 + 2] = a }
                bytes[i * 4 + 3] = a
            }
            guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            return CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: px * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                           shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}
