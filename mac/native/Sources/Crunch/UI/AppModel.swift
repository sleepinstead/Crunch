import AppKit
import SwiftUI

struct Toast: Identifiable, Equatable {
    let id: Int
    let text: String
    let error: Bool
    /// A button on it (Undo).
    var action: (label: String, run: () -> Void)? = nil
    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

struct ContextMenuState: Equatable {
    let point: CGPoint
    let world: CGPoint
    let kind: String  // canvas | item | card | layer
    var projectId: String?
    var layerIds: [String] = []
    /// A menu with its own entries (e.g. the font weight list).
    var custom: [MenuEntry]?
    static func == (a: Self, b: Self) -> Bool { a.point == b.point && a.kind == b.kind && a.projectId == b.projectId && a.layerIds == b.layerIds }
}

/// "Delete forever?" in Recently deleted: some items, or everything deleted before a time.
struct TrashConfirm: Equatable {
    var ids: [String]?
    var before: Double?
    var count: Int
}

/// How far an update has got.
enum UpdateStage: Equatable {
    case available
    /// Percent, once the size is known.
    case downloading(Int?)
    case ready, installing
    case failed(String)
}

/// Where new images go: the pointer, a screen point (a drop), a world point (a menu), or the
/// middle of the screen.
enum Placement { case cursor, center, screen(CGPoint), world(CGPoint) }

/// The app: boards, settings, panels, dialogs, toasts, and what the canvas reports.
@MainActor
final class AppModel: ObservableObject {
    @Published var projects: [Project] = [] {
        // A deleted canvas is no longer picked on the home page.
        didSet { if !homeSelection.isEmpty { homeSelection.formIntersection(projects.map(\.id)) } }
    }
    @Published var activeId: String? {
        didSet { if let activeId { UserDefaults.standard.set(activeId, forKey: "crunch.activeProject") } }
    }
    /// The home page, where every canvas lives (UI/HomeView.swift), is in front.
    @Published var home = true
    /// The new canvas popup, or a canvas's settings.
    @Published var canvasDialog: CanvasDraft? { didSet { if oldValue == nil, canvasDialog != nil { modalOpened() } } }
    @Published var settings = AppSettings()
    @Published var panel: String?  // trash
    @Published var sidebarOpen = false
    /// The home page: canvases picked with a click, the search, and the order.
    @Published var homeSelection: Set<String> = []
    /// Picked canvases a search hides are let go, so what the selection bar acts on is what it counts.
    @Published var homeQuery = "" {
        didSet { if !homeSelection.isEmpty { homeSelection.formIntersection(homeCanvases.map(\.id)) } }
    }
    @Published var homeSort = UserDefaults.standard.string(forKey: "crunch.homeSort") ?? "recent" {
        didSet { UserDefaults.standard.set(homeSort, forKey: "crunch.homeSort") }
    }
    /// "grid" or "list".
    @Published var homeLayout = UserDefaults.standard.string(forKey: "crunch.homeLayout") ?? "grid" {
        didSet { UserDefaults.standard.set(homeLayout, forKey: "crunch.homeLayout") }
    }
    @Published var renameId: String?
    @Published var toasts: [Toast] = []
    /// Canvases waiting for "Delete?" to be answered.
    @Published var confirmDelete: [Project]? { didSet { if confirmDelete != nil { modalOpened() } } }
    /// Bumped by ⌘F: the home page's search takes the keyboard.
    @Published var homeSearchFocus = 0
    /// Present mode: the canvas alone, full screen.
    @Published var presenting = false
    var presentWentFullScreen = false
    var presentObserver: NSObjectProtocol?
    @Published var showKeys = false { didSet { if showKeys { modalOpened() } } }
    @Published var urlDialog: Placement? { didSet { if urlDialog != nil { modalOpened() } } }
    @Published var tour = false { didSet { if tour { modalOpened() } } }
    /// The newer version that was found, how far it has got, and whether its card is showing.
    @Published var updateVersion: String?
    @Published var updateStage = UpdateStage.available
    @Published var updateShown = false
    /// Just updated to this version: the toast that offers what's new is showing.
    @Published var updatedTo: String?
    private var updatePoll: Timer?
    private var updateTimer: Timer?
    @Published var menu: ContextMenuState?
    @Published var popover: String?  // add | shapes | background | zoom
    /// Settings, open over the window, and its page and history.
    @Published var settingsOpen = false
    /// The Contact dialog.
    @Published var contactOpen = false
    let settingsNav = SettingsNav(page: UserDefaults.standard.string(forKey: "crunch.settingsPage").flatMap(SettingsPage.init) ?? .general)
    /// Where a shape chosen in the picker goes (a right-click's point); nil: the middle of the view.
    var shapeAt: CGPoint?

