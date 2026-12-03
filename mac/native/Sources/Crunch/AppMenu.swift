import AppKit

/// The menu bar. Commands with ⌘ live here; keys without it are in UI/Keys.swift.
enum AppMenu {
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
        let sep = { NSMenuItem.separator() }
        typealias A = AppDelegate

        let services = NSMenu(title: "Services")
        let servicesItem = item("Services", nil, to: nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services

        submenu("Crunch", [
            item("About Crunch", #selector(A.showAbout(_:))),
            item("Check for Updates…", #selector(A.checkForUpdates(_:))),
            sep(),
            item("Settings…", #selector(A.openSettings(_:)), ","),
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
            item("New Board", #selector(A.newBoard(_:)), "n"),
            item("Add Images…", #selector(A.addImages(_:)), "o"),
            item("Add Image from URL…", #selector(A.addFromURL(_:)), "u", [.command, .shift]),
            sep(),
            item("Export Library…", #selector(A.exportLibrary(_:)), "e", [.command, .shift]),
            item("Import Backup…", #selector(A.importBackup(_:))),
            item("Import Library Folder…", #selector(A.importFolder(_:))),
            sep(),
            item("Show Library in Finder", #selector(A.revealLibrary(_:))),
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
            item("Duplicate", #selector(A.duplicateLayers(_:)), "d"),
            item("Delete", #selector(NSText.delete(_:)), to: nil),
            sep(),
            item("Select All", #selector(NSText.selectAll(_:)), "a", to: nil),
        ])
        submenu("Arrange", [
            item("Add Text", #selector(A.addText(_:))),
            sep(),
            item("Group", #selector(A.groupLayers(_:)), "g"),
            item("Ungroup", #selector(A.ungroupLayers(_:)), "g", [.command, .shift]),
            sep(),
            item("Bring to Front", #selector(A.bringToFront(_:))),
            item("Send to Back", #selector(A.sendToBack(_:))),
            item("Rotate 90°", #selector(A.rotate90(_:))),
            sep(),
            item("Lock or Unlock", #selector(A.toggleLock(_:)), "l", [.command, .shift]),
            item("Hide or Show", #selector(A.toggleHide(_:)), "h", [.command, .shift]),
        ])
        submenu("View", [
            item("Toggle Sidebar", #selector(A.toggleSidebar(_:)), "s"),
            sep(),
            item("Zoom In", #selector(A.zoomIn(_:)), "="),
            item("Zoom Out", #selector(A.zoomOut(_:)), "-"),
            item("Actual Size", #selector(A.actualSize(_:)), "0"),
            item("Zoom to Fit", #selector(A.zoomToFit(_:))),
            sep(),
            item("Recently Deleted", #selector(A.showTrash(_:))),
            sep(),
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
            item("Welcome Tour", #selector(A.showTour(_:))),
            item("Keyboard Shortcuts", #selector(A.showShortcuts(_:))),
            .separator(),
            item("Send Feedback…", #selector(A.sendFeedback(_:))),
        ])
        NSApp.helpMenu = help
        return main
    }
}
