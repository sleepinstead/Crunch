import AppKit

// Keyboard shortcuts people can change (Settings › Shortcuts). One list of commands: the menu bar,
// the key handler, tooltips, menus and the Shortcuts pop-up all read their keys from here.

/// A key with its modifiers, as "cs:z" (c ⌘, s ⇧, a ⌥, t ⌃; then the key).
struct KeyCombo: Hashable {
    var key: String
    var mods: Mods

    struct Mods: OptionSet, Hashable {
        let rawValue: Int
        static let control = Mods(rawValue: 1), option = Mods(rawValue: 2), shift = Mods(rawValue: 4), command = Mods(rawValue: 8)

        init(rawValue: Int) { self.rawValue = rawValue }
        init(_ f: NSEvent.ModifierFlags) {
            var m: Mods = []
            if f.contains(.control) { m.insert(.control) }
            if f.contains(.option) { m.insert(.option) }
            if f.contains(.shift) { m.insert(.shift) }
            if f.contains(.command) { m.insert(.command) }
            self = m
        }
        var flags: NSEvent.ModifierFlags {
            var f: NSEvent.ModifierFlags = []
            if contains(.control) { f.insert(.control) }
            if contains(.option) { f.insert(.option) }
            if contains(.shift) { f.insert(.shift) }
            if contains(.command) { f.insert(.command) }
            return f
        }
        /// In the order Apple's menus show them.
        var symbols: String { (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "") }
    }

    init(_ key: String, _ mods: Mods) { self.key = key; self.mods = mods }

    init?(stored: String) {
        guard let colon = stored.firstIndex(of: ":") else { return nil }
        let key = String(stored[stored.index(after: colon)...])
        guard key.count == 1 || Self.named[key] != nil, key != " " else { return nil }
        var m: Mods = []
        for ch in stored[..<colon] {
            switch ch {
            case "c": m.insert(.command)
            case "s": m.insert(.shift)
            case "a": m.insert(.option)
            case "t": m.insert(.control)
            default: return nil
            }
        }
        self.init(key, m)
    }

    var stored: String {
        (mods.contains(.command) ? "c" : "") + (mods.contains(.shift) ? "s" : "") + (mods.contains(.option) ? "a" : "") + (mods.contains(.control) ? "t" : "") + ":" + key
    }

    /// Keys with a name rather than a character: what they show, and their menu character.
    private static let named: [String: (show: String, menu: Int)] = {
        var n: [String: (String, Int)] = [
            "left": ("←", NSLeftArrowFunctionKey), "right": ("→", NSRightArrowFunctionKey), "up": ("↑", NSUpArrowFunctionKey), "down": ("↓", NSDownArrowFunctionKey),
            "home": ("↖", NSHomeFunctionKey), "end": ("↘", NSEndFunctionKey), "pageup": ("⇞", NSPageUpFunctionKey), "pagedown": ("⇟", NSPageDownFunctionKey),
            "delete": ("⌫", 8), "forwarddelete": ("⌦", NSDeleteFunctionKey), "return": ("↩", 13), "enter": ("⌤", 3), "tab": ("⇥", 9), "escape": ("⎋", 27), "space": ("Space", 32),
        ]
        for i in 1...12 { n["f\(i)"] = ("F\(i)", NSF1FunctionKey + i - 1) }
        return n
    }()

