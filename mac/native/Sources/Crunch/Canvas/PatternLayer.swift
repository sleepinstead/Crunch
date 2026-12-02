import QuartzCore

/// The board's dots or grid, repeated on the GPU. The pattern is
/// screen-sized: it follows pans but stays still while zooming.
final class PatternLayer: StillLayer {
    private let rows = CAReplicatorLayer()
    private let cols = CAReplicatorLayer()
    private let mark = StillLayer()
    private let vLines = CAReplicatorLayer()
    private let hLines = CAReplicatorLayer()
    private let vLine = StillLayer()
    private let hLine = StillLayer()
    private var step: CGFloat = 22
    private var kind = "plain"
    private var anchor = CGPoint.zero  // where one dot (or one grid crossing) sits, in view points

    override init() {
        super.init()
        for r in [rows, cols, vLines, hLines] { r.actions = ["instanceTransform": NSNull(), "instanceCount": NSNull(), "position": NSNull(), "bounds": NSNull()] }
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

    func configure(pattern: String, bgHex: String, density: Double) {
        kind = pattern
        let dark = Colors.isDark(bgHex)
        let ink: CGFloat = dark ? 1 : 0
        let d = density > 0 ? density : 1
        let scale = pow(d, 0.8)
        rows.isHidden = pattern != "dots"
        vLines.isHidden = pattern != "grid"
        hLines.isHidden = pattern != "grid"
        if pattern == "dots" {
            step = 22 / scale
            // radial-gradient: a solid disc of radius r with a 0.7 px soft edge.
            let r = 1.1 * min(1, pow(d, -0.3)) + 0.35
            mark.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            mark.cornerRadius = r
            mark.backgroundColor = CGColor(gray: ink, alpha: 0.17)
        } else if pattern == "grid" {
            step = 32 / scale
            let a: CGFloat = dark ? 0.07 : 0.065
            vLine.backgroundColor = CGColor(gray: ink, alpha: a)
            hLine.backgroundColor = CGColor(gray: ink, alpha: a)
        }
        layoutPattern()
    }

    /// `offset` is the accumulated pan.
    func place(offset: CGPoint) {
        anchor = offset
        layoutPattern()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        layoutPattern()
    }

    private func layoutPattern() {
        guard kind != "plain", step > 0.5 else { return }
        let w = bounds.width, h = bounds.height
        let nx = Int(ceil(w / step)) + 2, ny = Int(ceil(h / step)) + 2
        // The first repeat starts one step before the visible edge.
        let ox = anchor.x.truncatingRemainder(dividingBy: step) - step
        let oy = anchor.y.truncatingRemainder(dividingBy: step) - step
        if kind == "dots" {
            cols.instanceCount = nx
            cols.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
            rows.instanceCount = ny
            rows.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
            rows.frame = CGRect(x: 0, y: 0, width: w, height: h)
            cols.frame = rows.bounds
            // Dots sit at offset + k·step (the gradient is centred in each tile).
            mark.position = CGPoint(x: ox, y: oy)
        } else {
            vLines.frame = CGRect(x: 0, y: 0, width: w, height: h)
            hLines.frame = vLines.frame
            vLines.instanceCount = nx
            vLines.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
            hLines.instanceCount = ny
            hLines.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
            vLine.frame = CGRect(x: ox, y: 0, width: 1, height: h)
            hLine.frame = CGRect(x: 0, y: oy, width: w, height: 1)
        }
    }
}