    /// The shapes picker, over the dock's +.
    func openShapes(at world: CGPoint? = nil) {
        guard !home, !presenting, !tour, !modalOpen, canvas.store != nil else { return }
        menu = nil
        shapeAt = world
        popover = "shapes"
    }
    @Published var trashConfirm: TrashConfirm? { didSet { if trashConfirm != nil { modalOpened() } } }
    /// The pointer is on the toasts.
    var toastsHeld = false
    /// The open drawer's frame and the dock buttons that open them (root coordinates).
    var panelFrames: [String: CGRect] = [:]

    /// A click outside the open drawer closes it (Base UI: outside press dismisses), unless
    /// something opened from it is up (a dialog, menu, popover or colour picker) or the click is on
    /// the dock button that toggles it.
    func closePanelIfOutside(_ p: CGPoint) {
        // An open colour popup closes first, on its own (its chip toggles it itself).
        let fills = FillCenter.shared
        if let popup = fills.popup {
            if !fills.frame.contains(p) && !popup.anchor.insetBy(dx: -4, dy: -4).contains(p) { fills.close() }
            return
        }
        guard panel != nil, !modalOpen, menu == nil, popover == nil, FillCenter.shared.popup == nil else { return }
        if panelFrames["panel:Recently deleted"]?.contains(p) == true { return }
        if panelFrames.contains(where: { $0.key.hasPrefix("open:") && $0.value.contains(p) }) { return }
        self.panel = nil
    }
    var spaceDown = false
    /// The sidebar was opened by hovering (it closes again when the pointer leaves).
    var sidebarPeek = false
    /// Hover peeking's pending open and close (UI/SidebarPeek.swift).
    var peekOpen: DispatchWorkItem?
    var peekClose: DispatchWorkItem?

    // What the canvas reports.
    @Published var items: [CanvasItem] = []
    @Published var selection: Set<String> = []
    @Published var groups: [String: String] = [:]
    @Published var zoom = 1.0
    /// The selected sticky notes on screen, and their bar's open panel (UI/NoteBar.swift).
    @Published var noteBar: CGRect?
    @Published var noteMenu: String?  // color | text
    @Published var textTool = false
    @Published var interacting = false
    @Published var pending = 0
    @Published var loaded = false
    /// The list of canvases has arrived (Home's empty message waits for it).
    @Published var projectsLoaded = false

    let canvas: CanvasView
    let updater: Updater
    /// The dock and sidebar's keyboard scope (UI/Focus.swift).
    let chrome = FocusScope("chrome")
    weak var window: NSWindow?
    var dismissedThisSession: Set<String> = []
    private var toastId = 0
    private var livePatch: [String: Any] = [:]
    private var liveTimer: Timer?
    private var saveTimers: [String: (patch: [String: Any], timer: Timer)] = [:]

    init(canvas: CanvasView, updater: Updater) {
        self.canvas = canvas
        self.updater = updater
        activeId = UserDefaults.standard.string(forKey: "crunch.activeProject")
        canvas.host = self
        canvas.isHidden = true
        // The home page has no canvas to take its tone from: it follows the Mac.
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { if self?.home == true { self?.objectWillChange.send() } }
        }
    }
    private var appearance: NSKeyValueObservation?

