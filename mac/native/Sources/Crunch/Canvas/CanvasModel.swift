import CoreGraphics
import Foundation

/// The board's viewport: world point (0, 0) is drawn at (x, y) in the window, scaled by zoom.
struct BoardView: Codable, Equatable {
    var x: Double
    var y: Double
    var zoom: Double

    /// 10% to 400%, as in Freeform.
    static let minZoom = 0.1
    static let maxZoom = 4.0
    static func clamp(_ z: Double) -> Double { min(maxZoom, max(minZoom, z)) }
}

/// The board the canvas shows: its pattern, colour, density and saved view.
struct Board: Equatable {
    var id: String
    var pattern: String  // dots | grid | lines | plain
    var bgColor: String
    var density: Double
    /// How strong the pattern's marks are (1: as usual).
    var strength = 1.0
    var view: BoardView
}

/// The settings the canvas uses, already resolved to sizes (AppSettings.canvas).
struct CanvasSettings: Equatable {
    var imageRadius = 0.0
    var imageShadow = false
    /// What a mouse scroll wheel does: "pan" or "zoom". Trackpad scrolling always pans.
    var wheel = "pan"
    var snapping = true
    var snapSpacing = true
    var gapPx = 20.0
    var sizeScale = 1.0
    var textSizePx = 24.0
    var reduceMotion = false
    /// The accent colour: "" (Crunch blue) or #RRGGBB.
    var accent = ""
}

/// A layer on the board: every field the library stores for it, so it saves back unchanged.
struct CanvasItem: Codable, Equatable {
    var id: String
    var projectId: String
    var kind: String  // image | video | file | text
    var assetId: String
    var text: String?
    var fontSize: Double?
    var color: String?
    var fontWeight: Double?
    /// nil: the default sans. Otherwise one of `Fonts.families` (serif, mono, display, hand).
    var fontFamily: String? = nil
    /// A text layer drawn as a sticky note (Canvas/StickyNote.swift); nil for plain text.
    var note: NoteStyle? = nil
    /// A text layer drawn as a shape (Canvas/Shapes.swift); its text keeps `note`'s style.
    var shape: ShapeStyle? = nil
    /// An image's corner radii, clockwise from the top left; nil: as in Settings.
    var corners: [Double]? = nil
    /// Whether an image has a shadow; nil: as in Settings.
    var shadow: Bool? = nil
    var groupId: String?
    var name: String?
    var locked: Bool?
    var hidden: Bool?
    var opacity: Double?
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var z: Double
    var rotation: Double?
    var src: String
    var thumb: String?
    var naturalW: Double
    var naturalH: Double
    var sourceUrl: String?
    /// A video's or file's own name, size in bytes and type (from the library; not saved back).
    var fileName: String? = nil
    var fileBytes: Double? = nil
    var mime: String? = nil

    var isLocked: Bool { locked == true }
    var isHidden: Bool { hidden == true }
    /// Can be picked on the canvas.
    var selectable: Bool { !isLocked && !isHidden }

    var isText: Bool { kind == "text" }
    var isImage: Bool { kind == "image" }
    var isVideo: Bool { kind == "video" }
    var isFile: Bool { kind == "file" }
    /// The picture a layer shows: an image's own file, or a video's or file's preview ("" if none yet).
    var pictureSrc: String { isImage ? src : isText ? "" : thumb ?? "" }
    /// A sticky note.
    var isNote: Bool { isText && note != nil && shape == nil }
    var isShape: Bool { isText && shape != nil }
    /// A line or an arrow: a shape without text.
    var isLine: Bool { isShape && shape!.isLine }
    /// Text that wraps inside a box of its own size (a note or a shape), rather than plain text.
    var isBox: Bool { isText && (note != nil || shape != nil) }
    var degrees: Double { rotation ?? 0 }

    /// An image's corner radii, given the one in Settings.
    func radii(_ usual: Double) -> [Double] {
        if isText { return [0, 0, 0, 0] }
        if isFile { return Array(repeating: FileCard.radius * w / FileCard.size.width, count: 4) }
        return corners?.count == 4 ? corners! : [usual, usual, usual, usual]
    }

    /// Axis-aligned bounds, rotation included.
    var bounds: CGRect {
        let r = degrees * .pi / 180
        if r == 0 { return CGRect(x: x, y: y, width: w, height: h) }
        let c = abs(cos(r)), s = abs(sin(r))
        let bw = w * c + h * s, bh = w * s + h * c
        return CGRect(x: x + w / 2 - bw / 2, y: y + h / 2 - bh / 2, width: bw, height: bh)
    }
}

extension CGPath {
    /// A rectangle (y down) with a radius per corner, clockwise from the top left. Radii too big for
    /// a side shrink together until they fit, as in Figma.
    static func rounded(_ r: CGRect, _ radii: [Double]) -> CGPath {
        let p = CGMutablePath()
        guard r.width > 0, r.height > 0, radii.count == 4 else { p.addRect(r); return p }
        var k = 1.0
        for (a, b, side) in [(0, 1, r.width), (1, 2, r.height), (2, 3, r.width), (3, 0, r.height)] where radii[a] + radii[b] > side { k = min(k, side / (radii[a] + radii[b])) }
        let q = radii.map { CGFloat(max(0, $0 * k)) }
        p.move(to: CGPoint(x: r.minX + q[0], y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: q[1])
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: q[2])
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: q[3])
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: q[0])
        p.closeSubpath()
        return p
    }
}

