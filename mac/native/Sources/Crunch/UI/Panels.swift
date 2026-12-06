import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The right-hand drawers (Settings, Recently deleted) and the update dialog.

/// A drawer on the right: glides in with a soft settle, eases out and fades at the very end.
struct Drawer<Content: View>: View {
    let name: String
    let shown: Bool
    let size: CGSize
    var minHeight: CGFloat = 0
    /// Escape and keys of its own (Recently deleted's selection); otherwise Escape closes it.
    var onEscape: (() -> Void)? = nil
    var keys: ((NSEvent) -> Bool)? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion

    var body: some View {
        let w = min(380, size.width - 24)
        VStack(spacing: 0) { content() }
            .frame(width: w, height: max(minHeight, size.height - 24))
            // Clip the content to the corners first, then draw the surface, hairline and shadow
            // outside it (clipping after the shadow cut it off: the panel vanished on light boards).
            .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.panel))
            .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).popShadow(t, radius: Metric.Radius.panel))
            .offset(x: shown || motion == 0 ? 0 : w + 28)
            .opacity(shown ? 1 : 0)
            .animation(shown ? (motion == 0 ? .linear(duration: 0.12) : .timingCurve(0.32, 0.72, 0, 1, duration: 0.3 * motion))
                             : (motion == 0 ? .linear(duration: 0.12) : .timingCurve(0.4, 0, 1, 1, duration: 0.12 * motion)), value: shown)
            .chrome(shown)
            .allowsHitTesting(shown)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
            // Last, so a closed drawer is gone from VoiceOver entirely.
            .accessibilityHidden(!shown)
            // Tab moves through the drawer's controls while it's open.
            .focusScope(name, active: shown, onEscape: onEscape, keys: keys)
            // Where it is, for closing it on a click outside (AppModel.closePanelIfOutside).
            .anchor("panel:\(name)")
            // 12 pt from the window's top, right and bottom edges.
            .padding(12)
            .frame(width: size.width, height: size.height, alignment: .topTrailing)
    }
}

struct DrawerHeader: View {
    let title: String, sub: String
    let onClose: () -> Void
    @Environment(\.tone) private var t
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.jakarta(TypeSize.title, 600)).kerning(-0.15).foregroundStyle(t.text).accessibilityAddTraits(.isHeader)
                    Text(sub).font(.jakarta(TypeSize.caption, 400)).foregroundStyle(t.text3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                IconButton(icon: "X", tip: "Close", action: onClose)
            }
            .padding(.leading, 16).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 12)
            Rectangle().fill(t.border).frame(height: 1)
        }
    }
}

// MARK: Settings

