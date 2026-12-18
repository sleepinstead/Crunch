import AppKit
import AVFoundation
import QuickLookThumbnailing
import Quartz
import UniformTypeIdentifiers

// Videos and other files on the canvas: measuring and previewing them as they come in, the
// previews saved beside them in the library, and opening them (in their app, or in Quick Look).

enum Media {
    /// The largest video or file the library keeps (the core refuses anything bigger).
    static let maxBytes: Int64 = 2 * 1024 * 1024 * 1024

    /// Is this file one of the videos Crunch plays (MP4, QuickTime, M4V)?
    static func isVideo(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .mpeg4Movie) || t.conforms(to: .quickTimeMovie) || t.conforms(to: .appleProtectedMPEG4Video)
            || t.identifier == "com.apple.m4v-video"
    }

    static func byteCount(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    /// A video's picture size as it plays (rotation applied).
    static func videoSize(_ url: URL) async -> CGSize? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let r = CGRect(origin: .zero, size: size).applying(transform)
        let out = CGSize(width: abs(r.width), height: abs(r.height))
        return out.width >= 1 && out.height >= 1 ? out : nil
    }

    /// A still from a video, a second in (or its first frame if it's shorter), at most 1024 px.
    static func poster(_ url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1024, height: 1024)
        let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let at = CMTime(seconds: duration > 2 ? 1 : 0, preferredTimescale: 600)
        return try? await gen.image(at: at).image
    }

    /// A file's Quick Look preview (a PDF's first page, a document's thumbnail), at most 512 px;
    /// nil when it has none beyond its icon.
    static func filePreview(_ url: URL) async -> CGImage? {
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 512, height: 512), scale: 1, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req).cgImage
    }

    /// A preview as the library keeps them: PNG, at most 1024 px and 2 MB (JPEG when that is too big).
    static func encode(_ image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        if let png = rep.representation(using: .png, properties: [:]), png.count < 1_900_000 { return png }
        for q in [0.85, 0.7, 0.5] {
            if let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: q]), jpg.count < 1_900_000 { return jpg }
        }
        return nil
    }

    /// Make and save the preview of a video or file the library has no preview for yet. Called back
    /// on the main thread with its `/files/thumbs/…` path and the picture.
    static func makePreview(assetId: String, file: URL, video: Bool, done: @escaping (String?, CGImage?) -> Void) {
        let key = assetId
        // One try each while the app runs: a damaged video, or a type with no preview, isn't decoded again.
        if making.contains(key) || failed.contains(key) { return }
        making.insert(key)
        Task {
            let image = video ? await poster(file) : await filePreview(file)
            var saved: String?
            if let image, let data = encode(image) { saved = try? await LibraryAPI.putThumb(assetId, data) }
            let path = saved
            await MainActor.run {
                Media.making.remove(key)
                if let path { Media.made[assetId] = path }
                if image == nil { Media.failed.insert(key) }
                done(path, image)
            }
        }
    }
    private static var making = Set<String>()  // main thread only
    private static var failed = Set<String>()  // main thread only
    /// Previews made since the canvas loaded, by asset (its layers' `thumb` is only filled on reload).
    static var made: [String: String] = [:]  // main thread only

    // MARK: Opening

    /// A copy of a video or file under its own name, for opening, Quick Look and copying: the
    /// library's file keeps its content name, and must not be changed by another app.
    static func namedCopy(_ it: CanvasItem) -> URL? {
        guard let src = ImageStore.shared.fileURL(it.src), FileManager.default.fileExists(atPath: src.path) else { return nil }
        let name = displayName(it)
        let hash = src.deletingPathExtension().lastPathComponent
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Crunch Open", isDirectory: true).appendingPathComponent(hash, isDirectory: true)
        let dest = dir.appendingPathComponent(name)
        if let a = byteCount(dest), a == byteCount(src) { return dest }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
            return dest
        } catch { return nil }
    }

    /// What a video or file is called: its own name, or one made from its type.
    static func displayName(_ it: CanvasItem) -> String {
        if let n = it.fileName, !n.isEmpty, !n.contains("/") { return n }
        let ext = (it.src as NSString).pathExtension
        return (it.isVideo ? "Video" : "File") + (ext.isEmpty || ext == "bin" ? "" : ".\(ext)")
    }

    /// The file's type and size, as the file card shows them: "PDF · 2.4 MB".
    static func detail(_ it: CanvasItem) -> String {
        let ext = (displayName(it) as NSString).pathExtension
        let kind = ext.isEmpty ? (it.isVideo ? "Video" : "File") : ext.uppercased()
        guard let b = it.fileBytes, b > 0 else { return kind }
        return "\(kind) · \(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file))"
    }

    static func open(_ it: CanvasItem) {
        guard let u = namedCopy(it) else { return }
        NSWorkspace.shared.open(u)
    }

    static func quickLook(_ items: [CanvasItem]) {
        let urls = items.compactMap(namedCopy)
        guard !urls.isEmpty else { return }
        QuickLook.shared.show(urls)
    }
}

/// The Quick Look panel for videos and files (the main window hands it this data source).
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()
    private(set) var urls: [URL] = []

    func show(_ urls: [URL]) {
        self.urls = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
        panel.currentPreviewItemIndex = 0
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { urls[index] as NSURL }
}