enum Colors {
    /// `#rrggbb` → components 0…1.
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let n = Int(s, radix: 16) else { return nil }
        return (Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255)
    }

    static func cg(_ hex: String, alpha: Double = 1) -> CGColor {
        let (r, g, b) = rgb(hex) ?? (0.97, 0.97, 0.96)
        return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    private static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func lin(_ s: Double) -> Double { s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// Settings › Accent color, as used on a light or dark interface. A colour too close to the
    /// background to be seen on it (white on white) is darkened or lightened until it can be.
    static func accent(_ hex: String, dark: Bool) -> (Double, Double, Double) {
        guard var (r, g, b) = rgb(hex) else { return rgb(dark ? "#4A9FF0" : "#2383E2")! }
        let back = dark ? luminance(0x23 / 255.0, 0x23 / 255.0, 0x22 / 255.0) : 1
        for _ in 0..<40 {
            let l = luminance(r, g, b)
            if (max(l, back) + 0.05) / (min(l, back) + 0.05) >= 2 { break }
            let to = dark ? 1.0 : 0.0
            r += (to - r) * 0.05; g += (to - g) * 0.05; b += (to - b) * 0.05
        }
        return (r, g, b)
    }

    /// Relative luminance, 0 (black) to 1 (white); nil for a colour that isn't #RRGGBB.
    static func lum(_ hex: String) -> Double? { rgb(hex).map { luminance($0.0, $0.1, $0.2) } }

    /// Too close to a light (or dark) surface to be seen on it without an edge.
    static func faint(_ hex: String, onDark dark: Bool) -> Bool {
        guard let l = lum(hex) else { return false }
        return dark ? l < 0.05 : l > 0.75
    }

    /// Whether text or a mark on this colour should be black rather than white.
    static func wantsBlack(on c: (Double, Double, Double)) -> Bool { luminance(c.0, c.1, c.2) > 0.4 }

    /// Dark enough for light text and patterns.
    static func isDark(_ hex: String) -> Bool {
        guard let (r, g, b) = rgb(hex) else { return false }
        func lin(_ s: Double) -> Double { s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b) < 0.22
    }
}

/// The library server's JSON API for what the canvas reads and saves itself.
enum CanvasAPI {
    static var origin = URL(string: "http://127.0.0.1")!

    /// A board's layers and group names.
    static func board(_ id: String, done: @escaping ([CanvasItem]?, [String: String]?) -> Void) {
        struct G: Decodable { let id: String; let name: String }
        let group = DispatchGroup()
        var list: [CanvasItem]?
        var groups: [String: String]?
        group.enter()
        URLSession.shared.dataTask(with: origin.appendingPathComponent("api/projects/\(id)/items")) { data, response, _ in
            if ((response as? HTTPURLResponse)?.statusCode ?? 0) == 200, let data { list = try? JSONDecoder().decode([CanvasItem].self, from: data) }
            group.leave()
        }.resume()
        group.enter()
        URLSession.shared.dataTask(with: origin.appendingPathComponent("api/projects/\(id)/groups")) { data, response, _ in
            if ((response as? HTTPURLResponse)?.statusCode ?? 0) == 200, let data, let gs = try? JSONDecoder().decode([G].self, from: data) {
                groups = Dictionary(gs.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            }
            group.leave()
        }.resume()
        group.notify(queue: .main) { done(list, groups) }
    }

    private static func write(_ method: String, _ path: String, _ body: Data?) -> String? {
        var req = URLRequest(url: origin.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        req.timeoutInterval = 30
        let done = DispatchSemaphore(value: 0)
        var error: String?
        URLSession.shared.dataTask(with: req) { data, response, err in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let err { error = err.localizedDescription } else if !(200..<300).contains(status) {
                struct E: Decodable { let error: String }
                error = data.flatMap { try? JSONDecoder().decode(E.self, from: $0).error } ?? "the library answered \(status)"
            }
            done.signal()
        }.resume()
        done.wait()
        return error
    }

    /// Blocking writes, for the saving queue (never the main thread). nil when saved.
    static func syncPut(_ items: [CanvasItem]) -> String? {
        var out: String?
        for start in stride(from: 0, to: items.count, by: 5000) {
            let chunk = Array(items[start..<min(items.count, start + 5000)])
            out = write("PUT", "api/items", try? JSONEncoder().encode(chunk))
            if out != nil { break }
        }
        return out
    }
    static func syncDelete(_ ids: [String]) -> String? {
        write("DELETE", "api/items", try? JSONEncoder().encode(["ids": ids]))
    }

    static func saveGroup(id: String, name: String, board: String, done: @escaping (String?) -> Void) {
        let body = try? JSONSerialization.data(withJSONObject: [["id": id, "name": name, "projectId": board]])
        DispatchQueue.global(qos: .userInitiated).async {
            let e = write("PUT", "api/groups", body)
            DispatchQueue.main.async { done(e) }
        }
    }

    /// Change a canvas and block until it is saved (at most a second), for quitting.
    static func saveProject(_ id: String, _ patch: [String: Any]) {
        var req = URLRequest(url: origin.appendingPathComponent("api/projects/\(id)"))
        req.httpMethod = "PATCH"
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: patch)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 1)
    }

    /// `wait`: block until saved (at most a second), for quitting.
    static func saveView(board: String, view: BoardView, wait: Bool = false) {
        var req = URLRequest(url: origin.appendingPathComponent("api/projects/\(board)"))
        req.httpMethod = "PATCH"
        req.setValue("1", forHTTPHeaderField: "X-Crunch")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(["view": view])
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        if wait { _ = done.wait(timeout: .now() + 1) }
    }
}
