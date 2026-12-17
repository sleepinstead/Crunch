import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The right-hand drawer (Recently deleted), exporting and importing, and the update dialog.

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

    static func width(in size: CGSize) -> CGFloat { min(380, size.width - 24) }

    var body: some View {
        let w = Self.width(in: size)
        VStack(spacing: 0) { content() }
            .frame(width: w, height: max(minHeight, size.height - 24))
            // Clip the content to the corners first, then draw the surface, hairline and shadow
            // outside it (clipping after the shadow cut it off: the panel vanished on light boards).
            .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.panel))
            .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).elevation(.panel, t, radius: Metric.Radius.panel))
            .offset(x: shown || motion == 0 ? 0 : w + 28)
            .opacity(shown ? 1 : 0)
            .animation(Ease.drawer(shown, motion: motion), value: shown)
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

extension AppModel {
    /// One canvas, with its images, as a .crunch file.
    func exportCanvas(_ id: String) {
        guard let p = projects.first(where: { $0.id == id }) else { return }
        if !home, id == activeId { canvas.finishEdit() }
        let safe = p.name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines)).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        export(canvases: [id], name: safe.isEmpty ? "Untitled" : safe, title: "Export Canvas")
    }

    /// Everything, as a backup.
    func exportLibrary(on host: NSWindow? = nil, done: @escaping () -> Void = {}) {
        export(canvases: nil, name: "crunch-backup-\(Date().formatted(.iso8601.year().month().day()))", title: "Export Library", on: host, done: done)
    }

    private func export(canvases ids: [String]?, name: String, title: String, on host: NSWindow? = nil, done: @escaping () -> Void = {}) {
        guard let window = host ?? window else { done(); return }
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name + ".crunch"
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
                    // With the last changes in it.
                    await self.savePending()
                    try await LibraryAPI.export(canvases: ids, to: dest)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                } catch { self.toast("Export failed", error: true) }
                done()
            }
        }
    }

    /// The canvases picked on the home page, as one .crunch file.
    func exportSelectedCanvases() {
        exportCanvases(recent.map(\.id).filter { homeSelection.contains($0) })
    }

    func exportCanvases(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        if ids.count == 1 { exportCanvas(ids[0]); return }
        export(canvases: ids, name: "\(ids.count) canvases", title: "Export Canvases")
    }

    func importBackup(on host: NSWindow? = nil, started: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        guard let window = host ?? window else { return }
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
            toast(r.skippedImages > 0 ? "Imported, \(r.skippedImages) skipped" : "Imported")
            await loadProjects()
        } catch {
            toast("Import failed", error: true)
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
                DrawerHeader(title: "Recently deleted", sub: "Click items to select them.") { model.panel = nil }
                ScrollView {
                    Group {
                        if failed {
                            VStack(spacing: 10) {
                                Text("Couldn’t load Recently deleted.")
                                Button("Try again", action: load).buttonStyle(BtnStyle(kind: .secondary, small: true))
                            }.foregroundStyle(t.text3).padding(.top, 40).frame(maxWidth: .infinity)
                        } else if let items {
                            if items.isEmpty {
                                Text("Nothing here. Deleted images, videos, files, text, notes and shapes will show up in this list.").foregroundStyle(t.text3)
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
                              text: "This can’t be undone. Image files that no canvas uses are removed from disk.",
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

    /// A click selects or deselects; ⇧ also selects the range from the last click.
    private func click(_ id: String, _ mods: NSEvent.ModifierFlags) {
        guard let items else { return }
        if mods.contains(.shift), let a = anchor, let i = items.firstIndex(where: { $0.id == a }), let j = items.firstIndex(where: { $0.id == id }) {
            selected.formUnion(items[min(i, j)...max(i, j)].map(\.id))
            return
        }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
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
        guard let board = model.activeId else { model.toast("Make a canvas first", error: true); return }
        Task {
            do {
                let r = try await LibraryAPI.restore(ids, fallback: board)
                items = items?.filter { !ids.contains($0.id) }
                selected.subtract(ids)
                if r.restored.contains(where: { $0.projectId == model.canvas.board?.id }) { model.cmd("reload") }
                model.refreshPreviews()
                if let elsewhere = r.restored.first(where: { $0.projectId != board }), let name = model.projects.first(where: { $0.id == elsewhere.projectId })?.name {
                    model.toast("Restored to \(name)")
                } else {
                    model.toast("Restored")
                }
            } catch { model.toast("Couldn’t restore", error: true) }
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
                model.toast("Deleted")
            } catch { model.toast("Couldn’t delete", error: true) }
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
                if let shape = item.shape {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shape").font(.jakarta(TypeSize.micro, 600)).foregroundStyle(t.text2)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.xs).fill(t.surfaceSunk))
                        ShapeGlyph(style: shape).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 10).padding(.bottom, 6)
                    }
                    .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(t.surface)).padding(1)
                } else if item.kind == "text" {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.note == nil ? "Text" : "Note").font(.jakarta(TypeSize.micro, 600)).foregroundStyle(item.note == nil ? t.text2 : .black.opacity(0.65))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.xs).fill(item.note == nil ? t.surfaceSunk : .black.opacity(0.08)))
                        Text(item.text ?? "").font(.jakarta(TypeSize.emphasis, 600)).lineSpacing(14 * 0.35 - 3).foregroundStyle(item.note == nil ? t.text : .hex(0x191919)).lineLimit(4)
                    }
                    .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(item.note.map { .hex($0.hex) } ?? t.surface)).padding(1)
                } else if item.kind == "video" || item.kind == "file" {
                    // A video's poster (with a play mark) or a file's preview, and its name.
                    VStack(spacing: 8) {
                        ZStack {
                            if let image {
                                Image(decorative: image, scale: 2).resizable().scaledToFit()
                            } else {
                                Icon(item.kind == "video" ? "sf:play.rectangle" : "sf:doc", size: 30).foregroundStyle(t.text3)
                            }
                            if item.kind == "video", image != nil {
                                Image(systemName: "play.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 28, height: 28).background(Circle().fill(Color.black.opacity(0.45)))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Text(item.fileName ?? (item.kind == "video" ? "Video" : "File")).font(.jakarta(TypeSize.caption, 600)).foregroundStyle(t.text)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(10)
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
                    Icon("Check", size: 11).foregroundStyle(t.accentText)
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
            let media = item.kind == "video" || item.kind == "file"
            guard let src = media ? item.thumb : item.src else { return }
            ImageStore.shared.load(src, size: 512, animated: false, wanted: { true }) { pic in
                if let pic { image = pic.still } else if !media { missing = true }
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
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(t.surface).elevation(.raised, t, radius: Metric.Radius.icon))
            }
            .buttonStyle(Plain(radius: 9, label: "Delete forever", focusId: id))
            .onHover { hover = $0 }
            .accessibilityLabel("Delete forever")
        }
    }
}

// MARK: Updates

/// The one place updates show, bottom right: available, downloading, then Install & Restart.
struct UpdateCard: View {
    static let width: CGFloat = 320
    let version: String
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t

    private var title: String {
        if case .failed = model.updateStage { return "Couldn’t update" }
        return "Crunch \(version)"
    }
    private var detail: String {
        switch model.updateStage {
        case .available: return "A new version is available."
        case .downloading(let pct): return pct.map { "Downloading… \($0)%" } ?? "Downloading…"
        case .ready: return "Ready to install."
        case .installing: return "Installing…"
        case .failed(let why): return why
        }
    }
    private var primary: (label: String, run: () -> Void)? {
        switch model.updateStage {
        case .available: return ("Download", model.downloadUpdate)
        case .downloading: return nil
        case .ready, .installing: return ("Restart", model.installUpdate)
        case .failed: return ("Try Again", model.downloadUpdate)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.jakarta(TypeSize.title, 600)).foregroundStyle(t.text).lineLimit(1)
                Text(detail).font(.jakarta(TypeSize.body, 400, tabular: true)).foregroundStyle(t.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .downloading(let pct) = model.updateStage {
                HStack(spacing: 12) {
                    GeometryReader { g in
                        Capsule().fill(t.accent).frame(width: g.size.width * CGFloat(pct ?? 0) / 100)
                            .animation(.easeOut(duration: 0.2), value: pct)
                    }
                    .frame(height: 6)
                    .background(Capsule().fill(t.border))
                    .accessibilityHidden(true)
                    Button("Cancel", action: model.dismissUpdate).buttonStyle(BtnStyle(kind: .secondary))
                }
            } else {
                HStack(spacing: 8) {
                    Button(action: model.skipUpdate) { Text("Skip").frame(maxWidth: .infinity) }.buttonStyle(BtnStyle(kind: .secondary, fill: true))
                    Button(action: model.dismissUpdate) { Text("Later").frame(maxWidth: .infinity) }.buttonStyle(BtnStyle(kind: .secondary, fill: true))
                    if let primary {
                        Button(action: primary.run) { Text(primary.label).frame(maxWidth: .infinity) }.buttonStyle(BtnStyle(kind: .primary, fill: true))
                    }
                }
                .disabled(model.updateStage == .installing)
            }
        }
        .padding(16)
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).elevation(.panel, t, radius: Metric.Radius.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Update")
    }
}

/// The website's contact form: questions, bugs and ideas.
@MainActor func openContact() {
    if let url = URL(string: "https://crunchdesign.pages.dev/contact") { NSWorkspace.shared.open(url) }
}
