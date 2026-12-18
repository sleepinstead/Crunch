#if DEBUG
import AppKit

/// Debug builds only: drive the app from a script, for testing without touching the screen.
///
///     CRUNCH_SCRIPT=steps.txt CRUNCH_SNAP_DIR=out/ Crunch.app/Contents/MacOS/crunch
///
/// The window opens off-screen and the app never activates. Each line is one step; points are
/// in window coordinates from the top left. Events are queued like real ones, so key monitors,
/// menus and hit testing all run.
///
///     wait 0.5                  pause
///     snap name                 the window as name.png
///     state [label]             one JSON line with the app's state, on stdout
///     click x y [n] [mods]      press and release (n clicks; mods: cmd,shift,alt,ctrl)
///     move x y                  the pointer to a point on the canvas (hover)
///     rclick x y                right-click
///     drag x1 y1 x2 y2 [mods]   press, move in steps, release
///     scroll x y dx dy          scroll wheel
///     key code [chars] [mods]   key down and up (macOS key codes)
///     type text                 characters into whatever has the keyboard
///     menu Edit/Select All      a menu item by its path
///     cmd op [json]             a canvas command
///     model what [arg]          app actions: board N, panel name, tour on|off, sidebar on|off,
///                               settings key=value, pastefile path, dropfile path x y
///     window settings|main      which window the steps act on
///     front                     bring that window on screen and make it active
///     quit
@MainActor
enum TestScript {
    static var active: Bool { ProcessInfo.processInfo.environment["CRUNCH_SCRIPT"] != nil }