    var active: Project? { projects.first { $0.id == activeId } }

    /// The interface's tone: Settings › Interface theme, or the board's own (auto).
    var tone: Tone {
        switch settings.uiTheme {
        case "light": return .of(dark: false, accent: settings.accent)
        case "dark": return .of(dark: true, accent: settings.accent)
        default: return home ? .of(dark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, accent: settings.accent) : canvasTone
        }
    }
    /// The canvas's tone (things drawn on the board follow the board, whatever the theme).
    var canvasTone: Tone { .of(dark: active.map { Colors.isDark($0.bgColor) } ?? false, accent: settings.accent) }

    var reduceMotion: Bool { settings.reduceMotion == "on" || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var motion: Double { reduceMotion ? 0 : AppSettings.motionScale[settings.motionSpeed] ?? 1 }

    // MARK: Starting

    func start() {
        Task {
            await loadProjects()
            if let raw = try? await LibraryAPI.settings() {
                settings = AppSettings(raw: raw)
                AppMenu.apply(settings.shortcuts)
            }
            refreshPreviews()
        }
        if !UserDefaults.standard.bool(forKey: "crunch.onboarded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.tour = true }
        }
        noticeNewVersion()
        // Updates: look a few seconds after launch and, when they are automatic, every six hours
        // after that. Offline or any failure stays silent.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.checkForUpdateQuietly() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.settings.autoUpdate == true { self?.checkForUpdateQuietly() } }
        }
    }

    func loadProjects() async {
        do {
            let ps = try await LibraryAPI.projects()
            projects = ps
            projectsLoaded = true
            if !ps.contains(where: { $0.id == activeId }) { activeId = recent.first?.id }
            refreshPreviews()
        } catch {
            toast("Couldn’t load", error: true)
        }
    }

    /// Give the canvas the active board and the settings it uses.
    func showActive() {
        // Nothing is opened behind the home page.
        guard let p = active, !home || canvas.board?.id == p.id else { return }
        canvas.show(board: p.board, settings: settings.canvas)
    }

    /// The canvases, last used first: the home page's order.
    var recent: [Project] { projects.sorted { ($0.usedAt ?? 0) > ($1.usedAt ?? 0) } }
    /// What the home page shows: matching the search, in the chosen order.
    var homeCanvases: [Project] {
        let q = homeQuery.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? recent : recent.filter { $0.name.localizedCaseInsensitiveContains(q) }
        switch homeSort {
        case "name": return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case "oldest": return list.reversed()
        case "custom": return list.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
        default: return list
        }
    }

    /// A click on a canvas on the home page adds it to the picked ones, or takes it out again
    /// (⇧ adds the whole run from the last one clicked).
    func pickCanvas(_ id: String, _ mods: NSEvent.ModifierFlags) {
        if mods.contains(.shift), let anchor = homeAnchor, let a = homeCanvases.firstIndex(where: { $0.id == anchor }), let b = homeCanvases.firstIndex(where: { $0.id == id }) {
            homeSelection.formUnion(homeCanvases[min(a, b)...max(a, b)].map(\.id))
            return
        }
        if homeSelection.contains(id) { homeSelection.remove(id) } else { homeSelection.insert(id) }
        homeAnchor = id
    }
    private(set) var homeAnchor: String?

    /// The canvas a dragged one would land on (home page).
    @Published var homeDropTarget: String?

    /// Drag on the home page: one canvas takes another's place, and the order becomes Custom.
    func moveCanvas(_ id: String, to target: String) {
        var order = homeCanvases.map(\.id)
        guard let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(id, at: to)
        withAnimation(Ease.standard(0.25, motion: motion)) {
            for (i, pid) in order.enumerated() { if let k = projects.firstIndex(where: { $0.id == pid }) { projects[k].position = Double(i + 1) } }
            homeSort = "custom"
        }
        Task { do { try await LibraryAPI.reorderProjects(order) } catch { toast("Couldn’t save the order", error: true) } }
    }

