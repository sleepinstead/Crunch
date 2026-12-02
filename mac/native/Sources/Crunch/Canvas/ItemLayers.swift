import AppKit
import CoreText
import QuartzCore

/// No implicit animations: every change on the canvas shows on the next frame.
private final class Still: NSObject, CAAction {
    static let shared = Still()
    func run(forKey event: String, object anObject: Any, arguments dict: [AnyHashable: Any]?) {}
}

class StillLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { Still.shared }
}

/// One layer on the board, placed in world coordinates (its parent carries pan and zoom).
class ItemLayer: StillLayer {
    private(set) var item: CanvasItem

    init(item: CanvasItem) {
        self.item = item
        super.init()
    }
    override init(layer: Any) {
        item = (layer as! ItemLayer).item
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ new: CanvasItem) {
        item = new
        bounds = CGRect(x: 0, y: 0, width: new.w, height: new.h)
        position = CGPoint(x: new.x + new.w / 2, y: new.y + new.h / 2)
        transform = new.degrees == 0 ? CATransform3DIdentity : CATransform3DMakeRotation(new.degrees * .pi / 180, 0, 0, 1)
        opacity = Float(new.opacity ?? 1)
        zPosition = CGFloat(new.z)
    }

    /// Called when pan/zoom settle or the layer appears: fetch the right resolution.
    func refresh(zoom: Double, screenScale: Double, settled: Bool) {}
    func appearance(radius: Double, shadow: Bool, dark: Bool) {}
}

/// An image: its bitmap at the resolution it is drawn, rounded corners and an optional shadow
///.
final class ImageItemLayer: ItemLayer {
    private let picture = StillLayer()
    private let softShadow = StillLayer()  // 0 1px 2px rgba(0,0,0,.08)
    private var loadedSize = 0
    private var requested = 0
    private var animatedShown = false
    private var radius = 0.0
    private var shadowOn = false

    override init(item: CanvasItem) {
        super.init(item: item)
        softShadow.shadowColor = .black
        softShadow.shadowOpacity = 0
        softShadow.shadowRadius = 1
        softShadow.shadowOffset = CGSize(width: 0, height: 1)
        addSublayer(softShadow)
        picture.backgroundColor = CGColor(gray: 0.5, alpha: 0.08)
        picture.contentsGravity = .resize
        picture.minificationFilter = .trilinear
        picture.magnificationFilter = .linear
        addSublayer(picture)
        shadowColor = .black
        update(item)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        let srcChanged = new.src != item.src
        super.update(new)
        picture.frame = bounds
        softShadow.frame = bounds
        if srcChanged {
            picture.contents = nil
            picture.removeAllAnimations()
            loadedSize = 0
            requested = 0
        }
        layoutShadows()
    }

    override func appearance(radius: Double, shadow: Bool, dark: Bool) {
        self.radius = radius
        shadowOn = shadow
        picture.cornerRadius = radius
        picture.masksToBounds = radius > 0
        layoutShadows()
    }

    private func layoutShadows() {
        // 0 10px 28px -10px rgba(0,0,0,.28): the spread shrinks the shape by 10 on every side.
        if shadowOn {
            let inner = bounds.insetBy(dx: min(10, bounds.width / 2), dy: min(10, bounds.height / 2))
            shadowPath = CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil)
            shadowOffset = CGSize(width: 0, height: 10)
            shadowRadius = 14
            shadowOpacity = 0.28
            softShadow.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            softShadow.shadowOpacity = 0.08
        } else {
            shadowOpacity = 0
            shadowPath = nil
            softShadow.shadowOpacity = 0
            softShadow.shadowPath = nil
        }
    }

    private var mayAnimate: Bool {
        let s = item.src.lowercased()
        return s.hasSuffix(".gif") || s.hasSuffix(".webp") || s.hasSuffix(".png")
    }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        let onScreen = max(item.w, item.h) * zoom  // points
        let natural = max(item.naturalW, item.naturalH)
        var want = ImageStore.bucket(for: onScreen * screenScale)
        if natural > 0 { want = min(want, ImageStore.bucket(for: natural)) }
        // GIFs play when big enough to see; far zoomed out they show a still frame.
        let animate = mayAnimate && onScreen >= 48
        if animate { want = min(want, 1024) }
        let blurry = loadedSize < want
        let wasteful = loadedSize > want * 2
        guard loadedSize == 0 || blurry || (settled && wasteful) || animate != animatedShown else { return }
        guard requested != want || animate != animatedShown else { return }
        requested = want
        // Always from the original: previews stored by Crunch 1.x can be blank, and ImageIO
        // reads the original at the size needed anyway.
        let src = item.src
        let size = want
        let wantedSrc = item.src
        ImageStore.shared.load(src, size: size, animated: animate, priority: loadedSize == 0 ? .high : .normal,
                               wanted: { [weak self] in self?.superlayer != nil && self?.requested == size && self?.item.src == wantedSrc }) { [weak self] pic in
            guard let self, self.requested == size, self.item.src == wantedSrc else { return }
            guard let pic else {
                if self.loadedSize == 0 { self.loadedSize = -1 }  // unreadable: keep the grey box
                return
            }
            self.show(pic, size: size, animate: animate)
        }
    }

    private func show(_ pic: ImageStore.Picture, size: Int, animate: Bool) {
        picture.removeAnimation(forKey: "frames")
        picture.contents = pic.still
        if animate && pic.animated {
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = pic.frames
            a.keyTimes = pic.keyTimes
            a.calculationMode = .discrete
            a.duration = pic.duration
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            a.beginTime = CACurrentMediaTime()
            picture.add(a, forKey: "frames")
        }
        picture.backgroundColor = nil
        loadedSize = size
        animatedShown = animate
    }
}

