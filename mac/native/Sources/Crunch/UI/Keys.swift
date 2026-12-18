import AppKit

// Key handling. Shortcuts with ⌘ live in the menu bar (AppMenu), so they are discoverable and the
// menus flash; the rest run here. Which keys they are: UI/Shortcuts.swift.

extension AppModel {
    /// A dialog or the tour is up: canvas shortcuts are off, Return and Escape belong to it.
    var modalOpen: Bool {
        confirmDelete != nil || canvasDialog != nil || showKeys || urlDialog != nil || tour || trashConfirm != nil || settingsOpen || contactOpen
    }

    /// The canvas's selection right now (the published copy follows it up to 0.1 s later).
    var liveSelection: Set<String> { canvas.store?.selection ?? selection }

    /// Editing text: a field (rename, the Design tab, a dialog) or a text layer.
    var editingText: Bool { window?.firstResponder is NSText }

    /// Install the window's key handling. Returns the monitor so it can be removed.
    func installKeys() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return self.handle(e) ? nil : e
        }
    }

    /// Escape closes the topmost thing: a picker, menu, popover, dialog, panel; then the canvas's
    /// own (cancel a drag, stop editing, leave the text tool, clear the selection).
    func escape() {
        if presenting { endPresent(); return }
        if FillCenter.shared.popup != nil { FillCenter.shared.close(); return }
        if menu != nil { menu = nil; return }
        if popover != nil { popover = nil; return }
        if noteMenu != nil { noteMenu = nil; return }
        if trashConfirm != nil { trashConfirm = nil; return }
        if confirmDelete != nil { confirmDelete = nil; return }
        if canvasDialog != nil { canvasDialog = nil; return }
        if settingsOpen { closeSettings(); return }
        if contactOpen { contactOpen = false; return }
        if urlDialog != nil { urlDialog = nil; return }
        if showKeys { showKeys = false; return }
        if panel != nil { panel = nil; return }
        if home { homeSelection = [] } else { cmd("escape") }
    }

    /// Returns true when the key was used.
    private func handle(_ e: NSEvent) -> Bool {
        if e.type == .keyUp {
            if e.keyCode == 49 { setSpace(false) }
            return false
        }
        // The open menu, popover, dialog, drawer or the dock and sidebar take keys first (UI/Focus.swift).
        if let scope = KeyRouter.shared.top {
            if editingText {
                // Tab leaves a field for the next control; other keys are the field's.
                if e.keyCode == 48 {
                    window?.makeFirstResponder(nil)
                    _ = scope.handle(e)
                    return true
                }
            } else if scope.handle(e) {
                return true
            }
            // A menu bar shortcut that opens something (⌘, Settings) counts as the keyboard too.
            if e.modifierFlags.contains(.command) { KeyRouter.shared.keyboardActivation = Date() }
        } else if e.keyCode == 48, !editingText, !modalOpen, !tour {
            // Tab on the board: with layers selected it moves to the next layer (as in Figma);
            // with nothing selected it goes into the dock and sidebar.
            if home || liveSelection.isEmpty { enterChrome(backwards: e.modifierFlags.contains(.shift)) } else { selectNextLayer(e.modifierFlags.contains(.shift) ? -1 : 1) }
            return true
        }
        if tour { return false }
        if e.keyCode == 53 {  // Escape
            // A field being edited handles Escape itself (rename fields cancel, a text layer
            // finishes), except inside a dialog, where Escape closes the dialog.
            if editingText && !modalOpen { return false }
            escape()
            return true
        }
        if editingText || modalOpen { return false }
        // Any other key closes an open popover first.
        if popover != nil { dismissTransient() }

        if home {
            if e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, e.charactersIgnoringModifiers?.lowercased() == "a" {
                selectAllCanvases()
                return true
            }
            // Delete: the picked canvases (after asking).
            if (e.keyCode == 51 || e.keyCode == 117), e.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty, !homeSelection.isEmpty {
                confirmDelete = homeCanvases.filter { homeSelection.contains($0.id) }
                return true
            }
            // Only what makes sense without a canvas open.
            guard let (c, key) = settings.shortcuts.command(for: e), Self.homeCommands.contains(c.id) || c.group == "Canvases" && c.id != "renameBoard" else { return false }
            if AppMenu.handles(c, key, settings.shortcuts) { return false }
            if !e.isARepeat { run(c) }
            return true
        }

        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let cmdKey = flags.contains(.command)
        let shift = flags.contains(.shift)
        let k = (e.charactersIgnoringModifiers ?? "").lowercased()
        let code = e.keyCode
        let hasSel = !liveSelection.isEmpty

        if code == 49 {  // Space: hold to pan
            if !e.isARepeat { setSpace(true) }
            return true
        }
        // Commands with shortcuts people can change (UI/Shortcuts.swift).
        if let (c, key) = settings.shortcuts.command(for: e) {
            // The menu bar runs its own, so its menus flash.
            if AppMenu.handles(c, key, settings.shortcuts) { return false }
            // Arrows move the selected layers before they move the board.
            if !(hasSel && key.isArrow) {
                let repeats = ["zoomIn", "zoomOut"].contains(c.id)
                if !e.isARepeat || repeats { run(c) }
                return true
            }
        }
        if cmdKey {
            // The rest of the ⌘ shortcuts are menu items; this one is an alternate.
            if k == "y" && !shift { cmd("redo"); return true }
            return false
        }
        if flags.contains(.control) { return false }
        switch code {
        case 51, 117:  // Delete, Forward Delete
            cmd("delete")
            return true
        case 36, 76:  // Return
            if selection.count == 1, let id = selection.first, items.first(where: { $0.id == id })?.isText == true {
                cmd("editText")
                return true
            }
            return false
        case 123, 124, 125, 126:  // arrows
            guard hasSel else { return false }
            let d = shift ? 10.0 : 1.0
            cmd("nudge", ["dx": code == 123 ? -d : code == 124 ? d : 0, "dy": code == 126 ? -d : code == 125 ? d : 0])
            return true
        default: return false
        }
    }

    static let homeCommands: Set<String> = ["search", "settings", "checkUpdates", "newBoard", "importBackup", "importFolder", "revealLibrary",
                                            "recentlyDeleted", "welcomeTour", "shortcuts", "contact"]

    /// The dock and sidebar as one keyboard area (Tab from the board; Escape or a click on the
    /// board leaves it).
    func enterChrome(backwards: Bool = false) {
        chrome.onEscape = { [weak self] in self?.leaveChrome() }
        KeyRouter.shared.push(chrome)
        chrome.move(backwards ? -1 : 1)
    }

    func leaveChrome() {
        guard KeyRouter.shared.contains(chrome) else { return }
        KeyRouter.shared.pop(chrome)
        chrome.focused = nil
    }

    /// The next (or previous) layer in stacking order, groups as one, hidden and locked ones
    /// skipped; the view follows it when it is off screen.
    func selectNextLayer(_ dir: Int) {
        let units: [[CanvasItem]] = {
            var seen = Set<String>(), out: [[CanvasItem]] = []
            for it in items.sorted(by: { $0.z > $1.z }) where it.selectable {
                let key = it.groupId?.isEmpty == false ? it.groupId! : it.id
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(items.filter { ($0.groupId?.isEmpty == false ? $0.groupId! : $0.id) == key && $0.selectable })
            }
            return out
        }()
        guard !units.isEmpty else { return }
        let sel = liveSelection
        let at = units.firstIndex { u in u.contains { sel.contains($0.id) } }
        let next = at.map { (($0 + dir) % units.count + units.count) % units.count } ?? 0
        let ids = units[next].map(\.id)
        cmd("select", ["ids": ids])
        cmd("reveal", ["ids": ids])
    }

    func setSpace(_ down: Bool) {
        guard spaceDown != down else { return }
        spaceDown = down
        cmd("space", ["down": down])
    }
}

