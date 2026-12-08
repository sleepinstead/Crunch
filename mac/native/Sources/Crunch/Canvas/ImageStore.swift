import AppKit
import ImageIO

/// Decoded images for the canvas, made with ImageIO at the size they are drawn (never the full
/// original unless it is shown that big), off the main thread, and cached by size.
final class ImageStore {
    static let shared = ImageStore()

    /// A decoded picture: one frame, or every frame of an animated GIF with its timing.
    final class Picture {
        let frames: [CGImage]
        let duration: Double  // seconds for one loop (0 for a still image)
        let keyTimes: [NSNumber]
        let cost: Int
        init(frames: [CGImage], duration: Double, keyTimes: [NSNumber]) {
            self.frames = frames
            self.duration = duration
            self.keyTimes = keyTimes
            cost = frames.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        }
        var still: CGImage { frames[0] }
        var animated: Bool { frames.count > 1 }
    }

    /// Sizes images are decoded at (longest side, pixels). The canvas asks for the smallest that
    /// is sharp on screen.
    static let buckets = [128, 256, 512, 1024, 2048, 4096]
    static func bucket(for pixels: Double) -> Int {
        buckets.first { Double($0) >= pixels } ?? buckets.last!
    }

    private let cache = NSCache<NSString, Picture>()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        q.qualityOfService = .userInitiated
        q.name = "Crunch image decoding"
        return q
    }()
    private var waiting: [String: [(Picture?) -> Void]] = [:]  // main thread only

    init() {
        cache.totalCostLimit = 1_200 * 1024 * 1024
    }

    var imagesDir: URL? { Core.dataDir?.appendingPathComponent("images", isDirectory: true) }

    /// `/files/<name>` or `/files/thumbs/<name>` → the file on disk.
    func fileURL(_ src: String) -> URL? {
        guard src.hasPrefix("/files/"), let dir = imagesDir else { return nil }
        let rel = String(src.dropFirst("/files/".count))
        guard !rel.isEmpty, !rel.contains(".."), !rel.hasPrefix("/") else { return nil }
        return dir.appendingPathComponent(rel)
    }

    func cached(_ src: String, size: Int, animated: Bool) -> Picture? {
        cache.object(forKey: key(src, size, animated) as NSString)
    }

    private func key(_ src: String, _ size: Int, _ animated: Bool) -> String { "\(src)#\(size)\(animated ? "a" : "")" }

    /// Decodes `src` with its longest side at most `size` pixels and calls back on the main thread.
    /// `wanted` is checked just before decoding, so work for layers that left the screen is skipped.
    func load(_ src: String, size: Int, animated: Bool, priority: Operation.QueuePriority = .normal, wanted: @escaping () -> Bool, done: @escaping (Picture?) -> Void) {
        let k = key(src, size, animated)
        if let p = cache.object(forKey: k as NSString) { return done(p) }
        if waiting[k] != nil { waiting[k]!.append(done); return }
        waiting[k] = [done]
        let op = BlockOperation { [weak self] in
            guard let self else { return }
            var stillWanted = true
            DispatchQueue.main.sync { stillWanted = wanted() }
            let picture = stillWanted ? self.decode(src, size: size, animated: animated) : nil
            DispatchQueue.main.async {
                if let picture { self.cache.setObject(picture, forKey: k as NSString, cost: picture.cost) }
                let calls = self.waiting.removeValue(forKey: k) ?? []
                calls.forEach { $0(picture) }
            }
        }
        op.queuePriority = priority
        queue.addOperation(op)
    }

    /// A still picture, decoded here and now (off the main thread) or from the cache.
    func still(_ src: String, size: Int) -> CGImage? {
        let k = key(src, size, false) as NSString
        if let p = cache.object(forKey: k) { return p.still }
        guard let p = decode(src, size: size, animated: false) else { return nil }
        cache.setObject(p, forKey: k, cost: p.cost)
        return p.still
    }

    private func decode(_ src: String, size: Int, animated: Bool) -> Picture? {
        guard let url = fileURL(src) else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return fallback(url, size: size)
        }
        let count = CGImageSourceGetCount(source)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        if animated, count > 1 {
            var frames: [CGImage] = []
            var delays: [Double] = []
            for i in 0..<count {
                guard let f = CGImageSourceCreateThumbnailAtIndex(source, i, opts as CFDictionary) else { continue }
                frames.append(f)
                delays.append(Self.delay(source, i))
            }
            if frames.count > 1 {
                let total = delays.reduce(0, +)
                var t = 0.0
                let times = delays.map { d -> NSNumber in defer { t += d }; return NSNumber(value: t / total) }
                return Picture(frames: frames, duration: total, keyTimes: times)
            }
        }
        guard let img = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return fallback(url, size: size) }
        return Picture(frames: [img], duration: 0, keyTimes: [])
    }

    /// Formats ImageIO can't read (an SVG, for example): let AppKit draw it at the size needed.
    private func fallback(_ url: URL, size: Int) -> Picture? {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
        let k = Double(size) / max(image.size.width, image.size.height)
        let w = max(1, Int((image.size.width * k).rounded())), h = max(1, Int((image.size.height * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage().map { Picture(frames: [$0], duration: 0, keyTimes: []) }
    }

    /// A frame's delay, as browsers play it (very short delays count as 0.1 s).
    private static func delay(_ source: CGImageSource, _ i: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
        let dict = (props?[kCGImagePropertyGIFDictionary] ?? props?[kCGImagePropertyPNGDictionary] ?? props?[kCGImagePropertyWebPDictionary]) as? [CFString: Any]
        let d = (dict?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (dict?[kCGImagePropertyGIFDelayTime] as? Double)
            ?? (dict?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
            ?? (dict?[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
            ?? 0.1
        return d < 0.011 ? 0.1 : d
    }
}