struct SettingsPanel: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var importing = false
    @State private var exporting = false
    @State private var frame: CGRect = .zero

    private var s: AppSettings { model.settings }

    var body: some View {
        Drawer(name: "Settings", shown: model.panel == "settings", size: size) {
            DrawerHeader(title: "Settings", sub: "Saved automatically on this machine.") { model.panel = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(text: "Images")
                    SetCard {
                        SetRow(title: "Corners", first: true) {
                            seg([(0.0, "Square"), (4.0, "Soft"), (10.0, "Round")], s.imageRadius) { v in model.change(["imageRadius": v]) { $0.imageRadius = v } }
                        }
                        SetRow(title: "Shadow") { Switch(on: s.imageShadow) { v in model.change(["imageShadow": v]) { $0.imageShadow = v } } }
                        SetRow(title: "New image size") { seg([("small", "S"), ("medium", "M"), ("large", "L")], s.imageSize) { v in model.change(["imageSize": v]) { $0.imageSize = v } } }
                        SetRow(title: "New image spacing") { seg([("tight", "Tight"), ("normal", "Normal"), ("loose", "Loose")], s.imageGap) { v in model.change(["imageGap": v]) { $0.imageGap = v } } }
                        SetRow(title: "Keep original web file", text: "Downloads the full file. GIFs stay animated.") {
                            Switch(on: s.preferOriginal) { v in model.change(["preferOriginal": v]) { $0.preferOriginal = v } }
                        }
                    }
                    SectionLabel(text: "Canvas")
                    SetCard {
                        SetRow(title: "Snapping", text: "Hold ⌘ while dragging to move freely.", first: true) {
                            Switch(on: s.snapping) { v in model.change(["snapping": v]) { $0.snapping = v } }
                        }
                        SetRow(title: "Snap to equal spacing") {
                            Switch(on: s.snapping && s.snapSpacing) { v in if s.snapping { model.change(["snapSpacing": v]) { $0.snapSpacing = v } } }
                                .opacity(s.snapping ? 1 : 0.4).allowsHitTesting(s.snapping)
                        }
                        SetRow(title: "Show size while selected") { Switch(on: s.showSizeLabel) { v in model.change(["showSizeLabel": v]) { $0.showSizeLabel = v } } }
                        SetRow(title: "Paste images") { seg([("cursor", "At cursor"), ("center", "In center")], s.pasteAt) { v in model.change(["pasteAt": v]) { $0.pasteAt = v } } }
                        SetRow(title: "Scroll wheel", text: "Pinch always zooms.") { seg([("pan", "Pan"), ("zoom", "Zoom")], s.wheel) { v in model.change(["wheel": v]) { $0.wheel = v } } }
                    }
                    SectionLabel(text: "Text")
                    SetCard {
                        SetRow(title: "New text size", first: true) { seg([("small", "S"), ("medium", "M"), ("large", "L")], s.textSize) { v in model.change(["textSize": v]) { $0.textSize = v } } }
                    }
                    SectionLabel(text: "Appearance")
                    SetCard {
                        SetRow(title: "Interface theme", text: "Auto follows the board.", first: true) {
                            seg([("auto", "Auto"), ("light", "Light"), ("dark", "Dark")], s.uiTheme) { v in model.change(["uiTheme": v]) { $0.uiTheme = v } }
                        }
                        SetRow(title: "Animation speed") {
                            seg([("snappy", "Snappy"), ("normal", "Normal"), ("relaxed", "Relaxed")], s.motionSpeed) { v in model.change(["motionSpeed": v]) { $0.motionSpeed = v } }
                        }
                        SetRow(title: "Reduce motion") { seg([("system", "System"), ("on", "Always")], s.reduceMotion) { v in model.change(["reduceMotion": v]) { $0.reduceMotion = v } } }
                        SetRow(title: "Show logo") { Switch(on: s.showName) { v in model.change(["showName": v]) { $0.showName = v } } }
                        SetRow(title: "Fade dock while dragging") { Switch(on: s.fadeDock) { v in model.change(["fadeDock": v]) { $0.fadeDock = v } } }
                        SetRow(title: "Sidebar on hover", text: "From the left edge.") {
                            seg([("off", "Off"), ("narrow", "Edge"), ("wide", "Wide")], s.sidebarEdge) { v in model.change(["sidebarEdge": v]) { $0.sidebarEdge = v } }
                        }
                    }
                    UpdatesSection()
                    SectionLabel(text: "Help")
                    SetCard {
                        SetRow(title: "Welcome tour", text: "Pasting, snapping, groups and boards.", first: true) {
                            Button("Show tour") { model.panel = nil; model.tour = true }.buttonStyle(BtnStyle(kind: .secondary, small: true))
                        }
                        SetRow(title: "Feedback", text: "Report a bug or suggest an idea.") {
                            Button("Send Feedback") { openFeedback() }.buttonStyle(BtnStyle(kind: .secondary, small: true))
                        }
                    }
                    SectionLabel(text: "New projects")
                    SetCard {
                        SetRow(title: "Pattern", first: true) {
                            Segmented(options: [SegOption(id: "dots", label: "Dots", icon: "Grip"), SegOption(id: "grid", label: "Grid", icon: "Grid3x3"), SegOption(id: "plain", label: "Plain", icon: "Square")],
                                      selection: s.newPattern, compact: true) { v in model.change(["newPattern": v]) { $0.newPattern = v } }
                                .fixedSize()
                        }
                        SetRow(title: "Background") {
                            HStack(spacing: 6) {
                            FillRow(id: "new-color", color: s.newColor, autoColor: s.newColor, allowAuto: false, title: "New canvas color", swatches: boardSwatches, host: model.panelFrames["panel:Settings"] ?? frame,
                                    onCommit: { c in if let c { model.change(["newColor": c]) { $0.newColor = c } } },
                                    onPreview: { c in model.change(["newColor": c]) { $0.newColor = c } })
                                .frame(width: 112)
                            ForEach(boardSwatches, id: \.self) { c in
                                Swatch(color: c, on: s.newColor.uppercased() == c, ring: false) { model.change(["newColor": c]) { $0.newColor = c } }
                            }
                            }
                        }
                    }
                    SectionLabel(text: "Library")
                    SetCard {
                        SetRow(title: "Auto-empty", text: "Recently deleted, after", first: true) {
                            seg([(0, "Never"), (30, "30 days"), (90, "90 days")], s.trashDays) { v in model.change(["trashDays": v]) { $0.trashDays = v } }
                        }
                        SetRow(title: "Export everything", text: "Everything, in one .crunch file.") {
                            Button("Export") { model.exportLibrary(done: { exporting = false }); exporting = true }
                                .buttonStyle(BtnStyle(kind: .secondary, small: true)).disabled(exporting)
                        }
                        SetRow(title: "Import a backup", text: "Adds its boards next to yours.") {
                            Button("Import") {
                                model.importBackup(started: { importing = true }, done: { importing = false })
                            }
                            .buttonStyle(BtnStyle(kind: .secondary, small: true)).disabled(importing)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 16)
            }
        }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
    }

    private func seg<T: Hashable>(_ opts: [(T, String)], _ value: T, _ on: @escaping (T) -> Void) -> some View {
        Segmented(options: opts.map { SegOption(id: $0.0, label: $0.1) }, selection: value, compact: true, onSelect: on)
    }
}