    /// ⌘A on the home page: every canvas shown.
    func selectAllCanvases() { homeSelection = Set(homeCanvases.map(\.id)) }

    /// The canvases a home-page action is for: all the picked ones when it's one of them, otherwise just it.
    func targets(for id: String) -> [Project] {
        let ids = homeSelection.count > 1 && homeSelection.contains(id) ? homeSelection : [id]
        return homeCanvases.filter { ids.contains($0.id) }
    }

    /// Open a canvas, from the home page or another canvas.
    func open(board id: String) {
        guard projects.contains(where: { $0.id == id }), !modalOpen else { return }
        if !home, id == activeId { return }
        if canvas.board?.id != id {
            // Keep the old canvas's view (the canvas saves it; remember it here too).
            if let old = canvas.board?.id, let i = projects.firstIndex(where: { $0.id == old }) { projects[i].view = canvas.view }
            loaded = false
            items = []
            selection = []
            groups = [:]
        }
        dismissTransient()
        FillCenter.shared.close()
        panel = nil
        renameId = nil
        leaveChrome()
        // From the home page a canvas opens with the sidebar closed, whatever it was before.
        if home {
            cancelPeek()
            sidebarPeek = false
            sidebarOpen = false
        }
        homeSelection = []
        if id != activeId { endPresent() }
        activeId = id
        canvas.isHidden = false
        withAnimation(Ease.popup(true, motion: motion)) { home = false }
        showActive()
        markUsed(id)
        window?.makeFirstResponder(nil)
    }

    /// Back to the home page. What was being done on the canvas is finished and saved.
    func goHome() {
        guard !home, !modalOpen, !tour else { return }
        endPresent()
        canvas.command("escape", [:])
        canvas.finishEdit()
        canvas.command("textTool", ["on": false])
        canvas.command("select", ["ids": [String]()])
        setSpace(false)
        canvas.flushView()
        dismissTransient()
        FillCenter.shared.close()
        Tips.shared.hide()
        panel = nil
        leaveChrome()
        cancelPeek()
        if sidebarPeek { sidebarPeek = false; sidebarOpen = false }
        if let activeId { markUsed(activeId) }
        withAnimation(Ease.popup(true, motion: motion)) { home = true }
        window?.makeFirstResponder(nil)
        // Once the last changes are written, so its picture shows them.
        Saver.shared.save([:]) { [weak self] _ in self?.refreshPreviews(); self?.refreshImageCounts() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.home == true { self?.canvas.isHidden = true } }
    }

    /// Image counts for the home page's list, once the canvas's changes are saved (only those:
    /// everything else here is newer than the library's copy may be).
    func refreshImageCounts() {
        Task {
            guard let fresh = try? await LibraryAPI.projects() else { return }
            for p in fresh { if let i = projects.firstIndex(where: { $0.id == p.id }), projects[i].imageCount != p.imageCount { projects[i].imageCount = p.imageCount } }
        }
    }

    func refreshPreviews() {
        if home { CanvasPreviews.shared.refresh(recent, settings: settings.canvas) }
    }

