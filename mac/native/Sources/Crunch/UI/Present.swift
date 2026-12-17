import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    // MARK: Present

    /// The canvas alone, full screen: no sidebar, dock or logo. Escape (or leaving full screen) stops.
    func present() {
        if presenting { endPresent(); return }
        guard !home, let w = window else { return }
        dismissTransient()
        panel = nil
        cancelPeek()
        sidebarPeek = false
        sidebarOpen = false
        canvas.finishEdit()
        cmd("select", ["ids": [String]()])
        presentWentFullScreen = !w.styleMask.contains(.fullScreen)
        if presentWentFullScreen { w.toggleFullScreen(nil) }
        withAnimation(Ease.standard(0.2, motion: motion)) { presenting = true }
        presentObserver = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.presenting == true { self?.endPresent(leaveFullScreen: false) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (presentWentFullScreen ? 0.8 : 0.1)) { [weak self] in
            if self?.presenting == true { self?.cmd("zoomToFit") }
        }
    }

    func endPresent(leaveFullScreen: Bool = true) {
        guard presenting else { return }
        if let o = presentObserver { NotificationCenter.default.removeObserver(o); presentObserver = nil }
        withAnimation(Ease.standard(0.2, motion: motion)) { presenting = false }
        if leaveFullScreen, presentWentFullScreen, let w = window, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
        presentWentFullScreen = false
    }

    // MARK: Pictures

    /// The selection, or the whole canvas, as a PNG (at twice its size) or a PDF.
    func exportPicture(pdf: Bool) {
        guard !home, let w = window, let board = active?.board else { return }
        canvas.finishEdit()
        let sel = selectedItems
        let items = (sel.isEmpty ? self.items : sel).filter { !$0.isHidden }.sorted { $0.z < $1.z }
        guard let bounds = Geo.boundsOf(items) else { toast("Nothing to export"); return }
        let name = active?.name ?? "Canvas"
        let panel = NSSavePanel()
        panel.title = pdf ? "Export as PDF" : "Export as PNG"
        panel.allowedContentTypes = [pdf ? .pdf : .png]
        panel.nameFieldStringValue = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines)).joined(separator: "-")
        panel.canCreateDirectories = true
        let radius = settings.imageRadius, shadow = settings.imageShadow
        panel.beginSheetModal(for: w) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            Task {
                // Decoding the images is the slow part: off the main thread.
                let pictures = await Task.detached(priority: .userInitiated) { Pictures.decode(items, pdf: pdf, bounds: bounds) }.value
                guard let self else { return }
                let ok = Pictures.write(board: board, items: items, bounds: bounds, pictures: pictures, radius: radius, shadow: shadow, pdf: pdf, to: url)
                if ok { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { self.toast("Export failed", error: true) }
            }
        }
    }
}

enum Pictures {
    private static func area(_ b: CGRect) -> CGRect { b.insetBy(dx: -48, dy: -48) }
    /// PNGs at twice the size, up to 8000 pixels along the longer side.
    private static func scale(_ size: CGSize, pdf: Bool) -> Double { pdf ? 1 : min(2, 8000 / max(size.width, size.height)) }

    static func decode(_ items: [CanvasItem], pdf: Bool, bounds: CGRect) -> [String: CGImage] {
        let k = max(scale(area(bounds).size, pdf: pdf), 2)
        var pictures: [String: CGImage] = [:]
        for it in items where !it.pictureSrc.isEmpty && pictures[it.pictureSrc] == nil {
            pictures[it.pictureSrc] = ImageStore.shared.still(it.pictureSrc, size: ImageStore.bucket(for: max(it.w, it.h) * k))
        }
        return pictures
    }

    /// Draws the layers with a margin round them into a PNG or PDF file.
    @MainActor
    static func write(board: Board, items: [CanvasItem], bounds b: CGRect, pictures: [String: CGImage], radius: Double, shadow: Bool, pdf: Bool, to url: URL) -> Bool {
        let area = area(b)
        let size = CGSize(width: area.width.rounded(.up), height: area.height.rounded(.up))
        let fit = BoardView(x: -area.minX, y: -area.minY, zoom: 1)
        let scale = scale(size, pdf: pdf)
        if pdf {
            var box = CGRect(origin: .zero, size: size)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
            ctx.beginPDFPage(nil)
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            CanvasPreviews.paint(ctx, size: size, board, items, pictures: pictures, fit: fit, radius: radius, shadow: shadow, pixels: 1)
            ctx.endPDFPage()
            ctx.closePDF()
            return true
        }
        let pw = Int((size.width * scale).rounded()), ph = Int((size.height * scale).rounded())
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        CanvasPreviews.paint(ctx, size: size, board, items, pictures: pictures, fit: fit, radius: radius, shadow: shadow, pixels: scale)
        guard let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest)
    }
}