/// Settings › Updates: this version, a manual check, and every published version (a dialog).
struct UpdatesSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var status: String?
    @State private var checking = false

    var body: some View {
        SectionLabel(text: "Updates")
        SetCard {
            // One line each and fixed labels: checking never moves anything.
            SetRow(title: "Crunch \(model.updater.current)", text: checking ? "Checking…" : status ?? "Checks GitHub at launch.", first: true) {
                Button("Check for Updates", action: check).buttonStyle(BtnStyle(kind: .secondary, small: true)).disabled(checking)
            }
            SetRow(title: "All versions", text: "Install any published version.") {
                Button("Show Versions") { model.showVersions = true }.buttonStyle(BtnStyle(kind: .secondary, small: true))
            }
        }
    }

    static func day(_ iso: String?) -> String {
        guard let iso else { return "" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        return d.map { $0.formatted(.dateTime.day().month(.abbreviated).year()) } ?? ""
    }

    private func check() {
        checking = true
        status = nil
        model.updater.handle("update_check", args: [:]) { result in
            DispatchQueue.main.async {
                checking = false
                switch result {
                case .success(let v):
                    if let info = v as? [String: Any], let version = info["version"] as? String {
                        model.panel = nil
                        model.updateOffer = UpdateOffer(version: version, current: model.updater.current, notes: info["notes"] as? String ?? "", allowSkip: true)
                    } else { status = "You have the newest version." }
                case .failure(let e): status = e.message
                }
            }
        }
    }

}

extension AppModel {
    func exportLibrary(done: @escaping () -> Void = {}) {
        guard let window else { done(); return }
        let panel = NSSavePanel()
        panel.title = "Export Library"
        let day = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "crunch-backup-\(day).crunch"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if UserDefaults.standard.string(forKey: "NSNavLastRootDirectory") == nil {
            panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, var dest = panel.url, let self else { done(); return }
            if dest.pathExtension.lowercased() != "crunch" { dest.appendPathExtension("crunch") }
            Task {
                do {
                    try await LibraryAPI.exportLibrary(to: dest)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                } catch { self.toast("Export failed: \(error.localizedDescription)", error: true) }
                done()
            }
        }
    }