    private func markUsed(_ id: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].usedAt = Date().timeIntervalSince1970 * 1000
        Task { try? await LibraryAPI.updateProject(id, ["used": true]) }
    }

    // MARK: Toasts

    func toast(_ text: String, error: Bool = false, action: (label: String, run: () -> Void)? = nil) {
        toastId += 1
        let id = toastId
        withAnimation(Ease.standard(0.14, motion: motion)) { toasts = Array((toasts + [Toast(id: id, text: text, error: error, action: action)]).suffix(3)) }
        // VoiceOver reads it out (errors interrupt).
        if let w = window {
            NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: (error ? NSAccessibilityPriorityLevel.high : .medium).rawValue,
            ])
        }
        dismissToast(id, after: error || action != nil ? 6 : 2.6)
    }

    func closeToast(_ id: Int) {
        // It goes from under the pointer, which then may never leave it.
        toastsHeld = false
        withAnimation(Ease.standard(0.14, motion: motion)) { toasts.removeAll { $0.id == id } }
    }

    /// Toasts stay while the pointer is on them.
    private func dismissToast(_ id: Int, after: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
            guard let self else { return }
            if self.toastsHeld { self.dismissToast(id, after: 1); return }
            withAnimation(Ease.standard(0.14, motion: self.motion)) { self.toasts.removeAll { $0.id == id } }
        }
    }

    // MARK: Settings

    func change(_ patch: [String: Any], _ apply: (inout AppSettings) -> Void) {
        apply(&settings)
        showActive()
        if patch["imageRadius"] != nil || patch["imageShadow"] != nil { refreshPreviews() }
        Task {
            do { try await LibraryAPI.updateSettings(patch) } catch { toast("Couldn’t save", error: true) }
        }
    }

    /// A change that arrives many times a second (dragging in the colour panel): applied at once,
    /// saved when it settles.
    func changeLive(_ key: String, _ value: Any, _ apply: (inout AppSettings) -> Void) {
        apply(&settings)
        showActive()
        livePatch[key] = value
        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in Task { @MainActor in self?.saveLive() } }
    }

    private func saveLive() {
        let patch = livePatch
        livePatch = [:]
        guard !patch.isEmpty else { return }
        Task {
            do { try await LibraryAPI.updateSettings(patch) } catch { toast("Couldn’t save", error: true) }
        }
    }

    // MARK: Boards

    /// Changes apply at once; the write to the library is batched per board (colour dragging fires many).
    func save(board id: String, _ patch: [String: Any]) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        if let v = patch["name"] as? String { projects[i].name = v }
        if let v = patch["pattern"] as? String { projects[i].pattern = v }
        if let v = patch["bgColor"] as? String { projects[i].bgColor = v }
        if let v = patch["density"] as? Double { projects[i].density = v }
        if let v = patch["look"] as? [String: Any] {
            projects[i].look = CanvasLook(strength: v["strength"] as? Double)
        }
        if id == activeId { showActive() }
        var merged = saveTimers[id]?.patch ?? [:]
        merged.merge(patch) { _, n in n }
        saveTimers[id]?.timer.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, let pending = self.saveTimers.removeValue(forKey: id) else { return }
                do { try await LibraryAPI.updateProject(id, pending.patch) } catch { self.toast("Couldn’t save", error: true) }
            }
        }
        saveTimers[id] = (merged, timer)
    }

    /// Quitting: names and looks still waiting are written now, and the open canvas counts as used.
    func saveForQuit() {
        var patches = saveTimers.mapValues { p in p.timer.invalidate(); return p.patch }
        saveTimers = [:]
        if !home, let activeId { patches[activeId, default: [:]]["used"] = true }
        for (id, patch) in patches { CanvasAPI.saveProject(id, patch) }
        canvas.flushAll()
    }

    /// Write everything still waiting to be saved.
    func savePending() async {
        for (id, pending) in saveTimers {
            pending.timer.invalidate()
            saveTimers[id] = nil
            try? await LibraryAPI.updateProject(id, pending.patch)
        }
        canvas.flushView()
        await withCheckedContinuation { c in Saver.shared.save([:]) { _ in c.resume() } }
    }

    /// The new canvas popup, starting from Settings › Canvas › New canvases.
    func newBoard() {
        guard canvasDialog == nil, !modalOpen, !tour else { return }
        canvasDialog = CanvasDraft(settings: settings)
    }

    /// A canvas's settings.
    func editBoard(_ id: String) {
        guard let p = projects.first(where: { $0.id == id }), !modalOpen, !tour else { return }
        canvasDialog = CanvasDraft(p)
    }

    /// Make the new canvas, or change the one being edited.
    func finish(_ d: CanvasDraft) {
        let name = d.name.trimmingCharacters(in: .whitespaces)
        var fields: [String: Any] = ["name": name.isEmpty ? "Untitled" : String(name.prefix(120)), "pattern": d.pattern, "bgColor": d.color, "density": d.density]
        fields["look"] = CanvasLook.json(strength: d.strength)
        canvasDialog = nil
        if let id = d.id {
            save(board: id, fields)
            refreshPreviews()
            return
        }
        Task {
            do {
                let p = try await LibraryAPI.createProject(fields)
                projects.append(p)
                open(board: p.id)
            } catch { toast("Couldn’t make canvas", error: true) }
        }
    }

    func rename(board id: String, to name: String?) {
        renameId = nil
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name != projects.first(where: { $0.id == id })?.name else { return }
        save(board: id, ["name": String(name.prefix(120))])
    }

    func duplicate(board id: String) {
        Task {
            do {
                var p = try await LibraryAPI.duplicateProject(id)
                p.imageCount = projects.first { $0.id == id }?.imageCount
                withAnimation(Ease.popup(true, motion: motion)) { projects.append(p) }
                refreshPreviews()
            } catch { toast("Couldn’t duplicate", error: true) }
        }
    }

    /// Delete canvases; a toast offers to bring them back.
    func delete(boards targets: [Project]) {
        Task {
            // Layers deleted before this (already in Recently deleted) stay there on Undo.
            let since = Date().timeIntervalSince1970 * 1000 - 2000
            var gone: [Project] = []
            for target in targets {
                do {
                    saveTimers.removeValue(forKey: target.id)?.timer.invalidate()
                    try await LibraryAPI.deleteProject(target.id)
                    gone.append(target)
                } catch { toast("Couldn’t delete", error: true) }
            }
            guard !gone.isEmpty else { return }
            let ids = Set(gone.map(\.id))
            withAnimation(Ease.popup(true, motion: motion)) { projects.removeAll { ids.contains($0.id) } }
            if let a = activeId, ids.contains(a) { activeId = recent.first?.id }
            refreshPreviews()
            toast(gone.count == 1 ? "Deleted" : "Deleted \(gone.count)", action: ("Undo", { [weak self] in self?.undoDelete(gone, since: since) }))
        }
    }

    /// Brings deleted canvases back as they were: the same look and view, their layers restored
    /// from Recently deleted.
    private func undoDelete(_ gone: [Project], since: Double) {
        Task {
            do {
                let trash = try await LibraryAPI.trash()
                for p in gone {
                    var fields: [String: Any] = ["name": p.name, "pattern": p.pattern, "bgColor": p.bgColor, "density": p.density]
                    fields["look"] = CanvasLook.json(strength: p.look?.strength ?? 1)
                    let back = try await LibraryAPI.createProject(fields)
                    try await LibraryAPI.updateProject(back.id, ["view": ["x": p.view.x, "y": p.view.y, "zoom": p.view.zoom]])
                    let layers = trash.filter { $0.projectId == p.id && $0.deletedAt >= since }.map(\.id)
                    if !layers.isEmpty { _ = try await LibraryAPI.restore(layers, fallback: back.id) }
                }
                await loadProjects()
                toast(gone.count == 1 ? "Restored" : "Restored \(gone.count)")
            } catch { toast("Couldn’t restore", error: true) }
        }
    }

    /// Open the Settings window.
    func openSettings(_ page: SettingsPage? = nil) { showSettings(page) }

    /// Bring Crunch's own window forward (from Settings).
    func showMain() {
        guard let window, !window.isKeyWindow else { return }
        #if DEBUG
        if TestScript.active { return }
        #endif
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Panels

    func toggle(panel which: String) {
        panel = panel == which ? nil : which
        if panel != nil { popover = nil; menu = nil }
    }

    /// A dialog opened: menus, popovers and the colour picker under it close, and a held Space
    /// or a tooltip doesn't linger.
    private func modalOpened() {
        menu = nil
        popover = nil
        FillCenter.shared.close()
        Tips.shared.hide()
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
    }

    func dismissTransient() {
        noteMenu = nil
        menu = nil
        popover = nil
    }

    // MARK: Updates

    func checkForUpdateQuietly() {
        updater.handle("update_check", args: [:]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, case .success(let v) = result, let info = v as? [String: Any], let version = info["version"] as? String else { return }
                if version == self.settings.skippedVersion || self.dismissedThisSession.contains(version) { return }
                self.found(update: version, asked: false)
            }
        }
    }

    /// A newer version is out. Automatic updates download it at once, showing the card when it is
    /// ready; otherwise, or when the person asked (`asked`), the card shows now.
    func found(update version: String, asked: Bool) {
        let same = updateVersion == version
        switch updateStage {
        case .installing: return
        case .downloading where same, .ready where same:
            if asked { showUpdate(true) }
            return
        default: break
        }
        updateVersion = version
        updateStage = .available
        if asked || !settings.autoUpdate { showUpdate(true) }
        if settings.autoUpdate { downloadUpdate() }
    }

    private func showUpdate(_ on: Bool) {
        let was = updateShown
        // One at a time: a newer version matters more.
        if on, updatedTo != nil { closeWhatsNew() }
        withAnimation(Ease.standard(on ? 0.2 : 0.14, motion: motion)) { updateShown = on }
        if on, !was, let version = updateVersion { announceUpdate("Crunch \(version) \(updateStage == .ready ? "is ready to install" : "is available").") }
    }

    private func announceUpdate(_ text: String) {
        guard let w = window else { return }
        NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    func downloadUpdate() {
        guard let version = updateVersion else { return }
        updateStage = .downloading(nil)
        updatePoll?.invalidate()
        updatePoll = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollUpdate() }
        }
        updater.handle("update_download", args: ["version": version]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.updateVersion == version, case .downloading = self.updateStage else { return }
                self.updatePoll?.invalidate()
                switch result {
                case .success:
                    self.updateStage = .ready
                    self.showUpdate(true)
                case .failure(let e):
                    // In the background a failure stays silent: the next check tries again.
                    if self.updateShown { self.updateStage = .failed(e.message) } else { self.updateVersion = nil; self.updateStage = .available }
                }
            }
        }
    }

    private func pollUpdate() {
        guard case .downloading(let old) = updateStage else { updatePoll?.invalidate(); return }
        updater.handle("update_progress", args: [:]) { [weak self] r in
            guard let self, case .success(let v) = r, let p = v as? [String: Any] else { return }
            let total = (p["total"] as? NSNumber)?.doubleValue ?? 0, done = (p["downloaded"] as? NSNumber)?.doubleValue ?? 0
            let pct = total > 0 ? min(100, Int((done / total * 100).rounded())) : nil
            if pct != old { self.updateStage = .downloading(pct) }
        }
    }

    /// Later, or Cancel while it downloads. Not asked about again until the next launch; a
    /// downloaded update stays ready for Check for Updates.
    func dismissUpdate() {
        if updateStage == .installing { return }
        if let updateVersion { dismissedThisSession.insert(updateVersion) }
        showUpdate(false)
        if updateStage == .ready { return }
        updatePoll?.invalidate()
        updater.cancel()
        updateVersion = nil
        updateStage = .available
    }

    /// Not this version: it isn't offered again (Check for Updates still finds it).
    func skipUpdate() {
        guard let version = updateVersion, updateStage != .installing else { return }
        change(["skippedVersion": version]) { $0.skippedVersion = version }
        showUpdate(false)
        updater.cancel()
        updateVersion = nil
        updateStage = .available
    }

    /// The first launch of a newer version: offer to show what's new, for a while.
    private func noticeNewVersion() {
        let key = "crunch.lastVersion", now = updater.current, store = UserDefaults.standard
        let before = store.string(forKey: key)
        store.set(now, forKey: key)
        // A version too old to have kept the number still counts; a first install doesn't.
        guard now != "0.0.0", before.map({ Updater.newer(now, than: $0) }) ?? store.bool(forKey: "crunch.onboarded") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            withAnimation(Ease.popup(true, motion: self.motion)) { self.updatedTo = now }
            self.announceUpdate("Crunch was updated to \(now).")
            self.hideWhatsNew(after: 15)
        }
    }

    private func hideWhatsNew(after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, self.updatedTo != nil else { return }
            if self.toastsHeld { self.hideWhatsNew(after: 2) } else { self.closeWhatsNew() }
        }
    }

    func closeWhatsNew() {
        // It goes from under the pointer, which then never leaves it.
        toastsHeld = false
        withAnimation(Ease.popup(false, motion: motion)) { updatedTo = nil }
    }

    func showWhatsNew() {
        if let v = updatedTo, let url = URL(string: "https://github.com/sleepinstead/Crunch/releases/tag/v\(v)") { NSWorkspace.shared.open(url) }
        closeWhatsNew()
    }

    /// Install the downloaded update and restart into it.
    func installUpdate() {
        guard updateStage == .ready else { return }
        updateStage = .installing
        updater.handle("update_apply", args: [:]) { [weak self] result in
            DispatchQueue.main.async {
                if case .failure(let e) = result { self?.updateStage = .failed(e.message) }
            }
        }
    }

    // MARK: The canvas

    func cmd(_ op: String, _ args: [String: Any] = [:]) { canvas.command(op, args) }

    var selectedItems: [CanvasItem] { items.filter { selection.contains($0.id) } }
}

