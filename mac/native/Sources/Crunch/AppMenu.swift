import AppKit

/// The menu bar. Shortcuts with ⌘ show here; the rest are handled in UI/Keys.swift.
@MainActor
enum AppMenu {
    private static var items: [String: NSMenuItem] = [:]

    /// Show the current shortcuts in the menus.
    static func apply(_ shortcuts: Shortcuts) {
        // Two items must never hold the same key, even for a moment: clear them all first.
        for i in items.values { i.keyEquivalent = "" }
        for (id, i) in items {
            let c = ShortcutCommand[id]
            guard let k = shortcuts.menuKey(c), let key = k.menuKey else { continue }
            i.allowsAutomaticKeyEquivalentLocalization = !shortcuts.isCustom(c)
            i.keyEquivalent = key
            i.keyEquivalentModifierMask = k.mods.flags
        }
    }

    /// Whether this press is a menu item's.
    static func handles(_ c: ShortcutCommand, _ key: KeyCombo, _ shortcuts: Shortcuts) -> Bool {
        items[c.id] != nil && shortcuts.menuKey(c) == key
    }

    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        @discardableResult
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = m
            main.addItem(holder)
            return m
        }
        /// `to: nil` sends the action up the responder chain (text fields first, then the board).
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, to t: AnyObject? = target) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = t
            return i
        }
        /// A command whose shortcut people can change: `apply` fills it in.
        func command(_ id: String, _ title: String, _ action: Selector) -> NSMenuItem {
            let i = item(title, action)
            i.representedObject = ShortcutCommand[id]
            items[id] = i
            return i
        }
        let sep = { NSMenuItem.separator() }
        typealias A = AppDelegate

        let services = NSMenu(title: "Services")
        let servicesItem = item("Services", nil, to: nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services

        submenu("Crunch", [
            item("About Crunch", #selector(A.showAbout(_:))),
            command("checkUpdates", "Check for Updates…", #selector(A.checkForUpdates(_:))),
            sep(),
            command("settings", "Settings…", #selector(A.openSettings(_:))),
            sep(),
            servicesItem,
            sep(),
            item("Hide Crunch", #selector(NSApplication.hide(_:)), "h", to: nil),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], to: nil),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), to: nil),
            sep(),
            item("Quit Crunch", #selector(NSApplication.terminate(_:)), "q", to: nil),
        ])
        submenu("File", [
            command("newBoard", "New Canvas…", #selector(A.newBoard(_:))),
            command("addImages", "Add Images…", #selector(A.addImages(_:))),
            command("addFromURL", "Add Image from URL…", #selector(A.addFromURL(_:))),
            sep(),
            command("exportCanvas", "Export Canvas…", #selector(A.exportCanvas(_:))),
            command("exportImage", "Export as PNG…", #selector(A.exportImage(_:))),
            command("exportPDF", "Export as PDF…", #selector(A.exportPDF(_:))),
            command("importBackup", "Import…", #selector(A.importBackup(_:))),
            command("importFolder", "Import Library Folder…", #selector(A.importFolder(_:))),
            sep(),
            command("revealLibrary", "Show Library in Finder", #selector(A.revealLibrary(_:))),
            sep(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w", to: nil),
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z", to: nil),
            item("Redo", Selector(("redo:")), "z", [.command, .shift], to: nil),
            sep(),
            item("Cut", #selector(NSText.cut(_:)), "x", to: nil),
            item("Copy", #selector(NSText.copy(_:)), "c", to: nil),
            item("Paste", #selector(NSText.paste(_:)), "v", to: nil),
            command("duplicate", "Duplicate", #selector(A.duplicateLayers(_:))),
            item("Delete", #selector(NSText.delete(_:)), to: nil),
            sep(),
            item("Select All", #selector(NSText.selectAll(_:)), "a", to: nil),
        ])
        submenu("Arrange", [
            command("addText", "Add Text", #selector(A.addText(_:))),
            command("addNote", "Add Sticky Note", #selector(A.addNote(_:))),
            command("addShape", "Add Shape…", #selector(A.addShape(_:))),
            sep(),
            command("group", "Group", #selector(A.groupLayers(_:))),
            command("ungroup", "Ungroup", #selector(A.ungroupLayers(_:))),
            sep(),
            command("bringToFront", "Bring to Front", #selector(A.bringToFront(_:))),
            command("sendToBack", "Send to Back", #selector(A.sendToBack(_:))),
            command("rotate90", "Rotate 90°", #selector(A.rotate90(_:))),
            sep(),
            command("lock", "Lock or Unlock", #selector(A.toggleLock(_:))),
            command("hide", "Hide or Show", #selector(A.toggleHide(_:))),
        ])
        submenu("View", [
            command("home", "Home", #selector(A.goHome(_:))),
            command("renameBoard", "Canvas Settings…", #selector(A.canvasSettings(_:))),
            sep(),
            command("toggleSidebar", "Toggle Sidebar", #selector(A.toggleSidebar(_:))),
            sep(),
            command("zoomIn", "Zoom In", #selector(A.zoomIn(_:))),
            command("zoomOut", "Zoom Out", #selector(A.zoomOut(_:))),
            command("actualSize", "Actual Size", #selector(A.actualSize(_:))),
            command("zoomToFit", "Zoom to Fit", #selector(A.zoomToFit(_:))),
            sep(),
            command("recentlyDeleted", "Recently Deleted", #selector(A.showTrash(_:))),
            sep(),
            command("present", "Present", #selector(A.present(_:))),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], to: nil),
        ])
        let window = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", to: nil),
            item("Zoom", #selector(NSWindow.performZoom(_:)), to: nil),
            sep(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), to: nil),
        ])
        NSApp.windowsMenu = window
        let help = submenu("Help", [
            command("welcomeTour", "Welcome Tour", #selector(A.showTour(_:))),
            command("shortcuts", "Keyboard Shortcuts", #selector(A.showShortcuts(_:))),
            .separator(),
            command("contact", "Contact Crunch…", #selector(A.contact(_:))),
        ])
        NSApp.helpMenu = help
        apply(Shortcuts())
        return main
    }
}