    func importBackup(started: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "crunch") ?? .data]
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url, let self else { return }
            started()
            Task { await self.importBackup(url); done() }
        }
    }

    /// Import a .crunch file (also from Finder: double-click or drop on the Dock icon).
    func importBackup(_ url: URL) async {
        do {
            let r = try await LibraryAPI.importLibrary(from: url)
            let skipped = r.skippedImages > 0 ? " \(r.skippedImages) image\(r.skippedImages == 1 ? "" : "s") couldn’t be read." : ""
            toast("Imported \(r.projects) board\(r.projects == 1 ? "" : "s") and \(r.images) image\(r.images == 1 ? "" : "s").\(skipped)")
            await loadProjects()
        } catch {
            toast("Import failed: \(error.localizedDescription)", error: true)
        }
    }
}

// MARK: Recently deleted

struct TrashPanel: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var items: [TrashItem]?
    @State private var failed = false
    @State private var selected: Set<String> = []
    /// Where a ⇧-click range starts.
    @State private var anchor: String?

    var body: some View {
        ZStack {
            Drawer(name: "Recently deleted", shown: model.panel == "trash", size: size, minHeight: 240,
                   onEscape: { if selected.isEmpty { model.panel = nil } else { selected = [] } },
                   keys: keys) {
                DrawerHeader(title: "Recently deleted", sub: "Click to select; ⌘ or ⇧ to select more.") { model.panel = nil }
                ScrollView {
                    Group {
                        if failed {
                            VStack(spacing: 10) {
                                Text("Couldn’t load Recently deleted.")
                                Button("Try again", action: load).buttonStyle(BtnStyle(kind: .secondary, small: true))
                            }.foregroundStyle(t.text3).padding(.top, 40).frame(maxWidth: .infinity)
                        } else if let items {
                            if items.isEmpty {
                                Text("Nothing here. Deleted images and text will show up in this list.").foregroundStyle(t.text3)
                                    .multilineTextAlignment(.center).padding(.top, 40).frame(maxWidth: .infinity)
                            } else {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                                    ForEach(items) { card($0) }
                                }
                                // A click between the cards clears the selection.
                                .background(PressArea(onClick: { _, _ in selected = [] }))
                            }
                        } else {
                            Text("Loading…").foregroundStyle(t.text3).padding(.top, 40).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 16)
                }
                if let items, !items.isEmpty {
                    Rectangle().fill(t.border).frame(height: 1)
                    // The footer acts on the selection when there is one, else on everything.
                    HStack(spacing: 8) {
                        if selected.isEmpty {
                            Button("Restore all") { restore(items.map(\.id)) }.buttonStyle(BtnStyle(kind: .secondary))
                            Spacer()
                            Button("Empty") { model.trashConfirm = TrashConfirm(ids: nil, before: items.map(\.deletedAt).max(), count: items.count) }
                                .buttonStyle(BtnStyle(kind: .ghostDanger))
                        } else {
                            Text("\(selected.count) selected").font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text2)
                            Spacer()
                            Button("Restore") { restore(Array(selected)) }.buttonStyle(BtnStyle(kind: .secondary))
                            Button("Delete") { deleteSelected() }.buttonStyle(BtnStyle(kind: .ghostDanger))
                        }
                    }
                    .frame(height: Metric.control)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            if let c = model.trashConfirm {
                Color.hex(0x0F0F0F, 0.2).ignoresSafeArea().chrome().onTapGesture { model.trashConfirm = nil }.accessibilityHidden(true)
                    .transition(.opacity)
                ConfirmDialog(title: c.before != nil ? "Delete all \(c.count) items forever?" : c.count > 1 ? "Delete \(c.count) items forever?" : "Delete this forever?",
                              text: "This can’t be undone. Image files that no board uses are removed from disk.",
                              confirm: "Delete forever", onConfirm: { purge(c) }, onClose: { model.trashConfirm = nil })
                    .chrome()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .onChange(of: model.panel) { p in
            selected = []
            if p == "trash" { load() }
        }
    }

    private func card(_ it: TrashItem) -> some View {
        TrashCard(item: it, selected: selected.contains(it.id),
                  onClick: { mods in click(it.id, mods) },
                  onRestore: { restore([it.id]) },
                  onDelete: { model.trashConfirm = TrashConfirm(ids: [it.id], before: nil, count: 1) })
    }

    /// Finder's rules: a click selects one, ⌘ adds or removes, ⇧ selects the range from the last click.
    private func click(_ id: String, _ mods: NSEvent.ModifierFlags) {
        guard let items else { return }
        if mods.contains(.shift), let a = anchor, let i = items.firstIndex(where: { $0.id == a }), let j = items.firstIndex(where: { $0.id == id }) {
            selected.formUnion(items[min(i, j)...max(i, j)].map(\.id))
            return
        }
        if mods.contains(.command) {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        } else {
            selected = [id]
        }
        anchor = id
    }

    private func deleteSelected() {
        guard !selected.isEmpty else { return }
        model.trashConfirm = TrashConfirm(ids: Array(selected), before: nil, count: selected.count)
    }

    /// ⌘A selects every card; Delete asks to delete the selection.
    private func keys(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers?.lowercased() == "a", let items {
            selected = Set(items.map(\.id))
            return true
        }
        if (e.keyCode == 51 || e.keyCode == 117), !selected.isEmpty {
            deleteSelected()
            return true
        }
        return false
    }

    private func load() {
        failed = false
        Task {
            do { items = try await LibraryAPI.trash() } catch { failed = true }
        }
    }

    private func restore(_ ids: [String]) {
        guard let board = model.activeId else { model.toast("Open a board first, then restore.", error: true); return }
        Task {
            do {
                let r = try await LibraryAPI.restore(ids, fallback: board)
                items = items?.filter { !ids.contains($0.id) }
                selected.subtract(ids)
                if r.restored.contains(where: { $0.projectId == board }) { model.cmd("reload") }
                if let elsewhere = r.restored.first(where: { $0.projectId != board }), let name = model.projects.first(where: { $0.id == elsewhere.projectId })?.name {
                    model.toast("Restored to “\(name)”")
                }
                model.toast(r.restored.count > 1 ? "Restored \(r.restored.count) layers" : "Restored")
            } catch { model.toast(error.localizedDescription, error: true) }
        }
    }

    private func purge(_ c: TrashConfirm) {
        Task {
            do {
                if let before = c.before {
                    // Only what was listed: anything deleted since stays.
                    try await LibraryAPI.purge(before: before)
                    items = items?.filter { $0.deletedAt > before }
                } else if let ids = c.ids {
                    try await LibraryAPI.purge(ids: ids)
                    items = items?.filter { !ids.contains($0.id) }
                    selected.subtract(ids)
                }
                model.toast("Deleted forever")
            } catch { model.toast(error.localizedDescription, error: true) }
        }
    }
}

private struct TrashCard: View {
    let item: TrashItem
    let selected: Bool
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void
    @Environment(\.tone) private var t
    @State private var hover = false
    @State private var image: CGImage?
    @State private var missing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.surfaceSunk).allowsHitTesting(false)
                // The card's own clicks (select); its pictures don't take them, its buttons do.
                PressArea(onClick: { _, mods in onClick(mods) })
                Group {
                if item.kind == "text" {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Text").font(.jakarta(TypeSize.micro, 600)).foregroundStyle(t.text2)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.xs).fill(t.surfaceSunk))
                        Text(item.text ?? "").font(.jakarta(TypeSize.emphasis, 600)).lineSpacing(14 * 0.35 - 3).foregroundStyle(t.text).lineLimit(4)
                    }
                    .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(t.surface)).padding(1)
                } else if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFit()
                } else if missing {
                    Text("File missing").font(.jakarta(TypeSize.caption, 400)).foregroundStyle(t.text3).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                }
                .allowsHitTesting(false)
                FocusWithin(ids: ["restore-\(item.id)", "delete-\(item.id)"]) { within in
                    HStack(spacing: 6) {
                        Button(action: onRestore) { Label { Text("Restore") } icon: { Icon("RotateCcw", size: 13) } }
                            .labelStyle(TightLabel()).buttonStyle(BtnStyle(kind: .secondary, small: true, focusId: "restore-\(item.id)"))
                        Spacer()
                        DangerIcon(id: "delete-\(item.id)", action: onDelete).tooltip("Delete forever")
                    }
                    .padding(6)
                    .opacity(hover || within ? 1 : 0)
                    .offset(y: hover || within ? 0 : 4)
                    .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.15), value: hover || within)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.group))
            .insetRing(selected ? t.accent : t.border, radius: Metric.Radius.group, width: selected ? 2 : 1)
            .overlay(alignment: .topLeading) {
                if selected {
                    Icon("Check", size: 11).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(t.accent))
                        .padding(7)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.12), value: selected)
            .focusItem("card-\(item.id)", label: item.kind == "text" ? item.text : "Image", radius: 10,
                       activate: { onClick(NSApp.currentEvent?.modifierFlags ?? []) })
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.kind == "text" ? "Text: \(item.text ?? "")" : "Image from \(item.projectName)")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            // Its buttons show on hover only: VoiceOver gets them as actions.
            .accessibilityAction { onClick([]) }
            .accessibilityAction(named: "Restore", onRestore)
            .accessibilityAction(named: "Delete forever", onDelete)
            HStack(spacing: 8) {
                (Text(item.projectName).foregroundColor(t.text2) + Text(item.projectExists ? "" : " (deleted)").foregroundColor(t.text3))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(Self.ago(item.deletedAt)).foregroundStyle(t.text3)
            }
            .font(.jakarta(TypeSize.caption, 500))
        }
        .onHover { hover = $0 }
        .onAppear {
            guard item.kind != "text" else { return }
            ImageStore.shared.load(item.src, size: 512, animated: false, wanted: { true }) { pic in
                if let pic { image = pic.still } else { missing = true }
            }
        }
    }

    static func ago(_ ts: Double) -> String {
        let s = max(1, Int(((Date().timeIntervalSince1970 * 1000 - ts) / 1000).rounded()))
        if s < 60 { return "just now" }
        let m = Int((Double(s) / 60).rounded())
        if m < 60 { return "\(m)m ago" }
        let h = Int((Double(m) / 60).rounded())
        if h < 24 { return "\(h)h ago" }
        let d = Int((Double(h) / 24).rounded())
        return d < 30 ? "\(d)d ago" : Date(timeIntervalSince1970: ts / 1000).formatted(date: .numeric, time: .omitted)
    }

    private struct DangerIcon: View {
        let id: String
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Icon("Trash2", size: 16).foregroundStyle(hover ? t.danger : t.text2)
                    .frame(width: Metric.icon, height: Metric.icon)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(t.surface).raisedShadow(t, radius: Metric.Radius.icon))
            }
            .buttonStyle(Plain(radius: 9, label: "Delete forever", focusId: id))
            .onHover { hover = $0 }
            .accessibilityLabel("Delete forever")
        }
    }
}