    private static let codes: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        51: "delete", 117: "forwarddelete", 36: "return", 76: "enter", 48: "tab", 53: "escape", 49: "space",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]
    /// The number row, whatever the keyboard layout puts on it.
    private static let digits: [UInt16: String] = [18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0"]
    /// Letters by position, for layouts that type another script (Cyrillic, Greek, Hebrew…).
    private static let letters: [UInt16: String] = [
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j", 40: "k", 37: "l", 46: "m", 45: "n", 31: "o", 35: "p", 12: "q",
        15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
        33: "[", 30: "]", 24: "=", 27: "-", 43: ",", 47: ".", 44: "/", 41: ";", 39: "'", 42: "\\", 50: "`",
    ]

    /// What an event presses. A symbol made with Shift is the symbol itself ("?", not ⇧/); digits
    /// and letters keep Shift as a modifier (⇧1, ⇧R).
    init?(event e: NSEvent) {
        var m = Mods(e.modifierFlags)
        if let n = Self.codes[e.keyCode] { self.init(n, m); return }
        if let d = Self.digits[e.keyCode] { self.init(d, m); return }
        var base = (e.characters(byApplyingModifiers: []) ?? e.charactersIgnoringModifiers ?? "").lowercased()
        // Another script: use the key's Latin place. Accented Latin letters stay themselves.
        if let u = base.unicodeScalars.first, u.value > 0x24F, let l = Self.letters[e.keyCode] { base = l }
        guard base.count == 1, let ch = base.unicodeScalars.first, ch.value > 32, ch.value != 127 else { return nil }
        if m.contains(.shift), !CharacterSet.alphanumerics.contains(ch),
           let shifted = e.characters(byApplyingModifiers: .shift), shifted.count == 1, shifted != base {
            base = shifted
            m.remove(.shift)
        }
        self.init(base, m)
    }

    /// Whether an event presses this. Symbols also match by what is typed, so "?" or "-" work on
    /// keyboards that put them elsewhere.
    func matches(_ e: NSEvent) -> Bool {
        if KeyCombo(event: e) == self { return true }
        guard key.count == 1, let u = key.unicodeScalars.first, !CharacterSet.alphanumerics.contains(u) else { return false }
        return e.charactersIgnoringModifiers == key && Mods(e.modifierFlags).subtracting(.shift) == mods.subtracting(.shift)
    }

    var label: String { mods.symbols + (Self.named[key]?.show ?? key.uppercased()) }

    /// For a menu item: ⌘ shortcuts only (a bare key in the menu bar would fire while typing).
    var menuKey: String? {
        guard mods.contains(.command) else { return nil }
        if let n = Self.named[key] { return UnicodeScalar(n.menu).map { String(Character($0)) } }
        return key
    }

    var isArrow: Bool { ["left", "right", "up", "down"].contains(key) }

    /// Keys that keep their meaning: who has them, or nil when the combination is free to use.
    var reservedFor: String? {
        if ["escape", "tab"].contains(key) { return "moving around Crunch" }
        let plain = mods.subtracting(.shift).isEmpty
        if plain {
            switch key {
            case "space": return "panning the canvas"
            case "return", "enter": return "editing text"
            case "delete", "forwarddelete": return "deleting"
            case _ where isArrow: return "moving layers"
            default: break
            }
        }
        if key == "space" { return "macOS" }
        let mac: [String: String] = [
            "c:q": "Quit", "c:h": "Hide Crunch", "ca:h": "Hide Others", "c:w": "Close Window", "ca:w": "Close All", "c:m": "Minimize", "ct:f": "Full Screen",
            "c:z": "Undo", "cs:z": "Redo", "c:y": "Redo", "c:x": "Cut", "c:c": "Copy", "c:v": "Paste", "c:a": "Select All",
            "c:?": "Help", "c:`": "switching windows", "c:~": "switching windows",
        ]
        return mac[stored]
    }
}

/// A command with a shortcut of its own.
struct ShortcutCommand: Identifiable, Hashable {
    let id: String
    let group: String
    let title: String
    let detail: String
    let defaults: [KeyCombo]

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// Its key in the library's settings.
    var settingKey: String { "key" + id.prefix(1).uppercased() + id.dropFirst() }

    private init(_ group: String, _ id: String, _ title: String, _ detail: String, _ keys: String...) {
        self.group = group
        self.id = id
        self.title = title
        self.detail = detail
        defaults = keys.compactMap(KeyCombo.init(stored:))
    }

