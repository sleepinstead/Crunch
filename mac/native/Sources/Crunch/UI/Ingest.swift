import AppKit
import UniformTypeIdentifiers

/// Something to add as an image: a file's bytes, a link (with the pasted bitmap
/// as a fallback if the download fails), or an image already in the library.
enum ImageSource {
    case file(Data, type: String, sourceUrl: String?)
    case url(String, fallback: (Data, String)?)
    case asset(String)
}

enum Ingest {
    static let assetAttr = "data-crunch-asset"
    private static let urlish = try! NSRegularExpression(pattern: "^(https?://\\S+|data:image/[^\\s]+)$", options: .caseInsensitive)

    /// What the canvas takes in a drop.
    static let dropTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, .URL, .tiff, .png, .html, .string, .init("public.jpeg"), .init("com.compuserve.gif"), .init("public.image"),
    ]

    /// What a paste or drop holds. Web images are preferred by link (original quality, GIFs keep
    /// playing), with the pasted bitmap kept as a fallback.

    static func sources(from pb: NSPasteboard, preferOriginal: Bool) -> [ImageSource] {
        var files: [(Data, String)] = []
        // Files (Finder).
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for u in urls {
                guard let type = UTType(filenameExtension: u.pathExtension), type.conforms(to: .image), let d = try? Data(contentsOf: u) else { continue }
                files.append((d, type.preferredMIMEType ?? "application/octet-stream"))
            }
        }
        // A bitmap (a copied image, a screenshot).
        if files.isEmpty {
            for (t, mime) in [(NSPasteboard.PasteboardType.png, "image/png"), (NSPasteboard.PasteboardType("public.jpeg"), "image/jpeg"),
                              (NSPasteboard.PasteboardType("com.compuserve.gif"), "image/gif"), (NSPasteboard.PasteboardType("org.webmproject.webp"), "image/webp")] {
                if let d = pb.data(forType: t) { files.append((d, mime)); break }
            }
            if files.isEmpty, let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                files.append((png, "image/png"))
            }
        }
        let html = pb.string(forType: .html) ?? ""
        var text = pb.string(forType: NSPasteboard.PasteboardType("public.url")) ?? ""
        if text.isEmpty { text = pb.string(forType: .string) ?? "" }
        return fromParts(files: files, html: html, text: text, preferOriginal: preferOriginal)
    }

    static func fromParts(files: [(Data, String)], html: String, text: String, preferOriginal: Bool) -> [ImageSource] {
        var imgSrcs: [String] = []
        var assetIds: [String] = []
        if !html.isEmpty {
            let tags = try! NSRegularExpression(pattern: "<img\\b[^>]*>", options: .caseInsensitive)
            let ns = html as NSString
            for m in tags.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: m.range)
                if let a = attr(tag, assetAttr) { assetIds.append(a); continue }
                if let src = absolute(bestFromSrcset(attr(tag, "srcset"))) ?? absolute(attr(tag, "src").map(decodeEntities)), !imgSrcs.contains(src) { imgSrcs.append(src) }
            }
        }
        // Copied from Crunch itself: reuse the stored file.
        if !assetIds.isEmpty { return assetIds.map { .asset($0) } }

        func asSource(_ u: String) -> ImageSource? {
            if u.hasPrefix("data:") { return dataURL(u).map { .file($0.0, type: $0.1, sourceUrl: nil) } }
            return .url(u, fallback: nil)
        }
        if !files.isEmpty {
            let web = imgSrcs.filter { !$0.hasPrefix("data:") }
            if files.count == 1, web.count == 1 {
                return preferOriginal ? [.url(web[0], fallback: files[0])] : [.file(files[0].0, type: files[0].1, sourceUrl: web[0])]
            }
            return files.map { .file($0.0, type: $0.1, sourceUrl: nil) }
        }
        if !imgSrcs.isEmpty { return imgSrcs.compactMap(asSource) }
        var seen = Set<String>()
        let urls = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { l in !l.isEmpty && !l.hasPrefix("#") && urlish.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil }
            .filter { seen.insert($0).inserted }
        return urls.compactMap(asSource)
    }

    private static func attr(_ tag: String, _ name: String) -> String? {
        let re = try! NSRegularExpression(pattern: "\\s\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", options: .caseInsensitive)
        let ns = tag as NSString
        guard let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for i in 2...4 where m.range(at: i).location != NSNotFound { return ns.substring(with: m.range(at: i)) }
        return nil
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func bestFromSrcset(_ srcset: String?) -> String? {
        guard let srcset else { return nil }
        var best: (url: String, score: Double)?
        for part in decodeEntities(srcset).components(separatedBy: ", ") {
            let bits = part.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
            guard let url = bits.first, !url.isEmpty else { continue }
            let desc = bits.count > 1 ? bits[1] : "1x"
            let score = (Double(desc.dropLast()) ?? 1) * (desc.hasSuffix("w") ? 1 : 1000)
            if best == nil || score > best!.score { best = (url, score) }
        }
        return best?.url
    }

    private static func absolute(_ u: String?) -> String? {
        guard let u else { return nil }
        if u.hasPrefix("data:image/") { return u }
        guard let url = URL(string: u), let s = url.scheme?.lowercased(), s == "http" || s == "https" else { return nil }
        return url.absoluteString
    }

    private static func dataURL(_ s: String) -> (Data, String)? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let head = s[s.index(s.startIndex, offsetBy: 5)..<comma]
        let mime = head.split(separator: ";").first.map(String.init) ?? "application/octet-stream"
        let body = String(s[s.index(after: comma)...])
        if head.hasSuffix(";base64") { return Data(base64Encoded: body).map { ($0, mime) } }
        return body.removingPercentEncoding?.data(using: .utf8).map { ($0, mime) }
    }

    static func resolve(_ s: ImageSource) async throws -> Asset {
        switch s {
        case .asset(let id): return try await LibraryAPI.asset(id)
        case .file(let d, let type, let src): return try await LibraryAPI.upload(d, type: type, sourceUrl: src)
        case .url(let u, let fallback):
            do { return try await LibraryAPI.assetFromURL(u) } catch {
                if let (d, type) = fallback { return try await LibraryAPI.upload(d, type: type, sourceUrl: u) }
                throw error
            }
        }
    }

    static func host(_ u: String) -> String {
        URL(string: u)?.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? "that link"
    }
}