// MARK: Versions dialog

/// Every published version, newest first: the installed one marked, any other installable
/// (older ones too), a skipped one labelled.
struct VersionsDialog: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var list: [[String: Any]]?
    @State private var error: String?

    var body: some View {
        DialogBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        DialogTitle(text: "All versions")
                        Text("You have Crunch \(model.updater.current).").font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text2)
                    }
                    Spacer()
                    IconButton(icon: "X", tip: "Close") { model.showVersions = false }
                }
                Group {
                    if let list {
                        if list.isEmpty {
                            note("No published versions yet.")
                        } else {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(Array(list.enumerated()), id: \.offset) { i, r in row(r, first: i == 0) }
                                }
                                .padding(.horizontal, 12)
                            }
                            .frame(maxHeight: 320)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.surfaceSunk))
                        }
                    } else if let error {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(error).font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.danger).fixedSize(horizontal: false, vertical: true)
                            Button("Try Again", action: load).buttonStyle(BtnStyle(kind: .secondary, small: true))
                        }
                    } else {
                        note("Loading…")
                    }
                }
                .padding(.top, 14)
            }
        }
        .focusScope("versions", defaultAction: { model.showVersions = false })
        .onAppear(perform: load)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text3).frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.surfaceSunk))
    }

    @ViewBuilder private func row(_ r: [String: Any], first: Bool) -> some View {
        let v = r["version"] as? String ?? ""
        VStack(spacing: 0) {
            if !first { Rectangle().fill(t.border).frame(height: 1) }
            HStack(spacing: 10) {
                Text(v).font(.jakarta(TypeSize.body, 600, tabular: true)).foregroundStyle(t.text)
                Text(UpdatesSection.day(r["date"] as? String)).font(.jakarta(TypeSize.caption, 400)).foregroundStyle(t.text3).frame(maxWidth: .infinity, alignment: .leading)
                if r["installed"] as? Bool == true {
                    Text("Installed").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text2).frame(height: Metric.small)
                } else {
                    if v == model.settings.skippedVersion { Text("Skipped").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3) }
                    Button("Install") {
                        model.showVersions = false
                        model.panel = nil
                        model.updateOffer = UpdateOffer(version: v, current: model.updater.current, notes: r["notes"] as? String ?? "", allowSkip: false)
                    }
                    .buttonStyle(BtnStyle(kind: .secondary, small: true))
                }
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private func load() {
        list = nil
        error = nil
        model.updater.handle("update_versions", args: [:]) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let v): list = v as? [[String: Any]] ?? []
                case .failure(let e): error = e.message
                }
            }
        }
    }
}