/// A text note, drawn with the app's font at the resolution it is shown.
final class TextItemLayer: ItemLayer {
    private var dark = false
    private var drawnScale: CGFloat = 0

    override init(item: CanvasItem) {
        super.init(item: item)
        needsDisplayOnBoundsChange = true
        isOpaque = false
        update(item)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        let changed = new.text != item.text || new.fontSize != item.fontSize || new.fontWeight != item.fontWeight || new.color != item.color
        super.update(new)
        if changed { setNeedsDisplay() }
    }

    override func appearance(radius: Double, shadow: Bool, dark: Bool) {
        if dark != self.dark {
            self.dark = dark
            setNeedsDisplay()
        }
    }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        // Redraw sharp for the current zoom (in steps, so a pinch doesn't redraw every frame),
        // never bigger than 4096 px on a side.
        let ideal = screenScale * max(1, pow(2, ceil(log2(max(zoom, 0.01)))))
        let cap = 4096 / max(1, max(item.w, item.h))
        let scale = CGFloat(min(ideal, max(screenScale, cap)))
        if scale != drawnScale, settled || scale > drawnScale {
            drawnScale = scale
            contentsScale = scale
            setNeedsDisplay()
        }
    }

    override func draw(in ctx: CGContext) {
        let size = item.fontSize ?? 24
        let weight = item.fontWeight ?? 500
        let color: CGColor = item.color.map { Colors.cg($0) } ?? (dark ? Colors.cg("#EDEDEC") : Colors.cg("#191919"))
        let font = Fonts.jakarta(size: size, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: -0.01 * size,
        ]
        let lineHeight = 1.25 * size
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let halfLeading = (lineHeight - (ascent + descent)) / 2
        ctx.saveGState()
        // The layer's drawing space has y up (CoreText's own); lines are placed from the top.
        if contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.textMatrix = .identity
        let lines = (item.text ?? "").components(separatedBy: "\n")
        for (i, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            let baselineFromTop = Double(i) * lineHeight + halfLeading + ascent
            ctx.textPosition = CGPoint(x: 0, y: bounds.height - baselineFromTop)
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }
}

/// Plus Jakarta Sans, the app's font, read from the bundled web font files.
enum Fonts {
    private static let descriptors: [CTFontDescriptor] = {
        let dir = Bundle.main.resourceURL?.appendingPathComponent("fonts", isDirectory: true)
        let files = ["plus-jakarta-sans-latin-wght-normal.woff2", "plus-jakarta-sans-latin-ext-wght-normal.woff2"]
        return files.compactMap { name in
            guard let url = dir?.appendingPathComponent(name), let data = try? Data(contentsOf: url) else { return nil }
            return (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])?.first
        }
    }()
    private static var cache: [String: CTFont] = [:]
    private static let wght = 0x7767_6874  // 'wght'

    static func jakarta(size: Double, weight: Double, tabular: Bool = false) -> CTFont {
        let key = "\(size)/\(weight)/\(tabular)"
        if let f = cache[key] { return f }
        let font: CTFont
        if let base = descriptors.first {
            var attrs: [CFString: Any] = [kCTFontVariationAttribute: [wght: weight]]
            if tabular { attrs[kCTFontFeatureSettingsAttribute] = [[kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1]] }
            if descriptors.count > 1 { attrs[kCTFontCascadeListAttribute] = Array(descriptors.dropFirst()) }
            let d = CTFontDescriptorCreateCopyWithAttributes(base, attrs as CFDictionary)
            font = CTFontCreateWithFontDescriptor(d, size, nil)
        } else {
            font = NSFont.systemFont(ofSize: size, weight: weight >= 600 ? .semibold : .medium) as CTFont
        }
        cache[key] = font
        return font
    }
}
