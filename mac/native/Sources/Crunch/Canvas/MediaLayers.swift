import AppKit
import AVFoundation
import QuartzCore

/// A video: its poster (as an image is drawn: corners, shadow), a play mark, and, while the pointer
/// is over it, the video itself playing muted on a loop.
final class VideoItemLayer: ImageItemLayer {
    private let badge = StillLayer()
    private let glyph = CAShapeLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var playerLayer: AVPlayerLayer?
    private var ready: NSKeyValueObservation?
    private(set) var playing = false

    override init(item: CanvasItem) {
        super.init(item: item)
        badge.backgroundColor = CGColor(gray: 0, alpha: 0.45)
        glyph.fillColor = CGColor(gray: 1, alpha: 1)
        glyph.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]
        badge.addSublayer(glyph)
        addSublayer(badge)
        layoutBadge()
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        super.update(new)
        layoutBadge()
        if let pl = playerLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pl.frame = bounds
            matchCorners(pl)
            CATransaction.commit()
        }
    }

    override func layoutShape() {
        super.layoutShape()
        if let pl = playerLayer { matchCorners(pl) }
    }

    /// The play mark: a dark round badge with a triangle, sized with the video.
    private func layoutBadge() {
        let s = min(56, max(20, min(bounds.width, bounds.height) * 0.2))
        badge.frame = CGRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s)
        badge.cornerRadius = s / 2
        let t = s * 0.36
        let p = CGMutablePath()
        // A triangle pointing right, nudged right so it looks centred.
        p.move(to: CGPoint(x: s / 2 - t * 0.38, y: s / 2 - t / 2))
        p.addLine(to: CGPoint(x: s / 2 + t * 0.62, y: s / 2))
        p.addLine(to: CGPoint(x: s / 2 - t * 0.38, y: s / 2 + t / 2))
        p.closeSubpath()
        glyph.frame = CGRect(x: 0, y: 0, width: s, height: s)
        glyph.path = p
        badge.isHidden = playing
    }

    private func matchCorners(_ pl: AVPlayerLayer) {
        if let m = picture.mask as? CAShapeLayer {
            let mm = CAShapeLayer()
            mm.path = m.path
            pl.mask = mm
            pl.cornerRadius = 0
        } else {
            pl.mask = nil
            pl.cornerRadius = picture.cornerRadius
            pl.masksToBounds = picture.masksToBounds
        }
    }

    /// Start playing (muted, looped) where it is on the canvas.
    func play() {
        guard !playing, let url = ImageStore.shared.fileURL(item.src), FileManager.default.fileExists(atPath: url.path) else { return }
        playing = true
        let template = AVPlayerItem(url: url)
        let p = AVQueuePlayer()
        p.isMuted = true
        p.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: p, templateItem: template)
        let pl = AVPlayerLayer(player: p)
        pl.videoGravity = .resizeAspectFill
        pl.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "contents": NSNull()]
        pl.frame = bounds
        matchCorners(pl)
        // Shown only once it has a frame, so the poster doesn't flash away.
        pl.opacity = 0
        insertSublayer(pl, above: picture)
        playerLayer = pl
        player = p
        ready = pl.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] l, _ in
            guard l.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                guard let self, self.playerLayer === l else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                l.opacity = 1
                self.badge.isHidden = true
                CATransaction.commit()
            }
        }
        p.play()
    }

    func stop() {
        guard playing else { return }
        playing = false
        ready = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer?.removeFromSuperlayer()
        badge.isHidden = false
        CATransaction.commit()
        playerLayer = nil
    }

    override func removeFromSuperlayer() {
        stop()
        super.removeFromSuperlayer()
    }

    /// No poster yet (it was added before previews, or making one failed): make it now.
    override func noPicture() {
        guard let url = ImageStore.shared.fileURL(item.src), FileManager.default.fileExists(atPath: url.path) else { return }
        let src = item.src
        Media.makePreview(assetId: item.assetId, file: url, video: true) { [weak self] _, image in
            guard let self, self.item.src == src, let image else { return }
            self.showMade(image)
        }
    }
}

/// A file: a card with its preview (or its Finder icon), its name, and its type and size. Drawn at
/// the resolution it is shown, like a note.
final class FileItemLayer: ItemLayer {
    private let card = Card()
    private var preview: CGImage?
    private var drawnScale: CGFloat = 0
    private var loading = ""

    private final class Card: StillLayer {
        weak var owner: FileItemLayer?
        override func draw(in ctx: CGContext) { owner?.drawCard(in: ctx) }
    }

    override init(item: CanvasItem) {
        super.init(item: item)
        shadowColor = .black
        shadowOpacity = 0.1
        shadowRadius = 6
        shadowOffset = CGSize(width: 0, height: 3)
        card.owner = self
        card.isOpaque = false
        card.needsDisplayOnBoundsChange = true
        addSublayer(card)
        update(item)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func update(_ new: CanvasItem) {
        let old = item
        super.update(new)
        card.frame = bounds
        let r = FileCard.radius * new.w / FileCard.size.width
        shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        if new.fileName != old.fileName || new.fileBytes != old.fileBytes || new.src != old.src { card.setNeedsDisplay() }
        if new.pictureSrc != old.pictureSrc { preview = nil; loading = "" }
    }

    override func refresh(zoom: Double, screenScale: Double, settled: Bool) {
        let ideal = screenScale * max(1, pow(2, ceil(log2(max(zoom, 0.01)))))
        let cap = 4096 / max(1, max(item.w, item.h))
        let scale = CGFloat(min(ideal, max(screenScale, cap)))
        if scale != drawnScale, settled || scale > drawnScale {
            drawnScale = scale
            card.contentsScale = scale
            card.setNeedsDisplay()
        }
        loadPreview()
    }

    private func loadPreview() {
        guard preview == nil else { return }
        let src = item.pictureSrc.isEmpty ? Media.made[item.assetId] ?? "" : item.pictureSrc
        if src.isEmpty {
            // No preview kept yet: make one (once), or the icon stands in.
            guard loading.isEmpty, let url = ImageStore.shared.fileURL(item.src), FileManager.default.fileExists(atPath: url.path) else { return }
            loading = "making"
            let wanted = item.src
            Media.makePreview(assetId: item.assetId, file: url, video: false) { [weak self] _, image in
                guard let self, self.item.src == wanted, let image else { return }
                self.preview = image
                self.card.setNeedsDisplay()
            }
            return
        }
        guard loading != src else { return }
        loading = src
        ImageStore.shared.load(src, size: 512, animated: false, wanted: { [weak self] in self?.superlayer != nil }) { [weak self] pic in
            guard let self, self.loading == src, let pic else { return }
            self.preview = pic.still
            self.card.setNeedsDisplay()
        }
    }

    private func drawCard(in ctx: CGContext) {
        ctx.saveGState()
        if !card.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: item.h)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.scaleBy(x: item.w / FileCard.size.width, y: item.h / FileCard.size.height)
        FileCard.draw(item, preview: preview, in: ctx)
        ctx.restoreGState()
    }
}