    static func run(_ w: MainWindow) {
        guard let path = ProcessInfo.processInfo.environment["CRUNCH_SCRIPT"],
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let steps = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        Task { @MainActor in
            for s in steps {
                print("> \(s)")
                fflush(stdout)
                await step(s, w)
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
    }

    /// The window the steps act on: Crunch's, or Settings ("window settings").
    private static var useSettings = false
    /// Settings is drawn in the main window now: every step acts there.
    private static func target(_ w: MainWindow) -> NSWindow { w.window }

    private static func step(_ line: String, _ w: MainWindow) async {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let args = Array(parts.dropFirst())
        func num(_ i: Int) -> CGFloat { i < args.count ? CGFloat(Double(args[i]) ?? 0) : 0 }
        func mods(_ s: String?) -> NSEvent.ModifierFlags {
            var f: NSEvent.ModifierFlags = []
            for m in (s ?? "").split(separator: ",") {
                switch m {
                case "cmd": f.insert(.command)
                case "shift": f.insert(.shift)
                case "alt": f.insert(.option)
                case "ctrl": f.insert(.control)
                default: break
                }
            }
            return f
        }
        let model = w.model
        let win = target(w)
        switch parts.first ?? "" {
        case "window": useSettings = args.first == "settings"
        case "front":  // really active, for looks and focus (comes onto the screen)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            win.center()
            win.makeKeyAndOrderFront(nil)
        case "wait": try? await Task.sleep(nanoseconds: UInt64(Double(num(0)) * 1e9))
        case "snap": snap(win, name: args.first ?? "snap")
        case "state": print("STATE \(args.joined(separator: " ")) \(state(model))")
        case "click":
            let n = args.count > 2 ? Int(args[2]) ?? 1 : 1
            for c in 1...max(1, n) { mouse(win, .leftMouseDown, num(0), num(1), clicks: c, mods: mods(args.count > 3 ? args[3] : nil)); mouse(win, .leftMouseUp, num(0), num(1), clicks: c, mods: mods(args.count > 3 ? args[3] : nil)) }
        case "move":  // the pointer over a point of the canvas (hover)
            model.canvas.updateHover(at: CGPoint(x: num(0), y: num(1)))
        case "rclick":
            mouse(win, .rightMouseDown, num(0), num(1))
            mouse(win, .rightMouseUp, num(0), num(1))
        case "drag":
            let f = mods(args.count > 4 ? args[4] : nil)
            mouse(win, .leftMouseDown, num(0), num(1), mods: f)
            for i in 1...12 {
                let t = CGFloat(i) / 12
                try? await Task.sleep(nanoseconds: 16_000_000)
                mouse(win, .leftMouseDragged, num(0) + (num(2) - num(0)) * t, num(1) + (num(3) - num(1)) * t, mods: f)
            }
            try? await Task.sleep(nanoseconds: 30_000_000)
            mouse(win, .leftMouseUp, num(2), num(3), mods: f)
        case "move": mouse(win, .mouseMoved, num(0), num(1))
        case "scroll":
            let p = winPoint(win, num(0), num(1))
            if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(num(3)), wheel2: Int32(num(2)), wheel3: 0) {
                cg.location = CGPoint(x: win.frame.minX + p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - (win.frame.minY + p.y))
                if let e = NSEvent(cgEvent: cg) { win.sendEvent(e) }
            }
        case "key":
            let code = UInt16(args.first ?? "0") ?? 0
            let chars = args.count > 1 && args[1] != "-" ? decode(args[1]) : ""
            key(win, code, chars, mods(args.count > 2 ? args[2] : nil))
        case "type":
            let text = parts.count > 1 ? String(line.dropFirst(5)) : ""
            for ch in text { key(win, 0, String(ch), []) }
        case "menu":
            let path = String(line.dropFirst(5)).split(separator: "/").map(String.init)
            var menu = NSApp.mainMenu
            var found: NSMenuItem?
            for (i, title) in path.enumerated() {
                found = menu?.items.first { $0.title == title }
                if i < path.count - 1 { menu = found?.submenu }
            }
            // The test window is never key, so walk its responder chain the way the menu would.
            guard let found, let action = found.action else { print("MENU MISSING \(path.joined(separator: "/"))"); break }
            var target: AnyObject? = found.target
            if target == nil {
                var r: NSResponder? = w.window.firstResponder
                while let cur = r, !cur.responds(to: action) { r = cur.nextResponder }
                target = r ?? (w.window.delegate?.responds(to: action) == true ? w.window.delegate : nil) ?? (NSApp.delegate?.responds(to: action) == true ? NSApp.delegate : nil)
            }
            guard let target else { print("MENU NO TARGET \(path.joined(separator: "/"))"); break }
            if let v = target as? NSMenuItemValidation, !v.validateMenuItem(found) { print("MENU DISABLED \(path.joined(separator: "/"))"); break }
            NSApp.sendAction(action, to: target, from: found)
        case "cmd":
            var a: [String: Any] = [:]
            if args.count > 1, let d = args.dropFirst().joined(separator: " ").data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { a = o }
            model.cmd(args.first ?? "", a)
        case "model": await modelStep(args, model, w)
        case "quit": NSApp.terminate(nil)
        default: print("UNKNOWN STEP \(line)")
        }
        fflush(stdout)
    }

    private static let clip = NSPasteboard(name: .init("crunch-test-clip"))

    private static func modelStep(_ args: [String], _ model: AppModel, _ w: MainWindow) async {
        let what = args.first ?? "", arg = args.count > 1 ? args[1] : ""
        switch what {
        case "board": if let n = Int(arg), n < model.projects.count { model.open(board: model.projects[n].id) }
        case "home": if arg == "off" { if let id = model.activeId { model.open(board: id) } } else { model.goHome() }
        case "panel": model.toggle(panel: arg)
        case "popover": model.popover = arg
        case "tour": model.tour = arg == "on"
        case "sidebar": model.sidebarOpen = arg == "on"
        case "pastefile", "dropfile":
            let pb = NSPasteboard(name: .init("crunch-test-\(UUID().uuidString)"))
            pb.clearContents()
            // pastefile takes any number of paths; dropfile one and a point.
            let paths = what == "pastefile" ? Array(args.dropFirst()) : [arg]
            pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
            if what == "pastefile" { model.paste(from: pb) } else {
                _ = model.drop(pb, at: CGPoint(x: Double(args.count > 2 ? args[2] : "400") ?? 400, y: Double(args.count > 3 ? args[3] : "300") ?? 300))
            }
            pb.releaseGlobally()
        case "hit":
            let x = CGFloat(Double(arg) ?? 0), y = CGFloat(Double(args.count > 2 ? args[2] : "0") ?? 0)
            if let v = w.window.contentView {
                let h = v.hitTest(NSPoint(x: x, y: v.bounds.height - y))
                var chain: [String] = []
                var cur: NSView? = h
                while let c = cur, chain.count < 6 { chain.append(String(describing: type(of: c))); cur = c.superview }
                print("HIT \(x),\(y) -> \(chain.joined(separator: " < "))")
                if let h {
                    func dump(_ v: NSView, _ d: Int) {
                        guard d < 5 else { return }
                        for sv in v.subviews { print(String(repeating: "  ", count: d) + "\(type(of: sv)) \(sv.frame) hidden=\(sv.isHidden)"); dump(sv, d + 1) }
                    }
                    dump(h, 1)
                }
            }
        case "views":
            func walk(_ v: NSView, _ d: Int) {
                let name = String(describing: type(of: v))
                if arg.isEmpty || name.contains(arg) {
                    let r = v.convert(v.bounds, to: nil)
                    print("VIEW \(String(repeating: " ", count: d))\(name) win=\(r) hidden=\(v.isHiddenOrHasHiddenAncestor) super=\(v.superview.map { String(describing: type(of: $0)) } ?? "-")")
                }
                v.subviews.forEach { walk($0, d + 1) }
            }
            if let c = w.window.contentView { walk(c, 0) }
        case "copypaste":
            // Copy the selection and paste it back, on a private pasteboard.
            let pb = NSPasteboard(name: .init("crunch-test-\(UUID().uuidString)"))
            model.copySelection(to: pb)
            print("PASTEBOARD \(pb.types?.map(\.rawValue) ?? [])")
            model.paste(at: .center, from: pb)
            pb.releaseGlobally()
        case "export":
            do { try await LibraryAPI.export(canvases: args.count > 2 ? args.dropFirst(2).map { model.projects[Int($0) ?? 0].id } : nil, to: URL(fileURLWithPath: arg)); print("EXPORTED \(arg)") } catch { print("EXPORT FAILED \(error)") }
        case "import":
            await model.importBackup(URL(fileURLWithPath: arg))
        case "ax":
            // What VoiceOver gets: role, label, value, selected; "UNLABELLED" flags a control with no name.
            // As VoiceOver does when it connects: SwiftUI builds its tree for assistive apps only.
            let me = AXUIElementCreateApplication(getpid())
            print("AXTRUST \(AXIsProcessTrusted()) set=\(AXUIElementSetAttributeValue(me, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue).rawValue)")
            try? await Task.sleep(nanoseconds: 800_000_000)
            func axWalk(_ el: AXUIElement, _ d: Int, _ n: inout Int) {
                guard d < 40, n < 800 else { return }
                func attr(_ k: String) -> Any? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, k as CFString, &v) == .success ? v : nil }
                let role = attr("AXRole") as? String ?? ""
                let name = (attr("AXDescription") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (attr("AXTitle") as? String) ?? ""
                let value = attr("AXValue").map { "\($0)" } ?? ""
                if ["AXButton", "AXCheckBox", "AXSlider", "AXRadioButton", "AXTextField", "AXPopUpButton", "AXRow", "AXTab"].contains(role) || (role == "AXGroup" && !name.isEmpty) {
                    n += 1
                    let extra = name.isEmpty ? " sub=\(attr("AXSubrole") as? String ?? "") pos=\(attr("AXPosition").map { "\($0)" }?.suffix(40) ?? "") help=\(attr("AXHelp") as? String ?? "")" : ""
                    print("AXE \(String(repeating: " ", count: min(d, 12)))\(role) \"\(name)\" \(value.prefix(30))\(name.isEmpty && role != "AXGroup" ? " UNLABELLED" : "")\(extra)")
                }
                for c in (attr("AXChildren") as? [AXUIElement]) ?? [] { axWalk(c, d + 1, &n) }
            }
            var n = 0
            axWalk(me, 0, &n)
            print("AXE total \(n)")
            var count = 0
            func walk(_ el: Any, _ d: Int) {
                guard d < 40, count < 600, let o = el as? NSAccessibilityProtocol else { return }
                let role = o.accessibilityRole()?.rawValue ?? ""
                let label = o.accessibilityLabel() ?? ""
                let title = o.accessibilityTitle() ?? ""
                let value = o.accessibilityValue().map { "\($0)" } ?? ""
                let interesting = ["AXButton", "AXCheckBox", "AXSlider", "AXRadioButton", "AXTextField", "AXStaticText", "AXGroup", "AXRow", "AXPopUpButton", "AXTabGroup"].contains(role)
                if interesting && !(role == "AXGroup" && label.isEmpty) {
                    count += 1
                    let name = label.isEmpty ? title : label
                    let flag = name.isEmpty && role != "AXStaticText" && role != "AXGroup" ? " UNLABELLED" : ""
                    print("AX \(String(repeating: " ", count: min(d, 12)))\(role) \"\(name)\" \(value.isEmpty ? "" : "= \(value)") \(o.isAccessibilitySelected() ? "[selected]" : "")\(flag)")
                }
                let kids = o.accessibilityChildren() ?? []
                for c in kids { walk(c, d + 1) }
                // Views the accessibility tree skips still hold the interface.
                if kids.isEmpty, let v = el as? NSView { for sv in v.subviews { walk(sv, d + 1) } }
            }
            if let c = w.window.contentView { walk(c, 0) }
        case "settings": model.openSettings(SettingsPage(rawValue: arg))
        case "mac": NSApp.appearance = NSAppearance(named: arg == "light" ? .aqua : .darkAqua)
        case "colorpanel": print("COLORPANEL open=\(NSColorPanel.shared.isVisible)"); NSColorPanel.shared.color = NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)
        case "bind": model.setShortcuts([(ShortcutCommand[arg], args.dropFirst(2).compactMap(KeyCombo.init(stored:)))])
        case "closesettings": model.closeSettings()
        case "contact": model.showContact()
        case "newboard": var d = CanvasDraft(settings: model.settings); d.name = arg; model.finish(d)
        case "copy": model.copySelection(to: clip)   // copy, then paste (pasteclip) after other steps
        case "pasteclip": model.paste(from: clip)
        case "cliptext": print("CLIPTEXT \(clip.string(forType: .string) ?? "-")")
        case "legal": model.settingsNav.legal = LegalText(rawValue: arg)  // legal licence|notices: the panel over Settings
        case "closemain": w.window.performClose(nil)
        case "menukeys":
            func walk(_ m: NSMenu) { for i in m.items { if !i.keyEquivalent.isEmpty { print("MENUKEY \(i.title) \(KeyCombo.Mods(i.keyEquivalentModifierMask).symbols)\(i.keyEquivalent)") }; i.submenu.map(walk) } }
            NSApp.mainMenu.map(walk)
        case "accent": model.change(["accent": arg]) { $0.accent = arg }
        case "keys": for c in ShortcutCommand.all { print("KEYS \(c.id) \(model.settings.shortcuts.keys(c).map(\.label))") }
        case "theme": model.change(["uiTheme": arg]) { $0.uiTheme = arg }
        case "update":
            // model update <version> [available|downloading|ready|installing|failed]
            model.updateVersion = arg
            let stage = args.count > 2 ? args[2] : "available"
            model.updateStage = ["downloading": .downloading(42), "ready": .ready, "installing": .installing, "failed": .failed("You're offline, or GitHub can't be reached right now.")][stage] ?? .available
            model.updateShown = true
        case "toast": model.toast(args.dropFirst().joined(separator: " "))
        case "error": model.toast(args.dropFirst().joined(separator: " "), error: true)
        case "present": if arg == "off" { model.endPresent() } else { model.present() }
        case "picture":  // picture path: the selection or canvas as PNG or PDF (by the path's extension)
            let items = (model.selectedItems.isEmpty ? model.items : model.selectedItems).filter { !$0.isHidden }.sorted { $0.z < $1.z }
            if let b = Geo.boundsOf(items), let board = model.active?.board {
                let pdf = arg.hasSuffix(".pdf")
                let pics = Pictures.decode(items, pdf: pdf, bounds: b)
                print("PICTURE \(Pictures.write(board: board, items: items, bounds: b, pictures: pics, radius: model.settings.imageRadius, shadow: model.settings.imageShadow, pdf: pdf, to: URL(fileURLWithPath: arg)))")
            }
        case "updated": model.updatedTo = arg
        case "notemenu": model.noteMenu = arg.isEmpty ? nil : arg
        case "pasteurl":
            let pb = NSPasteboard(name: .init("crunch-test-\(UUID().uuidString)"))
            pb.clearContents()
            pb.setString(arg, forType: .string)
            model.paste(from: pb)
            pb.releaseGlobally()
        default: print("UNKNOWN MODEL STEP \(what)")
        }
    }

    private static func decode(_ s: String) -> String {
        switch s {
        case "space": return " "
        case "esc": return "\u{1b}"
        case "ret": return "\r"
        case "del": return "\u{7f}"
        default: return s
        }
    }

    private static func winPoint(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: (w.contentView?.bounds.height ?? 0) - y)
    }

    private static func mouse(_ w: NSWindow, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) {
        guard let e = NSEvent.mouseEvent(with: type, location: winPoint(w, x, y), modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(e, atStart: false)
    }

    private static func key(_ w: NSWindow, _ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars.lowercased(),
                                           isARepeat: false, keyCode: code) else { continue }
            NSApp.postEvent(e, atStart: false)
        }
    }

    private static func snap(_ w: NSWindow, name: String) {
        let dir = ProcessInfo.processInfo.environment["CRUNCH_SNAP_DIR"] ?? NSTemporaryDirectory()
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        var image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution])
        if image == nil || image!.width < 10, let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            image = rep.cgImage
        }
        guard let image, let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { print("SNAP FAILED \(name)"); return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        print("SNAP \(url.path) \(image.width)x\(image.height)")
    }

    private static func state(_ m: AppModel) -> String {
        let o: [String: Any] = [
            "boards": m.projects.map(\.name),
            "active": m.projects.firstIndex { $0.id == m.activeId } ?? -1,
            "items": m.items.count,
            "texts": m.items.filter(\.isText).count,
            "settingsOpen": m.settingsOpen,
            "contactOpen": m.contactOpen,
            "playing": m.canvas.live.values.compactMap { $0 as? VideoItemLayer }.filter(\.playing).count,
            "selection": m.selection.count,
            "selpos": m.items.filter { m.liveSelection.contains($0.id) }.map { "\(Int($0.x)),\(Int($0.y))" },
            "groups": m.groups.count,
            "grouped": m.items.filter { $0.groupId?.isEmpty == false }.count,
            "locked": m.items.filter(\.isLocked).count,
            "hidden": m.items.filter(\.isHidden).count,
            "panel": m.panel ?? "",
            "menu": m.menu?.kind ?? "",
            "popover": m.popover ?? "",
            "sidebar": m.sidebarOpen,
            "presenting": m.presenting,
            "homeSelection": m.homeSelection.count,
            "homeShown": m.homeCanvases.map(\.name),
            "toasts": m.toasts.map(\.text),
            "tour": m.tour,
            "keys": m.showKeys,
            "urlDialog": m.urlDialog != nil,
            "confirmDelete": m.confirmDelete?.map(\.name).joined(separator: ",") ?? "",
            "trashConfirm": m.trashConfirm?.count ?? 0,
            "home": m.home,
            "update": m.updateShown ? m.updateVersion ?? "" : "",
            "zoom": (m.zoom * 1000).rounded() / 1000,
            "textTool": m.textTool,
            "loaded": m.loaded,
            "pending": m.pending,
            "rename": m.renameId != nil,
            "responder": m.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil",
            "settings": ["imageRadius": m.settings.imageRadius, "shadow": m.settings.imageShadow, "snapping": m.settings.snapping, "uiTheme": m.settings.uiTheme, "accent": m.settings.accent, "pasteAt": m.settings.pasteAt],
            "names": m.items.sorted { $0.z < $1.z }.map { layerName($0) },
            "pos": m.items.sorted { $0.z < $1.z }.map { "\(Int($0.x)),\(Int($0.y)) \(Int($0.w))x\(Int($0.h))" },
            "fill": FillCenter.shared.popup?.id ?? "",
            "rotations": m.items.map(\.degrees).filter { $0 != 0 },
            "scope": KeyRouter.shared.top.map { sc in "\(sc.name.isEmpty ? "?" : sc.name):\(sc.focused.map { sc.items[$0]?.label ?? $0 } ?? "-"):\(sc.visible ? "ring" : "")" } ?? "",
            "hit": m.window?.contentView.map { v -> String in
                let h = v.hitTest(NSPoint(x: 800, y: v.bounds.height - 500))
                return "\(h.map { String(describing: type(of: $0)) } ?? "nil") drag=\(h?.registeredDraggedTypes.count ?? 0)"
            } ?? "",
            "lights": m.window?.standardWindowButton(.closeButton).map { b in
                "\(b.frame) hidden=\(b.isHidden) alpha=\(b.alphaValue) super=\(b.superview?.superview?.frame ?? .zero) win=\(m.window?.frame ?? .zero) key=\(m.window?.isKeyWindow ?? false)"
            } ?? "none",
        ]
        var out = o
        m.updater.handle("update_progress", args: [:]) { r in if case .success(let v) = r { out["ustage"] = (v as? [String: Any])?["stage"] as? String ?? "" } }
        let d = (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data()
        return String(data: d, encoding: .utf8) ?? "{}"
    }
}

#endif