// MARK: Update dialog

/// An update, in two steps as macOS does them: Download (with progress), then it stops at
/// Install & Restart. Cancel, Escape or closing drops the download at any point before installing.
/// "Notes", in the version line's grey; darker on hover.
private struct NotesLink: View {
    let open: Bool
    let action: () -> Void
    @Environment(\.tone) private var t
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("Notes")
                Icon("ChevronDown", size: 11).rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.jakarta(TypeSize.caption, 500))
            .foregroundStyle(hover ? t.text2 : t.text3)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: Metric.Radius.sm, label: open ? "Hide release notes" : "Release notes"))
        .onHover { hover = $0 }
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

struct UpdateDialog: View {
    let offer: UpdateOffer
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var progress: [String: Any]?
    @State private var poll: Timer?
    @State private var sweep = false
    @State private var notesOpen = false

    private var stage: String { progress?["stage"] as? String ?? "" }
    private var downloading: Bool { stage == "downloading" }
    private var ready: Bool { stage == "ready" }
    /// Installing or restarting: nothing can stop it now.
    private var installing: Bool { stage == "installing" || stage == "restarting" }
    private var newer: Bool { Updater.newer(offer.version, than: offer.current) }
    private var pct: Int? {
        guard let p = progress else { return nil }
        let total = (p["total"] as? NSNumber)?.doubleValue ?? 0
        let done = (p["downloaded"] as? NSNumber)?.doubleValue ?? 0
        return total > 0 ? min(100, Int((done / total * 100).rounded())) : nil
    }
    private var lines: [String] {
        offer.notes.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression).replacingOccurrences(of: "^\\s*[-*]\\s+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    private var primaryLabel: String {
        if stage == "failed" { return "Try Again" }
        if ready || installing { return "Install & Restart" }
        return newer ? "Download Update" : "Download \(offer.version)"
    }