/// The card a file is drawn as: its preview (or its Finder icon), its name, and its type and size.
/// Drawn at this size and scaled with the layer.
enum FileCard {
    static let size = CGSize(width: 240, height: 300)
    static let radius = 14.0
    private static let pad: CGFloat = 14
    private static let label: CGFloat = 64

    /// The card from its top left corner, y down, at 240 × 300 (the caller scales).
    static func draw(_ it: CanvasItem, preview: CGImage?, in ctx: CGContext) {
        let card = CGRect(origin: .zero, size: size)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        // The preview area, grey behind a preview that doesn't fill it.
        let area = CGRect(x: pad, y: pad, width: size.width - pad * 2, height: size.height - pad * 2 - label)
        ctx.addPath(CGPath(roundedRect: area, cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.setFillColor(CGColor(gray: 0.955, alpha: 1))
        ctx.fillPath()
        if let words = opening(it) {
            // A text file: its first lines, big enough to read.
            text(words, font: Fonts.text(size: 11, weight: 500, family: nil), color: CGColor(gray: 0.24, alpha: 1),
                 in: area.insetBy(dx: 10, dy: 10), lines: Int((area.height - 20) / (11 * 1.3)), ctx: ctx)
        } else if let preview {
            drawFitted(preview, in: area.insetBy(dx: 6, dy: 6), ctx: ctx)
        } else if let icon = icon(it) {
            let s = min(area.width, area.height) * 0.62
            drawFitted(icon, in: CGRect(x: area.midX - s / 2, y: area.midY - s / 2, width: s, height: s), ctx: ctx)
        }
        // Name (two lines at most) and type · size.
        let nameRect = CGRect(x: pad + 2, y: area.maxY + 10, width: size.width - pad * 2 - 4, height: 40)
        text(Media.displayName(it), font: Fonts.text(size: 14, weight: 600, family: nil), color: CGColor(gray: 0.1, alpha: 1), in: nameRect, lines: 2, ctx: ctx)
        let detailRect = CGRect(x: pad + 2, y: size.height - pad - 14, width: size.width - pad * 2 - 4, height: 16)
        text(Media.detail(it), font: Fonts.text(size: 12, weight: 500, family: nil), color: CGColor(gray: 0.46, alpha: 1), in: detailRect, lines: 1, ctx: ctx)
        // A hairline edge, so a white card shows on a white canvas.
        ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 0.25, dy: 0.25), cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.12))
        ctx.setLineWidth(0.5)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// A CGImage drawn into a rect (y down) keeping its proportions, centred.
    static func drawFitted(_ img: CGImage, in r: CGRect, ctx: CGContext, fill: Bool = false) {
        let iw = Double(img.width), ih = Double(img.height)
        guard iw > 0, ih > 0 else { return }
        let k = fill ? max(r.width / iw, r.height / ih) : min(r.width / iw, r.height / ih)
        let w = iw * k, h = ih * k
        let dest = CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: dest.minX, y: dest.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(origin: .zero, size: dest.size))
        ctx.restoreGState()
    }

    private static func text(_ s: String, font: CTFont, color: CGColor, in r: CGRect, lines: Int, ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let a = NSAttributedString(string: s, attributes: attrs)
        let setter = CTTypesetterCreateWithAttributedString(a)
        let size = CTFontGetSize(font), lineH = size * 1.3
        var at = 0, row = 0
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        while at < a.length, row < lines {
            var n = CTTypesetterSuggestLineBreak(setter, at, r.width)
            if n <= 0 { n = 1 }
            var line = CTTypesetterCreateLine(setter, CFRange(location: at, length: min(n, a.length - at)))
            let last = row == lines - 1 && at + n < a.length
            if last {
                // The rest, cut short with an ellipsis.
                let rest = CTTypesetterCreateLine(setter, CFRange(location: at, length: a.length - at))
                let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
                line = CTLineCreateTruncatedLine(rest, r.width, .middle, dots) ?? line
            }
            ctx.textPosition = CGPoint(x: r.minX, y: r.minY + Double(row) * lineH + CTFontGetAscent(font))
            CTLineDraw(line, ctx)
            at += n
            row += 1
        }
        ctx.restoreGState()
    }

    /// A text file's opening (the first 1,200 characters, spaces tidied), or nil for any other file.
    static func opening(_ it: CanvasItem) -> String? {
        guard it.isFile else { return nil }
        let ext = (Media.displayName(it) as NSString).pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext), type.conforms(to: .text), !type.conforms(to: .rtf), !type.conforms(to: .pdf) else { return nil }
        let key = it.src as NSString
        if let c = openings.object(forKey: key) { return c as String }
        guard let url = ImageStore.shared.fileURL(it.src), let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 4096)) ?? Data()
        var s = String(decoding: data, as: UTF8.self)
        s = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    ")
        let trimmed = String(s.prefix(1200)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        openings.setObject(trimmed as NSString, forKey: key)
        return trimmed
    }
    private static let openings = NSCache<NSString, NSString>()

    /// The Finder icon for the file's type.
    static func icon(_ it: CanvasItem) -> CGImage? {
        let ext = (Media.displayName(it) as NSString).pathExtension
        let type = UTType(filenameExtension: ext) ?? .data
        let key = type.identifier as NSString
        if let c = icons.object(forKey: key) { return (c as! CGImage) }
        let img = NSWorkspace.shared.icon(for: type)
        var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        icons.setObject(cg, forKey: key)
        return cg
    }
    private static let icons = NSCache<NSString, AnyObject>()
}