    static let all: [ShortcutCommand] = [
        .init("Crunch", "settings", "Settings…", "Open Crunch’s settings.", "c:,"),
        .init("Crunch", "checkUpdates", "Check for Updates…", "See whether a newer Crunch is out."),

        .init("File", "newBoard", "New Canvas…", "Make a new canvas.", "c:n"),
        .init("File", "addImages", "Add Files…", "Choose images, videos or files on this Mac.", "c:o"),
        .init("File", "addFromURL", "Add Image from URL…", "Add an image from a web address.", "cs:u"),
        .init("File", "exportCanvas", "Export Canvas…", "Save the open canvas as a .crunch file.", "cs:e"),
        .init("File", "exportImage", "Export as PNG…", "Save a picture of the selection, or of the whole canvas."),
        .init("File", "exportPDF", "Export as PDF…", "Save the selection, or the whole canvas, as a PDF."),
        .init("File", "importBackup", "Import…", "Add the canvases in a .crunch file."),
        .init("File", "importFolder", "Import Library Folder…", "Add the canvases in another Crunch library."),
        .init("File", "revealLibrary", "Show Library in Finder", "Open the folder your library is in."),

        .init("Arrange", "addText", "Add Text", "Pick up the text tool, then click the canvas.", ":t"),
        .init("Arrange", "addNote", "Add Sticky Note", "Put a sticky note on the canvas.", ":n"),
        .init("Arrange", "addShape", "Add Shape", "Choose a shape to put on the canvas.", ":s"),
        .init("Arrange", "duplicate", "Duplicate", "Copy the selected layers.", "c:d"),
        .init("Arrange", "group", "Group", "Group the selected layers.", "c:g"),
        .init("Arrange", "ungroup", "Ungroup", "Take the selected group apart.", "cs:g"),
        .init("Arrange", "bringToFront", "Bring to Front", "Move the selected layers above the rest.", ":]"),
        .init("Arrange", "sendToBack", "Send to Back", "Move the selected layers below the rest.", ":["),
        .init("Arrange", "rotate90", "Rotate 90°", "Turn the selected layers a quarter clockwise.", "s:r"),
        .init("Arrange", "lock", "Lock or Unlock", "Keep the selected layers where they are.", "cs:l"),
        .init("Arrange", "hide", "Hide or Show", "Hide the selected layers.", "cs:h"),

        .init("Align", "alignLeft", "Align Left", "Line up left edges.", "a:a"),
        .init("Align", "alignHCenter", "Align Horizontal Centers", "Line up centers, side to side.", "a:h"),
        .init("Align", "alignRight", "Align Right", "Line up right edges.", "a:d"),
        .init("Align", "alignTop", "Align Top", "Line up top edges.", "a:w"),
        .init("Align", "alignVCenter", "Align Vertical Centers", "Line up centers, top to bottom.", "a:v"),
        .init("Align", "alignBottom", "Align Bottom", "Line up bottom edges.", "a:s"),
        .init("Align", "distributeH", "Distribute Horizontally", "Space layers evenly, side to side.", "sa:h"),
        .init("Align", "distributeV", "Distribute Vertically", "Space layers evenly, top to bottom.", "sa:v"),

        .init("View", "home", "Home", "Go to the page with all your canvases.", "c:up"),
        .init("View", "search", "Search Canvases", "Find a canvas by name on the home page.", "c:f"),
        .init("View", "present", "Present", "Show the canvas full screen with nothing else. Escape stops.", "cs:p"),
        .init("View", "toggleSidebar", "Show or Hide Sidebar", "Open or close the sidebar.", "c:s"),
        .init("View", "zoomIn", "Zoom In", "Make the canvas larger.", "c:=", ":=", "c:+", ":+"),
        .init("View", "zoomOut", "Zoom Out", "Make the canvas smaller.", "c:-", ":-"),
        .init("View", "actualSize", "Actual Size", "Zoom to 100%.", "c:0", "s:0"),
        .init("View", "zoomToFit", "Zoom to Fit", "Show everything on the canvas.", "s:1"),
        .init("View", "recentlyDeleted", "Recently Deleted", "Open or close Recently deleted."),

        .init("Canvases", "renameBoard", "Canvas Settings…", "Change the open canvas’s name and look.", ":f2"),
    ] + (1...9).map { .init("Canvases", "board\($0)", "Open Canvas \($0)", "Open canvas \($0) on the home page.", "a:\($0)") } + [
        .init("Help", "welcomeTour", "Welcome Tour", "See the tour again."),
        .init("Help", "shortcuts", "Keyboard Shortcuts", "Show or hide the list of shortcuts.", ":?"),
        .init("Help", "contact", "Contact Crunch…", "Ask, report a bug or share an idea."),
    ]

    static let groups = ["Crunch", "File", "Arrange", "Align", "View", "Canvases", "Help"]
    static let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static subscript(_ id: String) -> ShortcutCommand { byId[id]! }
}

/// Every command's keys: the defaults, with the ones people changed.
struct Shortcuts: Equatable {
    /// Only the commands that differ from their defaults (an empty list: no shortcut).
    private(set) var custom: [String: [KeyCombo]] = [:]

    init() {}

    /// From the library's settings; anything invalid keeps its default.
    init(raw: [String: Any]) {
        for c in ShortcutCommand.all {
            guard let s = raw[c.settingKey] as? String else { continue }
            let keys = Self.parse(s)
            if let keys, keys != c.defaults { custom[c.id] = keys }
        }
        // A combination belongs to one command: if two claim it, the first keeps it.
        var taken = Set<KeyCombo>()
        for c in ShortcutCommand.all.sorted(by: { (custom[$0.id] != nil ? 0 : 1) < (custom[$1.id] != nil ? 0 : 1) }) {
            let mine = keys(c)
            let free = mine.filter { !taken.contains($0) }
            if free != mine { custom[c.id] = free }
            taken.formUnion(free)
        }
    }

    private static func parse(_ s: String) -> [KeyCombo]? {
        let parts = s.split(separator: " ").map(String.init)
        let keys = parts.compactMap(KeyCombo.init(stored:)).filter { $0.reservedFor == nil }
        return keys.count == parts.count ? keys : nil
    }

    func keys(_ c: ShortcutCommand) -> [KeyCombo] { custom[c.id] ?? c.defaults }
    func isCustom(_ c: ShortcutCommand) -> Bool { custom[c.id] != nil }
    /// The command's first shortcut, as shown in tooltips and menus.
    func label(_ id: String) -> String? { keys(ShortcutCommand[id]).first?.label }

