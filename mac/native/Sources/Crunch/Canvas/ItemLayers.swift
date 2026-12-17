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

/// An image: its bitmap at the resolution it is drawn, rounded corners and an optional shadow.
/// Videos draw the same way (their poster), with more on top (VideoItemLayer).
class ImageItemLayer: ItemLayer {
    let picture = StillLayer()
    private let softShadow = StillLayer()  // 0 1px 2px rgba(0,0,0,.08)
    private var loadedSize = 0
    private var requested = 0
    private var animatedShown = false
    /// The corners and shadow in Settings, for an image without its own.
    private var usualRadius = 0.0
    private var usualShadow = false
    /// Corners that differ from each other.
    private var cornerMask: CAShapeLayer?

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
        let srcChanged = new.pictureSrc != item.pictureSrc
        super.update(new)
        picture.frame = bounds
        softShadow.frame = bounds
        if srcChanged {
            picture.contents = nil
            picture.removeAllAnimations()
            loadedSize = 0
            requested = 0
        }
        layoutShape()
    }

    override func appearance(radius: Double, shadow: Bool, dark: Bool) {
        usualRadius = radius
        usualShadow = shadow
        layoutShape()
    }

    func layoutShape() {
        let radii = item.radii(usualRadius)
        if radii.allSatisfy({ $0 == radii[0] }) {
            if cornerMask != nil { picture.mask = nil; cornerMask = nil }
            picture.cornerRadius = min(radii[0], min(bounds.width, bounds.height) / 2)
            picture.masksToBounds = radii[0] > 0
        } else {
            let m = cornerMask ?? CAShapeLayer()
            m.actions = ["path": NSNull()]
            m.path = .rounded(CGRect(origin: .zero, size: bounds.size), radii)
            if cornerMask == nil { cornerMask = m; picture.mask = m }
            picture.cornerRadius = 0
        }
        let shadowOn = item.shadow ?? usualShadow
        // 0 10px 28px -10px rgba(0,0,0,.28): the spread shrinks the shape by 10 on every side.
        if shadowOn {
            let inner = bounds.insetBy(dx: min(10, bounds.width / 2), dy: min(10, bounds.height / 2))
            shadowPath = .rounded(inner, radii)
            shadowOffset = CGSize(width: 0, height: 10)
            shadowRadius = 14
            shadowOpacity = 0.28
            softShadow.shadowPath = .rounded(bounds, radii)
            softShadow.shadowOpacity = 0.08
        } else {
            shadowOpacity = 0
            shadowPath = nil
            softShadow.shadowOpacity = 0
            softShadow.shadowPath = nil
        }
    }

    private var mayAnimate: Bool {
        guard item.isImage else { return false }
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
        // Always from the original: previews stored by Crunch 1.x can be blank, and ImageIO
        // reads the original at the size needed anyway. (A video draws its poster.)
        let src = item.isImage ? item.src : (item.pictureSrc.isEmpty ? Media.made[item.assetId] ?? "" : item.pictureSrc)
        if src.isEmpty { return noPicture() }
        requested = want
        let size = want
        let wantedSrc = item.pictureSrc
        ImageStore.shared.load(src, size: size, animated: animate, priority: loadedSize == 0 ? .high : .normal,
                               wanted: { [weak self] in self?.superlayer != nil && self?.requested == size && self?.item.pictureSrc == wantedSrc }) { [weak self] pic in
            guard let self, self.requested == size, self.item.pictureSrc == wantedSrc else { return }
            guard let pic else {
                if self.loadedSize == 0 { self.loadedSize = -1 }  // unreadable: keep the grey box
                return
            }
            self.show(pic, size: size, animate: animate)
        }
    }

    /// There is no picture to load yet (a video whose poster isn't made).
    func noPicture() {}

    /// A picture made here (a video's poster, just made): shown until the library's is loaded.
    func showMade(_ image: CGImage) {
        picture.contents = image
        picture.backgroundColor = nil
        loadedSize = 1
        requested = 1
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

/// A text note, drawn in its font at the resolution it is shown. The layer is the note's box (what
/// selection and snapping use); the glyphs are drawn on a larger layer inside it, so descenders,
/// accents and italic overhangs aren't cut off at the box's edge.
final class TextItemLayer: ItemLayer {
    private var dark = false
    private var drawnScale: CGFloat = 0
    private let ink = InkLayer()

    private final class InkLayer: StillLayer {
        weak var owner: TextItemLayer?
        override func draw(in ctx: CGContext) { owner?.drawText(in: ctx) }
    }

    override init(item: CanvasItem) {
        super.init(item: item)
        isOpaque = false
        ink.owner = self
        ink.isOpaque = false
        ink.needsDisplayOnBoundsChange = true
        addSublayer(ink)
        update(item)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// The room around the box the glyphs may use.
    private var pad: Double { (item.fontSize ?? 24) * 0.6 }

    override func update(_ new: CanvasItem) {
        let changed = new.text != item.text || new.fontSize != item.fontSize || new.fontWeight != item.fontWeight || new.fontFamily != item.fontFamily || new.color != item.color
        super.update(new)
        let p = pad
        ink.frame = CGRect(x: -p, y: -p, width: new.w + 2 * p, height: new.h + 2 * p)
        if changed { ink.setNeedsDisplay() }
    }

    override func appearance(radius: Double, shadow: Bool, dark: Bool) {
        if dark != self.dark {
            self.dark = dark
            ink.setNeedsDisplay()
        }
    }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        // Redraw sharp for the current zoom (in steps, so a pinch doesn't redraw every frame),
        // never bigger than 4096 px on a side.
        let ideal = screenScale * max(1, pow(2, ceil(log2(max(zoom, 0.01)))))
        let cap = 4096 / max(1, max(item.w, item.h) + 2 * pad)
        let scale = CGFloat(min(ideal, max(screenScale, cap)))
        if scale != drawnScale, settled || scale > drawnScale {
            drawnScale = scale
            ink.contentsScale = scale
            ink.setNeedsDisplay()
        }
    }

    fileprivate func drawText(in ctx: CGContext) {
        ctx.saveGState()
        // The layer's drawing space may have y up; the text is placed from the top.
        if !ink.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: ink.bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: pad, y: pad)
        Self.draw(item, dark: dark, in: ctx)
        ctx.restoreGState()
    }

    /// The text from its box's top left corner, y down.
    static func draw(_ item: CanvasItem, dark: Bool, in ctx: CGContext) {
        let size = item.fontSize ?? 24
        let weight = item.fontWeight ?? 500
        let color: CGColor = item.color.map { Colors.cg($0) } ?? (dark ? Colors.cg("#EDEDEC") : Colors.cg("#191919"))
        let font = Fonts.text(size: size, weight: weight, family: item.fontFamily)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .kern: -0.01 * size,
        ]
        let lineHeight = 1.25 * size
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let halfLeading = (lineHeight - (ascent + descent)) / 2
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let lines = (item.text ?? "").components(separatedBy: "\n")
        for (i, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            ctx.textPosition = CGPoint(x: 0, y: Double(i) * lineHeight + halfLeading + ascent)
            CTLineDraw(line, ctx)
        }
        ctx.restoreGState()
    }
}