extension AppModel {
    /// Add images: grey placeholders while they upload, then tidy rows at
    /// the chosen spot, selected, and scrolled into view.
    func ingest(_ sources: [ImageSource], at placement: Placement, exact: Bool = false) {
        guard !sources.isEmpty, let store = canvas.store else { return }
        let world: CGPoint? = {
            switch placement {
            case .cursor: return canvas.pointer.map(canvas.toWorld)
            case .center: return nil
            case .screen(let p): return canvas.toWorld(p)
            case .world(let w): return w
            }
        }()
        let id = UUID().uuidString
        canvas.addPlaceholders(id: id, count: sources.count, at: world, exact: exact)
        let view = canvas.view
        Task {
            var assets: [CanvasView.NewAsset] = []
            var errors: [String] = []
            await withTaskGroup(of: (Int, Result<Asset, Error>).self) { group in
                for (i, s) in sources.enumerated() {
                    group.addTask { do { return (i, .success(try await Ingest.resolve(s))) } catch { return (i, .failure(error)) } }
                }
                var results = Array(repeating: Result<Asset, Error>?.none, count: sources.count)
                for await (i, r) in group { results[i] = r }
                for (i, r) in results.enumerated() {
                    switch r {
                    case .success(let a)?: assets.append(.init(id: a.id, src: a.src, width: a.width, height: a.height, sourceUrl: a.sourceUrl))
                    case .failure(let e)?:
                        var whereFrom = ""
                        if case .url(let u, _) = sources[i] { whereFrom = " from \(Ingest.host(u))" }
                        errors.append("Couldn’t add image\(whereFrom) — \(e.localizedDescription)")
                    case nil: break
                    }
                }
            }
            canvas.removePlaceholders(id: id)
            if !errors.isEmpty { toast(errors.count > 1 ? "\(errors.count) images couldn’t be added. \(errors[0])" : errors[0], error: true) }
            // Another canvas may have been opened while uploading; the images go where they were added.
            guard !assets.isEmpty else { return }
            if canvas.store?.boardId == store.boardId {
                canvas.addAssets(assets, at: world, exact: exact)
            } else if projects.contains(where: { $0.id == store.boardId }) {
                canvas.addAssets(assets, at: world, exact: exact, left: store, view: view)
                Saver.shared.save([:]) { [weak self] _ in self?.refreshPreviews() }
            }
        }
    }

    /// ⌘V (or the menu's Paste).
    func paste(at placement: Placement? = nil, from pb: NSPasteboard = .general) {
        let sources = Ingest.sources(from: pb, preferOriginal: settings.preferOriginal)
        if sources.isEmpty {
            if placement != nil { toast("The clipboard has no image or image link") }
            else if pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { toast("Paste an image or an image link to add it") }
            return
        }
        ingest(sources, at: placement ?? (settings.pasteAt == "cursor" ? .cursor : .center))
    }

    /// Drop on the canvas: exactly where it was dropped.
    func drop(_ pb: NSPasteboard, at point: CGPoint) -> Bool {
        let sources = Ingest.sources(from: pb, preferOriginal: settings.preferOriginal)
        guard !sources.isEmpty else { toast("Nothing to add — drop images or image links"); return false }
        ingest(sources, at: .screen(point), exact: true)
        return true
    }

    func chooseUpload(at placement: Placement) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let self else { return }
            let sources: [ImageSource] = panel.urls.compactMap { u in
                guard let t = UTType(filenameExtension: u.pathExtension), let d = try? Data(contentsOf: u) else { return nil }
                return .file(d, type: t.preferredMIMEType ?? "application/octet-stream", sourceUrl: nil)
            }
            self.ingest(sources, at: placement)
        }
    }

    /// ⌘C on images: the files themselves, plus HTML that Crunch reads back as the same images.
    func copySelection(to pb: NSPasteboard = .general) {
        let sel = selectedItems.filter { !$0.isText && !$0.isLocked }.sorted { $0.z < $1.z }
        guard let last = sel.last else { return }
        let html = sel.map { "<img src=\"\(CanvasAPI.origin.absoluteString)\($0.src)\" \(Ingest.assetAttr)=\"\($0.assetId)\">" }.joined()
        pb.clearContents()
        var types: [NSPasteboard.PasteboardType] = [.html]
        let url = ImageStore.shared.fileURL(last.src)
        let data = url.flatMap { try? Data(contentsOf: $0) }
        let ext = url?.pathExtension.lowercased() ?? ""
        if data != nil { types.append(ext == "png" ? .png : .tiff) }
        pb.declareTypes(types, owner: nil)
        pb.setString(html, forType: .html)
        if let data {
            if ext == "png" { pb.setData(data, forType: .png) } else if let img = NSImage(data: data), let tiff = img.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        }
        toast(sel.count > 1 ? "Copied \(sel.count) images" : "Copied image")
    }

    func openImage(_ it: CanvasItem) {
        if let u = ImageStore.shared.fileURL(it.src) { NSWorkspace.shared.open(u) }
    }
}
