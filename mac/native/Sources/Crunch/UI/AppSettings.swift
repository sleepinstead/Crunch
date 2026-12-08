import Foundation

/// Settings stored in the library: defaults, and invalid values discarded.
struct AppSettings: Equatable {
    var imageRadius = 0.0          // 0, 4, 10 (world px)
    var imageShadow = false
    var imageGap = "normal"        // tight | normal | loose
    var imageSize = "medium"       // small | medium | large
    var wheel = "pan"              // pan | zoom
    var showName = true
    var fadeDock = true
    var newPattern = "dots"
    var newColor = "#FFFFFF"
    var snapping = true
    var snapSpacing = true
    var showSizeLabel = true
    var pasteAt = "cursor"         // cursor | center
    var preferOriginal = true
    var textSize = "medium"        // small | medium | large
    var uiTheme = "auto"           // auto | light | dark
    var reduceMotion = "system"    // system | on
    var motionSpeed = "snappy"     // snappy | normal | relaxed
    var trashDays = 0              // 0 (never), 30, 90
    var sidebarEdge = "narrow"     // off | narrow | wide: the hover strip that brings the sidebar out
    var skippedVersion = ""
    var autoUpdate = true          // download new versions in the background, then offer to restart
    var accent = ""                // "" (Crunch blue) or #RRGGBB
    var shortcuts = Shortcuts()

    static let gapPx: [String: Double] = ["tight": 8, "normal": 20, "loose": 44]
    static let sizeScale: [String: Double] = ["small": 0.65, "medium": 1, "large": 1.45]
    static let textSizePx: [String: Double] = ["small": 16, "medium": 24, "large": 40]
    /// How far in from the window's left edge the pointer brings the sidebar out (0: never).
    static let sidebarEdgePx: [String: Double] = ["off": 0, "narrow": 8, "wide": 28]
    static let motionScale: [String: Double] = ["snappy": 1, "normal": 1.6, "relaxed": 2.4]

    init() {}

    /// Merge stored values over the defaults, discarding anything invalid.
    init(raw: [String: Any]) {
        func oneOf<T: Equatable>(_ k: String, _ opts: [T], _ d: T) -> T { (raw[k] as? T).flatMap { opts.contains($0) ? $0 : nil } ?? d }
        func bool(_ k: String, _ d: Bool) -> Bool { raw[k] as? Bool ?? d }
        let d = AppSettings()
        imageRadius = (raw["imageRadius"] as? Double).flatMap { [0, 4, 10].contains($0) ? $0 : nil } ?? d.imageRadius
        imageShadow = bool("imageShadow", d.imageShadow)
        imageGap = oneOf("imageGap", ["tight", "normal", "loose"], d.imageGap)
        imageSize = oneOf("imageSize", ["small", "medium", "large"], d.imageSize)
        wheel = oneOf("wheel", ["pan", "zoom"], d.wheel)
        showName = bool("showName", d.showName)
        autoUpdate = bool("autoUpdate", d.autoUpdate)
        fadeDock = bool("fadeDock", d.fadeDock)
        newPattern = oneOf("newPattern", ["dots", "grid", "plain"], d.newPattern)
        if let c = raw["newColor"] as? String, c.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil { newColor = c }
        snapping = bool("snapping", d.snapping)
        snapSpacing = bool("snapSpacing", d.snapSpacing)
        showSizeLabel = bool("showSizeLabel", d.showSizeLabel)
        pasteAt = oneOf("pasteAt", ["cursor", "center"], d.pasteAt)
        preferOriginal = bool("preferOriginal", d.preferOriginal)
        textSize = oneOf("textSize", ["small", "medium", "large"], d.textSize)
        if let c = raw["accent"] as? String, c.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil { accent = c }
        shortcuts = Shortcuts(raw: raw)
        uiTheme = oneOf("uiTheme", ["auto", "light", "dark"], d.uiTheme)
        reduceMotion = oneOf("reduceMotion", ["system", "on"], d.reduceMotion)
        motionSpeed = oneOf("motionSpeed", ["snappy", "normal", "relaxed"], d.motionSpeed)
        sidebarEdge = oneOf("sidebarEdge", ["off", "narrow", "wide"], d.sidebarEdge)
        trashDays = (raw["trashDays"] as? Int).flatMap { [0, 30, 90].contains($0) ? $0 : nil } ?? d.trashDays
        if let v = raw["skippedVersion"] as? String, v.range(of: "^\\d+\\.\\d+\\.\\d+", options: .regularExpression) != nil { skippedVersion = v }
    }

    /// The canvas's view of these settings.
    var canvas: CanvasSettings {
        var c = CanvasSettings()
        c.imageRadius = imageRadius
        c.imageShadow = imageShadow
        c.wheel = wheel
        c.snapping = snapping
        c.snapSpacing = snapSpacing
        c.showSizeLabel = showSizeLabel
        c.gapPx = Self.gapPx[imageGap] ?? 20
        c.sizeScale = Self.sizeScale[imageSize] ?? 1
        c.textSizePx = Self.textSizePx[textSize] ?? 24
        c.reduceMotion = reduceMotion == "on"
        c.accent = accent
        return c
    }
}