enum Fonts {
    private static let descriptors: [CTFontDescriptor] = {
        let dir = Bundle.main.resourceURL?.appendingPathComponent("fonts", isDirectory: true)
        let files = ["plus-jakarta-sans-latin-wght-normal.woff2", "plus-jakarta-sans-latin-ext-wght-normal.woff2"]
        return files.compactMap { name in
            guard let url = dir?.appendingPathComponent(name), let data = try? Data(contentsOf: url) else { return nil }
            return (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])?.first
        }
    }()
    private static func bundled(_ file: String) -> CTFontDescriptor? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("fonts/\(file)"),
              let data = try? Data(contentsOf: url) else { return nil }
        return (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])?.first
    }
    private static let instrumentSerif = bundled("instrument-serif-regular.ttf")
    private static let shadowsIntoLight = bundled("shadows-into-light.ttf")
    private static var cache: [String: CTFont] = [:]
    private static let wght = 0x7767_6874  // 'wght'

    /// The typefaces a text layer can use: one from each category. Plus Jakarta Sans, Instrument
    /// Serif and Shadows Into Light are bundled; SF Mono and Didot ship with macOS.
    static let families: [(id: String?, name: String, category: String)] = [
        (nil, "Plus Jakarta Sans", "Sans serif"),
        ("serif", "Instrument Serif", "Serif"),
        ("mono", "SF Mono", "Monospace"),
        ("display", "Didot", "Display"),
        ("hand", "Shadows Into Light", "Handwriting"),
    ]
    static func familyName(_ id: String?) -> String { families.first { $0.id == id }?.name ?? families[0].name }
    /// The name in tight spaces (the sidebar's font button).
    static func shortName(_ id: String?) -> String { id == nil ? "Jakarta Sans" : familyName(id) }

    /// A text layer's font: its family at the size and weight (families without that weight use
    /// their nearest one).
    static func text(size: Double, weight: Double, family: String?) -> CTFont {
        guard let family else { return jakarta(size: size, weight: weight) }
        let key = "\(family)/\(size)/\(weight)"
        if let f = cache[key] { return f }
        let w = NSFont.Weight(nsWeight(weight))
        var font: NSFont?
        switch family {
        case "serif":
            // Bundled (one weight; SIL Open Font License: fonts/OFL-instrument-serif.txt).
            font = instrumentSerif.map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont }
        case "mono":
            font = NSFont.monospacedSystemFont(ofSize: size, weight: w)
        case "display":
            font = NSFont(name: weight >= 600 ? "Didot-Bold" : "Didot", size: size)
        case "hand":
            // Bundled (one weight; SIL Open Font License: fonts/OFL-shadows-into-light.txt).
            font = shadowsIntoLight.map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont }
        default: break
        }
        let out = (font as CTFont?) ?? jakarta(size: size, weight: weight)
        remember(key, out)
        return out
    }
    /// Fonts are cached per size, and the text editor asks for one at every zoom level: keep the
    /// cache from growing without end.
    private static func remember(_ key: String, _ font: CTFont) {
        if cache.count > 256 { cache.removeAll(keepingCapacity: true) }
        cache[key] = font
    }
    /// Families that come in one weight: the weight control doesn't apply to them.
    static func hasWeights(_ id: String?) -> Bool { !["serif", "hand"].contains(id ?? "") }

    private static func nsWeight(_ w: Double) -> CGFloat {
        switch w { case ..<350: return NSFont.Weight.light.rawValue; case ..<450: return NSFont.Weight.regular.rawValue
        case ..<550: return NSFont.Weight.medium.rawValue; case ..<650: return NSFont.Weight.semibold.rawValue; default: return NSFont.Weight.bold.rawValue }
    }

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
        remember(key, font)
        return font
    }
}