    var body: some View {
        DialogBox {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(text: newer ? "Crunch \(offer.version) is available" : "Install Crunch \(offer.version)?")
                // The version line, with a quiet link to the notes at its end.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("You have version \(offer.current).\(newer ? "" : " This is an older version; your library stays as it is.")")
                        .font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !lines.isEmpty { NotesLink(open: notesOpen) { withAnimation(Ease.standard(0.2, motion: model.motion)) { notesOpen.toggle() } } }
                }
                .padding(.top, 4)
                // The notes open in place, in a box of fixed height that scrolls.
                if !lines.isEmpty {
                    if notesOpen {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•"); Text(l).fixedSize(horizontal: false, vertical: true) }
                                        .font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 140)
                        .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.surfaceSunk))
                        .padding(.top, 8)
                        .transition(.opacity)
                    }
                }
                // Always shown (empty until Download), so the dialog never changes size.
                Group {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(t.surfaceSunk).overlay(Capsule().strokeBorder(t.border, lineWidth: 1))
                                if ready {
                                    Capsule().fill(t.accent)
                                } else if !downloading && !installing {
                                    EmptyView()
                                } else if let pct, downloading {
                                    Capsule().fill(t.accent).frame(width: g.size.width * CGFloat(pct) / 100).animation(.easeOut(duration: 0.2), value: pct)
                                } else {
                                    Capsule().fill(t.accent).frame(width: g.size.width * 0.35)
                                        .offset(x: sweep ? g.size.width * 0.35 * 2.1 : -g.size.width * 0.35 * 0.2)
                                        .animation(model.motion == 0 ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: sweep)
                                        .onAppear { sweep = true }
                                }
                            }
                            .clipShape(Capsule())
                        }
                        .frame(height: 6)
                        Text(status).font(.jakarta(TypeSize.caption, 500, tabular: true)).foregroundStyle(stage == "failed" ? t.danger : t.text2).lineLimit(1)
                            .help(status)
                    }
                    .padding(.top, 14)
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: 8) {
                    if offer.allowSkip {
                        Button("Skip This Version") {
                            model.change(["skippedVersion": offer.version]) { $0.skippedVersion = offer.version }
                            model.updateOffer = nil
                        }
                        .buttonStyle(BtnStyle(kind: .ghost)).disabled(installing)
                    }
                    Spacer()
                    Button("Cancel") {
                        model.dismissedThisSession.insert(offer.version)
                        model.updateOffer = nil
                    }
                    .buttonStyle(BtnStyle(kind: .secondary)).disabled(installing)
                    Button(primaryLabel, action: primary)
                        .buttonStyle(KeyButtonStyle(look: .auto, padX: 14)).disabled(downloading || installing)
                }
                .padding(.top, 20)
            }
        }
        // Return runs the primary button (Download, then Install & Restart); Tab reaches the others.
        .focusScope("update", defaultAction: { if !downloading && !installing { primary() } })
        .onDisappear {
            poll?.invalidate()
            model.updateBusy = false
            // Closed before installing: stop the download, drop what was downloaded.
            if !installing { model.updater.cancel() }
        }
    }

    private var status: String {
        switch stage {
        case "downloading": return pct.map { "Downloading… \($0)%" } ?? "Downloading…"
        case "ready": return "Downloaded. Crunch restarts to finish installing."
        case "installing": return "Installing…"
        case "restarting": return "Restarting Crunch…"
        case "failed": return (progress?["error"] as? String) ?? "The update couldn’t be installed."
        default: return "Not downloaded yet."
        }
    }

    private func primary() {
        if ready { install() } else { download() }
    }

    private func download() {
        progress = ["stage": "downloading", "downloaded": 0]
        watch()
        model.updater.handle("update_download", args: ["version": offer.version]) { r in
            DispatchQueue.main.async {
                if case .failure(let e) = r, stage != "idle" {
                    poll?.invalidate()
                    progress = ["stage": "failed", "error": e.message]
                }
            }
        }
    }

    private func install() {
        model.updateBusy = true
        progress = ["stage": "installing"]
        watch()
        model.updater.handle("update_apply", args: [:]) { r in
            DispatchQueue.main.async {
                if case .failure(let e) = r {
                    poll?.invalidate()
                    model.updateBusy = false
                    progress = ["stage": "failed", "error": e.message]
                }
            }
        }
    }

    /// Follows the updater's progress until it stops (ready, failed) or restarts.
    private func watch() {
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { timer in
            model.updater.handle("update_progress", args: [:]) { r in
                DispatchQueue.main.async {
                    guard case .success(let v) = r, let p = v as? [String: Any] else { return }
                    progress = p
                    let s = p["stage"] as? String ?? ""
                    if s == "ready" || s == "failed" || s == "idle" {
                        timer.invalidate()
                        if s != "ready" { model.updateBusy = false }
                    }
                }
            }
        }
    }
}

/// The website's feedback form, with this Crunch's and this Mac's versions filled in.
@MainActor func openFeedback(type: String = "bug") {
    var c = URLComponents(string: "https://crunchdesign.pages.dev/feedback")!
    let os = ProcessInfo.processInfo.operatingSystemVersion
    c.queryItems = [
        URLQueryItem(name: "v", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
        URLQueryItem(name: "os", value: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"),
        URLQueryItem(name: "type", value: type),
    ]
    if let url = c.url { NSWorkspace.shared.open(url) }
}
