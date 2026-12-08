import AppKit
import SwiftUI

struct Toast: Identifiable, Equatable {
    let id: Int
    let text: String
    let error: Bool
}

struct ContextMenuState: Equatable {
    let point: CGPoint
    let world: CGPoint
    let kind: String  // canvas | item | tab | layer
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
    @Published var projects: [Project] = []
    @Published var activeId: String? {
        didSet { if let activeId { UserDefaults.standard.set(activeId, forKey: "crunch.activeProject") } }
    }
    @Published var settings = AppSettings()
    @Published var panel: String?  // trash
    @Published var sidebarOpen = false
    @Published var renameId: String?
    @Published var toasts: [Toast] = []
    @Published var confirmDelete: Project? { didSet { if confirmDelete != nil { modalOpened() } } }
    @Published var showKeys = false { didSet { if showKeys { modalOpened() } } }
    @Published var urlDialog: Placement? { didSet { if urlDialog != nil { modalOpened() } } }
    @Published var tour = false { didSet { if tour { modalOpened() } } }
    /// The newer version that was found, how far it has got, and whether its card is showing.
    @Published var updateVersion: String?
    @Published var updateStage = UpdateStage.available
    @Published var updateShown = false
    private var updatePoll: Timer?
    private var updateTimer: Timer?
    @Published var menu: ContextMenuState?
    @Published var popover: String?  // add | background | zoom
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
    }

    var active: Project? { projects.first { $0.id == activeId } }

    /// The interface's tone: Settings › Interface theme, or the board's own (auto).
    var tone: Tone {
        switch settings.uiTheme {
        case "light": return .of(dark: false, accent: settings.accent)
        case "dark": return .of(dark: true, accent: settings.accent)
        default: return canvasTone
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
            showActive()
        }
        if !UserDefaults.standard.bool(forKey: "crunch.onboarded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.tour = true }
        }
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
            if !ps.contains(where: { $0.id == activeId }) { activeId = ps.first?.id }
        } catch {
            toast("Couldn’t load boards: \(error.localizedDescription)", error: true)
        }
    }

    /// Give the canvas the active board and the settings it uses.
    func showActive() {
        guard let p = active else { return }
        canvas.show(board: Board(id: p.id, pattern: p.pattern, bgColor: p.bgColor, density: p.density, view: p.view), settings: settings.canvas)
    }

    func select(board id: String) {
        guard id != activeId, projects.contains(where: { $0.id == id }) else { return }
        // Keep the old board's view (the canvas saves it; remember it here too).
        if let old = activeId, let i = projects.firstIndex(where: { $0.id == old }) { projects[i].view = canvas.view }
        activeId = id
        loaded = false
        items = []
        selection = []
        groups = [:]
        menu = nil
        popover = nil
        showActive()
    }

    // MARK: Toasts

    func toast(_ text: String, error: Bool = false) {
        toastId += 1
        let id = toastId
        withAnimation(Ease.standard(0.14, motion: motion)) { toasts = Array((toasts + [Toast(id: id, text: text, error: error)]).suffix(3)) }
        // VoiceOver reads it out (errors interrupt).
        if let w = window {
            NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: (error ? NSAccessibilityPriorityLevel.high : .medium).rawValue,
            ])
        }
        dismissToast(id, after: error ? 6 : 2.6)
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
        Task {
            do { try await LibraryAPI.updateSettings(patch) } catch { toast("Couldn’t save settings: \(error.localizedDescription)", error: true) }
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
            do { try await LibraryAPI.updateSettings(patch) } catch { toast("Couldn’t save settings: \(error.localizedDescription)", error: true) }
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
        if id == activeId { showActive() }
        var merged = saveTimers[id]?.patch ?? [:]
        merged.merge(patch) { _, n in n }
        saveTimers[id]?.timer.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, let pending = self.saveTimers.removeValue(forKey: id) else { return }
                do { try await LibraryAPI.updateProject(id, pending.patch) } catch { self.toast("Couldn’t save: \(error.localizedDescription)", error: true) }
            }
        }
        saveTimers[id] = (merged, timer)
    }

    func createBoard() {
        Task {
            do {
                let p = try await LibraryAPI.createProject("Untitled")
                projects.append(p)
                select(board: p.id)
                renameId = p.id
            } catch { toast(error.localizedDescription, error: true) }
        }
    }

    func delete(board target: Project) {
        Task {
            do {
                try await LibraryAPI.deleteProject(target.id)
                let idx = projects.firstIndex { $0.id == target.id } ?? 0
                var rest = projects.filter { $0.id != target.id }
                if rest.isEmpty { rest.append(try await LibraryAPI.createProject("Inspiration")) }
                let wasActive = activeId == target.id
                projects = rest
                if wasActive {
                    activeId = nil
                    select(board: rest[max(0, min(idx, rest.count - 1))].id)
                }
            } catch { toast(error.localizedDescription, error: true) }
        }
    }

    func reorder(_ ids: [String]) {
        projects = ids.compactMap { id in projects.first { $0.id == id } }
        Task {
            do { try await LibraryAPI.reorderProjects(ids) } catch { toast(error.localizedDescription, error: true) }
        }
    }

    /// Move a board one place left or right.
    func shift(board id: String, by: Int) {
        var ids = projects.map(\.id)
        guard let i = ids.firstIndex(of: id), i + by >= 0, i + by < ids.count else { return }
        ids.swapAt(i, i + by)
        reorder(ids)
    }

    /// Open the Settings window.
    func openSettings(_ page: SettingsPage? = nil) { (NSApp.delegate as? AppDelegate)?.showSettings(page) }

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
    func canvasItemsChanged() { items = canvas.items; updateNoteBar() }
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
        if renameId != nil { renameId = nil }
        window?.makeFirstResponder(nil)
    }
    func canvasMenu(at point: CGPoint, world: CGPoint, kind: String) {
        popover = nil
        menu = ContextMenuState(point: point, world: world, kind: kind)
    }
    func canvasEndedEditing() { window?.makeFirstResponder(nil) }
    func canvasAccepts(_ pb: NSPasteboard) -> Bool {
        !modalOpen && !tour && pb.availableType(from: Ingest.dropTypes) != nil
    }
    func canvasDrop(_ pb: NSPasteboard, at point: CGPoint) -> Bool { drop(pb, at: point) }
}