// MARK: Menu bar actions

extension AppModel {
    /// Whether a menu command can run now.
    func canRun(_ action: Selector) -> Bool {
        if tour || modalOpen { return action == #selector(AppDelegate.showAbout(_:)) || action == #selector(AppDelegate.revealLibrary(_:)) || action == #selector(AppDelegate.contact(_:)) }
        if home {
            typealias A = AppDelegate
            let canvasOnly: [Selector] = [#selector(A.goHome(_:)), #selector(A.addImages(_:)), #selector(A.addFromURL(_:)), #selector(A.addText(_:)), #selector(A.addNote(_:)), #selector(A.addShape(_:)),
                                          #selector(A.duplicateLayers(_:)), #selector(A.groupLayers(_:)), #selector(A.ungroupLayers(_:)), #selector(A.bringToFront(_:)), #selector(A.sendToBack(_:)),
                                          #selector(A.rotate90(_:)), #selector(A.toggleLock(_:)), #selector(A.toggleHide(_:)), #selector(A.toggleSidebar(_:)), #selector(A.canvasSettings(_:)), #selector(A.exportCanvas(_:)), #selector(A.exportImage(_:)), #selector(A.exportPDF(_:)), #selector(A.present(_:)),
                                          #selector(A.zoomIn(_:)), #selector(A.zoomOut(_:)), #selector(A.actualSize(_:)), #selector(A.zoomToFit(_:))]
            if canvasOnly.contains(action) { return false }
        }
        switch action {
        case #selector(AppDelegate.groupLayers(_:)):
            return Set(selectedItems.map { $0.groupId?.isEmpty == false ? $0.groupId! : $0.id }).count > 1
        case #selector(AppDelegate.ungroupLayers(_:)):
            return selectedItems.contains { $0.groupId?.isEmpty == false }
        case #selector(AppDelegate.toggleLock(_:)), #selector(AppDelegate.toggleHide(_:)), #selector(AppDelegate.bringToFront(_:)),
             #selector(AppDelegate.sendToBack(_:)), #selector(AppDelegate.rotate90(_:)), #selector(AppDelegate.duplicateLayers(_:)):
            return !selection.isEmpty
        case #selector(AppDelegate.zoomToFit(_:)): return !items.isEmpty
        default: return true
        }
    }
}