extension AppModel: CanvasHost {
    func canvasItemsChanged() {
        items = canvas.items
        updateNoteBar()
        // Something landed after going home (an upload finishing, a restore): its picture follows.
        if home { Saver.shared.save([:]) { [weak self] _ in self?.refreshPreviews() } }
    }
    func canvasSelectionChanged() { selection = canvas.store?.selection ?? []; updateNoteBar() }
    func canvasGroupsChanged() { groups = canvas.store?.groups ?? [:] }
    func canvasLoaded() {
        items = canvas.items
        groups = canvas.store?.groups ?? [:]
        loaded = true
    }
    func canvasView(_ view: BoardView, settled: Bool) {
        if zoom != view.zoom { zoom = view.zoom }
        updateNoteBar()
        if settled, let i = projects.firstIndex(where: { $0.id == activeId }) { projects[i].view = view }
    }
    func canvasInteracting(_ on: Bool) { interacting = on; updateNoteBar() }
    func canvasTextTool(_ on: Bool) { textTool = on }
    func canvasPending(_ count: Int) { pending = count }
    func canvasToast(_ text: String, error: Bool) { toast(text, error: error) }
    func canvasPressed() {
        leaveChrome()
        dismissTransient()
        if sidebarOpen && sidebarPeek { sidebarOpen = false; sidebarPeek = false }
        renameId = nil
        window?.makeFirstResponder(nil)
    }
    func canvasMenu(at point: CGPoint, world: CGPoint, kind: String) {
        popover = nil
        menu = ContextMenuState(point: point, world: world, kind: kind)
    }
    func canvasEndedEditing() { window?.makeFirstResponder(nil) }
    func canvasAccepts(_ pb: NSPasteboard) -> Bool {
        !modalOpen && !tour && !home && pb.availableType(from: Ingest.dropTypes) != nil
    }
    func canvasDrop(_ pb: NSPasteboard, at point: CGPoint) -> Bool { drop(pb, at: point) }
}