    func owner(of k: KeyCombo) -> ShortcutCommand? { ShortcutCommand.all.first { keys($0).contains(k) } }
    func command(for e: NSEvent) -> (command: ShortcutCommand, key: KeyCombo)? {
        // An exact press wins over a symbol matched by what it types.
        if let k = KeyCombo(event: e), let c = owner(of: k) { return (c, k) }
        for c in ShortcutCommand.all { if let k = keys(c).first(where: { $0.matches(e) }) { return (c, k) } }
        return nil
    }

    mutating func set(_ c: ShortcutCommand, _ keys: [KeyCombo]) {
        if keys == c.defaults { custom[c.id] = nil } else { custom[c.id] = keys }
    }

    /// What to save for a command: its keys, or null for its defaults.
    func saved(_ c: ShortcutCommand) -> Any { custom[c.id].map { $0.map(\.stored).joined(separator: " ") } ?? NSNull() }

    /// The one of a command's keys its menu item shows.
    func menuKey(_ c: ShortcutCommand) -> KeyCombo? { keys(c).first { $0.menuKey != nil } }
}

extension AppModel {
    /// Change some commands' shortcuts: applied at once, and saved with the settings.
    func setShortcuts(_ changes: [(ShortcutCommand, [KeyCombo])]) {
        var next = settings.shortcuts
        for (c, keys) in changes { next.set(c, keys) }
        let patch = Dictionary(changes.map { ($0.0.settingKey, next.saved($0.0)) }, uniquingKeysWith: { _, b in b })
        change(patch) { $0.shortcuts = next }
        AppMenu.apply(next)
    }

    func key(_ id: String) -> String? { settings.shortcuts.label(id) }

    /// Run a command from its shortcut.
    func run(_ c: ShortcutCommand) {
        func send(_ s: Selector) { if canRun(s) { NSApp.sendAction(s, to: NSApp.delegate, from: nil) } }
        func align(_ mode: String) { if !liveSelection.isEmpty { cmd("align", ["mode": mode]) } }
        typealias A = AppDelegate
        switch c.id {
        case "settings": send(#selector(A.openSettings(_:)))
        case "checkUpdates": send(#selector(A.checkForUpdates(_:)))
        case "newBoard": send(#selector(A.newBoard(_:)))
        case "addImages": send(#selector(A.addImages(_:)))
        case "addFromURL": send(#selector(A.addFromURL(_:)))
        case "exportCanvas": send(#selector(A.exportCanvas(_:)))
        case "exportImage": send(#selector(A.exportImage(_:)))
        case "exportPDF": send(#selector(A.exportPDF(_:)))
        case "present": send(#selector(A.present(_:)))
        case "importBackup": send(#selector(A.importBackup(_:)))
        case "importFolder": send(#selector(A.importFolder(_:)))
        case "revealLibrary": send(#selector(A.revealLibrary(_:)))
        case "addText": cmd("textTool")
        case "addNote": cmd("addNote")
        case "addShape": send(#selector(A.addShape(_:)))
        case "duplicate": cmd("duplicate")
        case "group": cmd("group")
        case "ungroup": cmd("ungroup")
        case "bringToFront": cmd("restack", ["where": "front"])
        case "sendToBack": cmd("restack", ["where": "back"])
        case "rotate90": cmd("rotate", ["by": 90.0])
        case "lock": cmd("toggleFlag", ["flag": "locked"])
        case "hide": cmd("toggleFlag", ["flag": "hidden"])
        case "alignLeft": align("left")
        case "alignHCenter": align("hcenter")
        case "alignRight": align("right")
        case "alignTop": align("top")
        case "alignVCenter": align("vcenter")
        case "alignBottom": align("bottom")
        case "distributeH": align("dx")
        case "distributeV": align("dy")
        case "toggleSidebar": send(#selector(A.toggleSidebar(_:)))
        case "zoomIn": cmd("zoomBy", ["value": 1.25])
        case "zoomOut": cmd("zoomBy", ["value": 0.8])
        case "actualSize": cmd("zoomTo", ["value": 1.0])
        case "zoomToFit": cmd("zoomToFit")
        case "recentlyDeleted": toggle(panel: "trash")
        case "home": send(#selector(A.goHome(_:)))
        case "search":
            if !home { goHome() }
            homeSearchFocus += 1
        case "renameBoard": send(#selector(A.canvasSettings(_:)))
        case "welcomeTour": send(#selector(A.showTour(_:)))
        case "shortcuts": showKeys.toggle()
        case "contact": openContact()
        default:
            if c.id.hasPrefix("board"), let n = Int(c.id.dropFirst(5)), n <= projects.count { open(board: recent[n - 1].id) }
        }
    }
}
