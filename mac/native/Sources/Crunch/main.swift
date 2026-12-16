import AppKit

/// Crunch for Mac. One window with the canvas and its interface, all native; the library is the
/// Rust core, serving its API on 127.0.0.1. Closing the window quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var window: MainWindow?
    let updater = Updater()
    private(set) var settings: SettingsWindow?
    private var closing = false
    /// .crunch files opened before the window was ready.
    private var pendingImports: [URL] = []

    private var model: AppModel? { window?.model }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // One copy at a time: opening Crunch again brings the open window forward.
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != me }) {
            other.activate(options: [])
            exit(0)
        }
        NSApp.mainMenu = AppMenu.build(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch Core.start() {
        case .success(let port):
            CanvasAPI.origin = URL(string: "http://127.0.0.1:\(port)")!
            let w = MainWindow(updater: updater)
            window = w
            #if DEBUG
            if TestScript.active {
                w.window.setFrameOrigin(NSPoint(x: -6000, y: 100))
                w.show()
                TestScript.run(w)
                return
            }
            #endif
            w.show()
            for url in pendingImports { Task { await w.model.importBackup(url) } }
            pendingImports = []
        case .failure(let e):
            fatal("Crunch couldn’t open its library", e.message)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A .crunch backup double-clicked in Finder or dropped on the Dock icon.
    func application(_ sender: NSApplication, open urls: [URL]) {
        let backups = urls.filter { $0.pathExtension.lowercased() == "crunch" }
        guard !backups.isEmpty else { return }
        if let model {
            for url in backups { Task { await model.importBackup(url) } }
        } else {
            pendingImports += backups
        }
    }

    /// Closing Crunch's window quits. Closing Settings doesn't, even with Crunch minimized.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { closing || window == nil }

    /// Crunch's window is closing: Settings goes with it.
    func mainWindowWillClose() {
        closing = true
        settings?.window.close()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Clicking the Dock icon: bring the window back the way macOS does it. Ordering a
        // minimized window front directly shows it full size and blank before the Dock
        // animation plays (the white flash).
        guard let w = window?.window else { return true }
        if w.isMiniaturized {
            w.deminiaturize(nil)
        } else if !w.isVisible {
            w.makeKeyAndOrderFront(nil)
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.saveForQuit()
        Core.stop()
    }

    private func fatal(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
    }

    // MARK: Menu actions

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let model, let action = item.action else { return false }
        // In Settings, commands for the board wait until Crunch's own window is in front.
        if let s = settings?.window, s.isKeyWindow {
            let anywhere: [Selector] = [#selector(showAbout(_:)), #selector(checkForUpdates(_:)), #selector(openSettings(_:)), #selector(revealLibrary(_:)), #selector(contact(_:))]
            return anywhere.contains(action)
        }
        if item.action == #selector(toggleSidebar(_:)) { item.title = model.sidebarOpen ? "Hide Sidebar" : "Show Sidebar" }
        // Board commands wait while a field is being edited (⌘D or ⌘G in a rename field).
        let boardOnly: [Selector] = [#selector(groupLayers(_:)), #selector(ungroupLayers(_:)), #selector(toggleLock(_:)), #selector(toggleHide(_:)),
                                     #selector(bringToFront(_:)), #selector(sendToBack(_:)), #selector(rotate90(_:)), #selector(duplicateLayers(_:)), #selector(addText(_:)), #selector(addNote(_:)), #selector(addShape(_:)), #selector(goHome(_:))]
        if boardOnly.contains(action) && model.editingText { return false }
        return model.canRun(action)
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "A free, open-source moodboard. Everything stays on this Mac."),
        ])
    }

    @objc func openSettings(_ sender: Any?) { showSettings(nil) }

    /// Open the Settings window, or bring it forward.
    func showSettings(_ page: SettingsPage?) {
        guard let model else { return }
        if let settings {
            if let page { settings.nav.go(page) }
        } else {
            settings = SettingsWindow(model: model, page: page) { [weak self] in self?.settings = nil }
        }
        settings?.show()
    }
    @objc func showTrash(_ sender: Any?) { model?.toggle(panel: "trash") }

    @objc func checkForUpdates(_ sender: Any?) {
        guard let model else { return }
        updater.handle("update_check", args: [:]) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let v):
                    if let info = v as? [String: Any], let version = info["version"] as? String {
                        model.panel = nil
                        model.showMain()
                        model.found(update: version, asked: true)
                    } else {
                        model.showMain()
                        model.toast("Up to date")
                    }
                case .failure(let e):
                    model.showMain()
                    model.toast(e.offline ? "You’re offline" : "Couldn’t check", error: true)
                }
            }
        }
    }

    @objc func newBoard(_ sender: Any?) { model?.newBoard() }
    @objc func goHome(_ sender: Any?) { model?.goHome() }
    @objc func canvasSettings(_ sender: Any?) { if let model, let id = model.activeId { model.editBoard(id) } }
    @objc func addImages(_ sender: Any?) { model?.chooseUpload(at: .center) }
    @objc func addFromURL(_ sender: Any?) { model?.urlDialog = .center }
    @objc func exportCanvas(_ sender: Any?) { if let model, let id = model.activeId { model.exportCanvas(id) } }
    @objc func exportImage(_ sender: Any?) { model?.exportPicture(pdf: false) }
    @objc func exportPDF(_ sender: Any?) { model?.exportPicture(pdf: true) }
    @objc func present(_ sender: Any?) { model?.present() }
    @objc func importBackup(_ sender: Any?) { model?.importBackup() }

    @objc func revealLibrary(_ sender: Any?) {
        guard let dir = Core.dataDir else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent("crunch.db")])
    }

    /// Pick another Crunch library folder (one holding crunch.db and images/) and add its boards
    /// here, leaving that folder unchanged.
    @objc func importFolder(_ sender: Any?) {
        guard let w = window?.window, let model else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a Crunch library folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: w) { response in
            guard response == .OK, let folder = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Core.importFolder(folder)
                DispatchQueue.main.async {
                    switch result {
                    case .success(let m):
                        model.toast(m.contains("skipped") ? "Imported, some skipped" : "Imported")
                        Task { await model.loadProjects(); if !model.home { model.cmd("reload") } }
                    case .failure: model.toast("Import failed", error: true)
                    }
                }
            }
        }
    }

    @objc func duplicateLayers(_ sender: Any?) { model?.cmd("duplicate") }
    @objc func addNote(_ sender: Any?) { model?.cmd("addNote") }
    @objc func addShape(_ sender: Any?) { model?.openShapes() }
    @objc func addText(_ sender: Any?) { model?.cmd("textTool", ["on": true]) }
    @objc func groupLayers(_ sender: Any?) { model?.cmd("group") }
    @objc func ungroupLayers(_ sender: Any?) { model?.cmd("ungroup") }
    @objc func bringToFront(_ sender: Any?) { model?.cmd("restack", ["where": "front"]) }
    @objc func sendToBack(_ sender: Any?) { model?.cmd("restack", ["where": "back"]) }
    @objc func rotate90(_ sender: Any?) { model?.cmd("rotate", ["by": 90.0]) }
    @objc func toggleLock(_ sender: Any?) { model?.cmd("toggleFlag", ["flag": "locked"]) }
    @objc func toggleHide(_ sender: Any?) { model?.cmd("toggleFlag", ["flag": "hidden"]) }

    @objc func toggleSidebar(_ sender: Any?) {
        guard let model else { return }
        model.cancelPeek()
        model.sidebarPeek = false
        model.sidebarOpen.toggle()
    }
    @objc func zoomIn(_ sender: Any?) { model?.cmd("zoomBy", ["value": 1.25]) }
    @objc func zoomOut(_ sender: Any?) { model?.cmd("zoomBy", ["value": 0.8]) }
    @objc func actualSize(_ sender: Any?) { model?.cmd("zoomTo", ["value": 1.0]) }
    @objc func zoomToFit(_ sender: Any?) { model?.cmd("zoomToFit") }

    @objc func showTour(_ sender: Any?) { model?.panel = nil; model?.tour = true }
    @objc func showShortcuts(_ sender: Any?) { model?.showKeys = true }
    @objc func contact(_ sender: Any?) { openContact() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
