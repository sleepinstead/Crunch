import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The home page: every canvas as a rounded square preview, its name and when it was last used on it
// while pointed at, after a big plus that makes a new one.

struct HomeView: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @ObservedObject private var previews = CanvasPreviews.shared
    @Environment(\.tone) private var t

    private var ground: Color { t.dark ? .hex(0x191919) : .hex(0xF7F7F6) }
    private static let margin: CGFloat = 32
    /// Each card's frame on the page, for drag-to-select.
    @State private var frames: [String: CGRect] = [:]
    @State private var box: CGRect?
    @State private var boxStart: CGPoint?
    @State private var boxBase: Set<String> = []

    private func frameOf(_ id: String) -> some View {
        GeometryReader { g in Color.clear.preference(key: CardFrames.self, value: [id: g.frame(in: .named("homeGrid"))]) }
    }

    private func pickBox(to p: CGPoint) {
        guard let s = boxStart else { return }
        let r = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        box = r
        let hit = Set(model.homeCanvases.map(\.id).filter { frames[$0]?.intersects(r) == true })
        let next = boxBase.union(hit)
        if next != model.homeSelection { model.homeSelection = next }
    }

    var body: some View {
        // Filtered and sorted once per update, not once per use.
        let canvases = model.homeCanvases
        ZStack(alignment: .top) {
            ground
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        FilterRow()
                        if model.homeLayout == "list" {
                            LazyVStack(spacing: 4) {
                                ListHeader()
                                ForEach(canvases) { p in CanvasRow(project: p, model: model, picked: model.homeSelection.contains(p.id), renaming: model.renameId == p.id, image: previews.images[p.id]).equatable().background(frameOf(p.id)) }
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 24, alignment: .top)], alignment: .leading, spacing: 24) {
                                ForEach(canvases) { p in
                                    CanvasCard(project: p, model: model, picked: model.homeSelection.contains(p.id), renaming: model.renameId == p.id,
                                               menuOpen: model.menu?.kind == "card" && model.menu?.projectId == p.id, image: previews.images[p.id],
                                               dropHere: model.homeDropTarget == p.id).equatable()
                                        .background(frameOf(p.id))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Self.margin).padding(.top, 84).padding(.bottom, model.homeSelection.isEmpty ? 56 : 110)
                    .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
                    .coordinateSpace(name: "homeGrid")
                    .onPreferenceChange(CardFrames.self) { frames = $0 }
                    // A click between the cards finishes renaming and lets go of the picked ones; a drag
                    // from there draws a box and picks the canvases it touches (⌘ or ⇧ adds to them).
                    .background(PressArea(onClick: { _, _ in model.window?.makeFirstResponder(nil); model.homeSelection = [] },
                                          onDrag: { p in pickBox(to: p) }, onDragEnd: { box = nil; boxStart = nil },
                                          onDragBegin: { p, mods in
                                              model.window?.makeFirstResponder(nil)
                                              boxStart = p
                                              boxBase = mods.contains(.command) || mods.contains(.shift) ? model.homeSelection : []
                                          }))
                    .overlay(alignment: .topLeading) {
                        if let box {
                            RoundedRectangle(cornerRadius: 3).fill(t.accent.opacity(0.08))
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(t.accent.opacity(0.6), lineWidth: 1))
                                .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .top) {
                        if canvases.isEmpty && !model.homeQuery.isEmpty {
                            Text("No canvases match").font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text3).padding(.top, 140)
                        } else if model.projects.isEmpty && model.projectsLoaded {
                            VStack(spacing: 6) {
                                Text("No canvases yet").font(.jakarta(TypeSize.emphasis, 600)).foregroundStyle(t.text)
                                Text("Make one to start collecting.").font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text3)
                                Button { model.newBoard() } label: { Label { Text("New canvas") } icon: { Icon("Plus", size: 15) } }
                                    .labelStyle(TightLabel()).buttonStyle(BtnStyle(kind: .primary))
                                    .padding(.top, 12)
                            }
                            .padding(.top, 160)
                        }
                    }
                }
                .onAppear { model.chrome.reveal = { id in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } }
                .onDisappear { model.chrome.reveal = nil }
            }
            topBar
            SelectionBar().frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 26)
        }
        .frame(width: size.width, height: size.height)
        .chrome()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Home")
    }

    /// The window's buttons, where the sidebar has them; the row between drags the window.
    private var topBar: some View {
        ZStack {
            // Cards scroll away under it.
            ground.overlay(alignment: .bottom) { Rectangle().fill(t.border).frame(height: 1) }
            WindowDragArea()
            HStack(spacing: 2) {
                TrafficLights()
                Spacer()
                SearchBox().padding(.trailing, 6)
                IconButton(icon: "Archive", on: model.panel == "trash", tip: "Recently deleted") { model.toggle(panel: "trash") }.anchor("open:trash")
                IconButton(icon: "Settings", tip: "Settings", tipKey: model.key("settings")) { model.openSettings() }
            }
            .padding(.leading, 23).padding(.trailing, 17)
        }
        // The same room above and below the buttons, which stay where the sidebar has them.
        .frame(height: SidebarView.headerHeight + 2 * SidebarView.top)
    }
}

/// Above the canvases: how many there are, then the order, grid or list, Import and New canvas.
private struct FilterRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    private var heading: String {
        let all = model.projects.count
        if !model.homeQuery.trimmingCharacters(in: .whitespaces).isEmpty { return "\(model.homeCanvases.count) of \(all)" }
        return all == 1 ? "1 canvas" : "\(all) canvases"
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(heading)
                .font(.jakarta(24, 800)).kerning(-0.7).foregroundStyle(t.text).accessibilityAddTraits(.isHeader)
            Spacer()
            HStack(spacing: 2) {
                ForEach([("recent", "Recent"), ("name", "Name"), ("custom", "Custom")], id: \.0) { id, label in
                    Tab(label: label, on: model.homeSort == id || (id == "recent" && model.homeSort == "oldest")) { withAnimation(.easeOut(duration: 0.2)) { model.homeSort = id } }
                }
            }
            .padding(3).background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)))
            HStack(spacing: 2) {
                ViewButton(icon: "LayoutGrid", label: "Grid", on: model.homeLayout == "grid") { model.homeLayout = "grid" }
                ViewButton(icon: "List", label: "List", on: model.homeLayout == "list") { model.homeLayout = "list" }
            }
            .padding(3).background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(t.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)))
            Rectangle().fill(t.border).frame(width: 1, height: 20).padding(.horizontal, 4)
            Button { model.importBackup() } label: { Label { Text("Import") } icon: { Icon("Download", size: 14) } }
                .labelStyle(TightLabel()).buttonStyle(BtnStyle(kind: .secondary))
            Button { model.newBoard() } label: { Label { Text("New canvas") } icon: { Icon("Plus", size: 15) } }
                .labelStyle(TightLabel()).buttonStyle(BtnStyle(kind: .primary))
        }
        .accessibilityElement(children: .contain)
    }

    private struct Tab: View {
        let label: String, on: Bool, action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Text(label).font(.jakarta(TypeSize.caption, 600))
                    .foregroundStyle(on || hover ? t.text : t.text2)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Group { if on { RoundedRectangle(cornerRadius: Metric.Radius.inner).fill(t.dark ? Color.white.opacity(0.16) : Color.white).shadow(color: .black.opacity(t.dark ? 0.25 : 0.08), radius: 0.5, y: 0.5) } })
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.inner))
            .onHover { hover = $0 }
            .accessibilityAddTraits(on ? [.isSelected] : [])
        }
    }

    private struct ViewButton: View {
        let icon: String, label: String, on: Bool, action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Icon(icon, size: 15).foregroundStyle(on || hover ? t.text : t.text3)
                    .frame(width: 30, height: 26)
                    .background(Group { if on { RoundedRectangle(cornerRadius: Metric.Radius.inner).fill(t.dark ? Color.white.opacity(0.16) : Color.white).shadow(color: .black.opacity(t.dark ? 0.25 : 0.08), radius: 0.5, y: 0.5) } })
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.sm))
            .onHover { hover = $0 }
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? [.isSelected] : [])
        }
    }
}

/// List view's column names; Name and Last used sort by themselves.
private struct ListHeader: View {
    static let images: CGFloat = 70, used: CGFloat = 110
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    var body: some View {
        HStack(spacing: 14) {
            column("Name", on: model.homeSort == "name", arrow: nil) { model.homeSort = "name" }
                .padding(.leading, 58)
            Spacer(minLength: 12)
            Text("Items").frame(width: Self.images, alignment: .trailing).foregroundStyle(t.text3)
            column("Last used", on: model.homeSort == "recent" || model.homeSort == "oldest", arrow: model.homeSort == "oldest" ? "ArrowUp" : "ArrowDown") {
                model.homeSort = model.homeSort == "recent" ? "oldest" : "recent"
            }
            .frame(width: Self.used, alignment: .trailing)
            Color.clear.frame(width: 30, height: 1)
        }
        .font(.jakarta(TypeSize.caption, 600))
        .padding(.horizontal, 10).frame(height: 28)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border).frame(height: 1) }
        .padding(.bottom, 4)
    }

    private func column(_ label: String, on: Bool, arrow: String?, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { action() } } label: {
            HStack(spacing: 4) {
                Text(label)
                if on, let arrow { Icon(arrow, size: 11) }
            }
            .foregroundStyle(on ? t.text : t.text3)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 6))
        .accessibilityLabel("Sort by \(label)")
    }
}


/// A canvas as a row (list view): a rounded square preview, its name and when it was last used.
private struct CanvasRow: View, Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.project == b.project && a.picked == b.picked && a.renaming == b.renaming && a.image === b.image
    }
    let project: Project
    /// Not observed: the home page passes in everything the card shows, so only the cards whose
    /// canvas changed are drawn again.
    let model: AppModel
    let picked: Bool
    let renaming: Bool
    let image: CGImage?
    @Environment(\.tone) private var t
    @State private var hover = false
    @State private var frame: CGRect = .zero
    private func menu(_ p: CGPoint) { model.menu = ContextMenuState(point: p, world: .zero, kind: "card", projectId: project.id) }

    var body: some View {
        HStack(spacing: 14) {
            Color.hex(project.bgColor)
                .overlay { if let img = image { Image(decorative: img, scale: 2).resizable().interpolation(.high) } }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(white: 0.5, opacity: 0.22), lineWidth: 1))
            if renaming {
                InlineField(text: project.name, font: Fonts.jakarta(size: TypeSize.body, weight: 600), minWidth: 60, maxWidth: 300, color: NSColor(t.text)) { model.rename(board: project.id, to: $0) }
            } else {
                Text(project.name).font(.jakarta(TypeSize.body, 600)).foregroundStyle(t.text).lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(project.imageCount.map { "\($0)" } ?? "–").font(.jakarta(TypeSize.caption, 500, tabular: true)).foregroundStyle(t.text3)
                .frame(width: ListHeader.images, alignment: .trailing)
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(CanvasTime.label(project.usedAt)).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).lineLimit(1)
            }
            .frame(width: ListHeader.used, alignment: .trailing)
            Button { menu(CGPoint(x: frame.maxX - 30, y: frame.midY + 16)) } label: {
                Icon("Ellipsis", size: 18).foregroundStyle(t.text2).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(ChipStyle())
            .opacity(hover || picked ? 1 : 0)
            .allowsHitTesting(hover || picked)
            .accessibilityLabel("More for \(project.name)")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Metric.Radius.group)
                .fill(picked ? t.accentSoft : hover ? t.surfaceHover : .clear)
                .overlay { if picked { RoundedRectangle(cornerRadius: Metric.Radius.group).strokeBorder(t.accent, lineWidth: 1.5) } }
                .background(CanvasDragArea(project: project, image: image, model: model, onClick: { count, mods in
                    if renaming { model.window?.makeFirstResponder(nil) }
                    else if count >= 2 { model.open(board: project.id) }
                    else { model.pickCanvas(project.id, mods) }
                }, onMenu: menu))
        }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: picked)
        .focusItem("canvas-\(project.id)", label: project.name, showsTip: false, group: Card.group, radius: Metric.Radius.group, activate: { model.open(board: project.id) },
                       onKey: { e in
                           switch e.keyCode {
                           case 120: model.renameId = project.id; return true  // F2
                           case 51, 117: model.confirmDelete = model.targets(for: project.id); return true  // Delete
                           default: return Card.rows(e, "canvas-\(project.id)", model.chrome)
                           }
                       })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Finds canvases by name as you type.
private struct SearchBox: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var focused = false
    var body: some View {
        HStack(spacing: 6) {
            Icon("Search", size: 14).foregroundStyle(t.text3)
            DialogField(placeholder: "Search canvases", accessibilityName: "Search canvases", text: $model.homeQuery, focused: $focused, tone: t,
                        onSubmit: {}, onCancel: { model.homeQuery = ""; model.window?.makeFirstResponder(nil) }, autoFocus: false)
            if model.homeQuery.isEmpty {
                // Its shortcut, until it has the keyboard.
                if !focused, let k = model.key("search") { Kbd(text: k).accessibilityHidden(true).padding(.trailing, 4) }
            } else {
                Button { model.homeQuery = "" } label: { Icon("X", size: 13).foregroundStyle(t.text3).frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(Plain(radius: 6))
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 10).padding(.trailing, 4)
        .frame(width: 240, height: Metric.small)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .circular).fill(t.surfaceSunk))
        .insetRing(focused ? t.accent : t.border, radius: Metric.Radius.field)
        .focusItem("home-search", ring: false, onFocus: { focused = true }, focusedNow: focused)
        .onChange(of: model.homeSearchFocus) { _ in focused = true }
    }
}

private enum Card {
    static let radius: CGFloat = 22
    static let group = "canvases"

    /// ↑ and ↓ move between the rows of cards.
    @MainActor static func rows(_ e: NSEvent, _ id: String, _ scope: FocusScope) -> Bool {
        guard e.keyCode == 125 || e.keyCode == 126, let me = scope.items[id]?.frame else { return false }
        let down = e.keyCode == 125
        let others = scope.items.filter { $0.value.group == group && (down ? $0.value.frame.midY > me.midY + 20 : $0.value.frame.midY < me.midY - 20) }
        func far(_ f: CGRect) -> CGFloat { abs(f.midY - me.midY) * 10 + abs(f.midX - me.midX) }
        if let next = others.min(by: { far($0.value.frame) < far($1.value.frame) }) { scope.focus(next.key) }
        return true
    }
}


private struct CanvasCard: View, Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.project == b.project && a.picked == b.picked && a.renaming == b.renaming && a.menuOpen == b.menuOpen && a.image === b.image && a.dropHere == b.dropHere
    }
    let project: Project
    /// Not observed: the home page passes in everything the card shows, so only the cards whose
    /// canvas changed are drawn again.
    let model: AppModel
    let picked: Bool
    let renaming: Bool
    let menuOpen: Bool
    let image: CGImage?
    /// A canvas being dragged would land here.
    var dropHere = false
    @Environment(\.tone) private var t
    @State private var hover = false
    /// The pointer is on ⋯.
    @State private var moreHover = false
    @State private var frame: CGRect = .zero

    private var dark: Bool { Colors.isDark(project.bgColor) }
    private var ink: Color { dark ? .white : .hex(0x191919) }
    private var more: Bool { moreHover || menuOpen }
    /// The canvas's colour, darkened by this much (lightened, if it is dark).
    private func ground(_ k: Double) -> Color {
        let c = Colors.rgb(project.bgColor) ?? (1, 1, 1), to = dark ? 1.0 : 0.0
        func mix(_ v: Double) -> Double { v + (to - v) * k }
        return Color(.sRGB, red: mix(c.0), green: mix(c.1), blue: mix(c.2))
    }
    private var key: String { "canvas-\(project.id)" }
    private func menu(_ p: CGPoint) { model.menu = ContextMenuState(point: p, world: .zero, kind: "card", projectId: project.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            picture
            caption
        }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
    }

    /// The canvas's name and when it was last used, over the bottom of its picture while it is pointed
    /// at or has the keyboard.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            if renaming {
                InlineField(text: project.name, font: Fonts.jakarta(size: TypeSize.emphasis, weight: 600), minWidth: 60, maxWidth: 180, color: NSColor(t.text)) { model.rename(board: project.id, to: $0) }
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(t.surface))
                    .insetRing(t.accent, radius: Metric.Radius.sm)
                    .padding(.horizontal, -6).padding(.vertical, -1)
            } else {
                Text(project.name).font(.jakarta(TypeSize.emphasis, 600)).foregroundStyle(t.text).lineLimit(1).truncationMode(.tail)
                    .allowsHitTesting(false)
            }
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(CanvasTime.label(project.usedAt)).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).lineLimit(1)
            }
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 2)
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: Card.radius, style: .continuous)
        let lit = hover || menuOpen || renaming
        return Color.hex(project.bgColor)
            .overlay {
                if let img = image {
                    Image(decorative: img, scale: 2).resizable().interpolation(.high).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: image == nil)
            .aspectRatio(1, contentMode: .fit)
            .overlay { FocusReader(id: key) { focused, visible in (dark ? Color.white : .black).opacity(lit || (focused && visible) ? 0.06 : 0) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(white: 0.5, opacity: lit ? 0.4 : 0.22), lineWidth: 1))
            .elevation(.panel, dark: t.dark, on: lit)
            .allowsHitTesting(false)
            // The card's own clicks; the ⋯ button above keeps its own.
            .background(CanvasDragArea(project: project, image: image, model: model, onClick: { count, mods in
                // While its name is being typed, a click finishes that. One click picks, two open.
                if renaming { model.window?.makeFirstResponder(nil) }
                else if count >= 2 { model.open(board: project.id) }
                else { model.pickCanvas(project.id, mods) }
            }, onMenu: menu))
            .overlay {
                if picked || dropHere { shape.strokeBorder(t.accent, style: StrokeStyle(lineWidth: 2.5, dash: dropHere && !picked ? [6, 5] : [])).allowsHitTesting(false) }
            }
            .animation(.easeOut(duration: 0.12), value: picked)
            .overlay(alignment: .topTrailing) {
                if lit {
                    Button { menu(CGPoint(x: frame.maxX - 40, y: frame.minY + 46)) } label: {
                        Icon("Ellipsis", size: 22).foregroundStyle(ink)
                            .modifier(Glow(color: more ? .clear : ground(0.06)))
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(ground(0.15).opacity(more ? 1 : 0)))
                            .contentShape(Rectangle())
                            .animation(.easeOut(duration: 0.12), value: more)
                    }
                    .buttonStyle(Plain(radius: Metric.Radius.group))
                    .onHover { moreHover = $0 }
                    .onDisappear { moreHover = false }
                    .padding(10)
                    .accessibilityLabel("More for \(project.name)")
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: lit)
            .focusItem(key, label: project.name, showsTip: false, group: Card.group, radius: Card.radius, activate: { model.open(board: project.id) },
                       onKey: { e in
                           switch e.keyCode {
                           case 120: model.renameId = project.id; return true  // F2
                           case 51, 117: model.confirmDelete = model.targets(for: project.id); return true  // Delete
                           default: return Card.rows(e, key, model.chrome)
                           }
                       })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(project.name)
            .accessibilityValue(CanvasTime.label(project.usedAt))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.open(board: project.id) }
            .accessibilityAction(named: "Rename") { model.renameId = project.id }
            .accessibilityAction(named: "Duplicate") { model.duplicate(board: project.id) }
            .accessibilityAction(named: "Delete") { model.confirmDelete = [project] }
    }
}

/// Readable over any picture: the canvas's own colour glows behind it.
private struct Glow: ViewModifier {
    let color: Color
    func body(content: Content) -> some View {
        content.shadow(color: color, radius: 1).shadow(color: color, radius: 2).shadow(color: color, radius: 4).shadow(color: color, radius: 8)
    }
}

/// When a canvas was last used.
enum CanvasTime {
    static func label(_ ms: Double?, now: Date = Date()) -> String {
        guard let ms else { return "" }
        let d = Date(timeIntervalSince1970: ms / 1000), cal = Calendar.current
        let s = now.timeIntervalSince(d)
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60))m ago" }
        if cal.isDate(d, inSameDayAs: now) { return "\(Int(s / 3600))h ago" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 0
        if days == 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        return cal.isDate(d, equalTo: now, toGranularity: .year) ? d.formatted(.dateTime.day().month(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

extension NSPasteboard.PasteboardType {
    /// A canvas dragged on the home page (its id).
    static let crunchCanvas = NSPasteboard.PasteboardType("com.crunch.canvas")
}

/// A home-page canvas's clicks and drags: a click (with its count), a right-click, and a drag
/// that moves the canvas among the others or, dropped in the Finder, saves it as a .crunch file.
private struct CanvasDragArea: NSViewRepresentable {
    let project: Project
    let image: CGImage?
    let model: AppModel
    let onClick: (_ count: Int, _ modifiers: NSEvent.ModifierFlags) -> Void
    let onMenu: (CGPoint) -> Void

    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.area = self }

    final class V: NSView, NSDraggingSource {
        var area: CanvasDragArea? { didSet { if oldValue == nil { registerForDraggedTypes([.crunchCanvas]) } } }
        private var down: NSEvent?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with e: NSEvent) {
            if e.modifierFlags.contains(.control) { menu(e); return }
            down = e
        }
        override func mouseDragged(with e: NSEvent) {
            guard let down, let area else { return }
            let a = convert(down.locationInWindow, from: nil), b = convert(e.locationInWindow, from: nil)
            guard hypot(b.x - a.x, b.y - a.y) >= 5 else { return }
            self.down = nil
            let provider = CanvasFile(project: area.project)
            dragging = provider
            let item = NSDraggingItem(pasteboardWriter: provider)
            let side: CGFloat = 96
            let picture = area.image.map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) } ?? NSImage(size: NSSize(width: side, height: side))
            item.setDraggingFrame(NSRect(x: b.x - side / 2, y: b.y - side / 2, width: side, height: side), contents: picture)
            beginDraggingSession(with: [item], event: down, source: self)
        }
        override func mouseUp(with e: NSEvent) {
            guard down != nil else { return }
            down = nil
            area?.onClick(e.clickCount, e.modifierFlags)
        }
        override func rightMouseDown(with e: NSEvent) { menu(e) }
        private func menu(_ e: NSEvent) {
            guard let root = window?.contentView else { return }
            let p = root.convert(e.locationInWindow, from: nil)
            area?.onMenu(CGPoint(x: p.x, y: root.isFlipped ? p.y : root.bounds.height - p.y))
        }

        // Dragging out: copy into the Finder, move within Crunch.
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : .move
        }
        func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
            area?.model.homeDropTarget = nil
            // Not dropped in the Finder: no file will be asked for.
            if operation != .copy { dragging?.done() }
            dragging = nil
        }
        private var dragging: CanvasFile?

        // Dropping another canvas here: it takes this one's place.
        private func dragged(_ info: NSDraggingInfo) -> String? {
            guard let id = info.draggingPasteboard.string(forType: .crunchCanvas), let area, id != area.project.id, area.model.homeQuery.isEmpty else { return nil }
            return id
        }
        override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
            guard dragged(info) != nil, let area else { return [] }
            area.model.homeDropTarget = area.project.id
            return .move
        }
        override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { dragged(info) == nil ? [] : .move }
        override func draggingExited(_ info: NSDraggingInfo?) {
            if let area, area.model.homeDropTarget == area.project.id { area.model.homeDropTarget = nil }
        }
        override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
            guard let id = dragged(info), let area else { return false }
            area.model.homeDropTarget = nil
            area.model.moveCanvas(id, to: area.project.id)
            return true
        }
    }
}

/// A canvas on the drag pasteboard: its id for Crunch, and a promised .crunch file for the Finder.
private final class CanvasFile: NSFilePromiseProvider, NSFilePromiseProviderDelegate, @unchecked Sendable {
    let project: Project
    /// Kept until the file is written (the provider holds its delegate weakly).
    private static var live: Set<CanvasFile> = []

    init(project: Project) {
        self.project = project
        super.init()
        fileType = UTType(filenameExtension: "crunch")?.identifier ?? UTType.data.identifier
        delegate = self
        Self.live.insert(self)
    }

    func done() { Self.live.remove(self) }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [.crunchCanvas] + super.writableTypes(for: pasteboard)
    }
    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .crunchCanvas ? project.id : super.pasteboardPropertyList(forType: type)
    }

    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType type: String) -> String {
        let safe = project.name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines)).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return (safe.isEmpty ? "Untitled" : safe) + ".crunch"
    }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        let id = project.id
        Task {
            do { try await LibraryAPI.export(canvases: [id], to: url); completionHandler(nil) } catch { completionHandler(error) }
            await MainActor.run { self.done() }
        }
    }
}

/// While canvases are picked: how many, and what to do with them.
private struct SelectionBar: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.motion) private var motion
    @Environment(\.tone) private var t
    var body: some View {
        let n = model.homeSelection.count
        let picked = model.homeCanvases.filter { model.homeSelection.contains($0.id) }
        ZStack {
            if n > 0 {
                HStack(spacing: 6) {
                    Text("\(n) selected").font(.jakarta(13, 600)).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.trailing, 8).monospacedDigit()
                    BarButton(icon: "Upload", label: "Export") { model.exportSelectedCanvases() }
                    BarButton(icon: "CopyPlus", label: "Duplicate") { picked.forEach { model.duplicate(board: $0.id) } }
                    BarButton(icon: "Trash2", label: "Delete", danger: true) { model.confirmDelete = picked }
                    BarButton(icon: "X", label: nil) { model.homeSelection = [] }.accessibilityLabel("Clear selection")
                }
                .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
                .fixedSize()
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.hex(t.dark ? 0x2C2C2B : 0x191919)).shadow(color: .black.opacity(t.dark ? 0.5 : 0.25), radius: 15, y: 10))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                .chrome()
                .transition(.opacity.combined(with: .offset(y: 10)))
            }
        }
        .animation(motion == 0 ? nil : .timingCurve(0.2, 0.9, 0.3, 1, duration: 0.3 * motion), value: n > 0)
    }

    private struct BarButton: View {
        let icon: String, label: String?
        var danger = false
        let action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    Icon(icon, size: 14)
                    if let label { Text(label).font(.jakarta(13, 600)).lineLimit(1).fixedSize() }
                }
                .foregroundStyle(danger ? Color.hex(0xFCA5A5) : .white)
                .padding(.horizontal, label == nil ? 9 : 11).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(hover ? 0.16 : 0.08)))
                .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: 9))
            .onHover { hover = $0 }
        }
    }
}

/// Where each canvas card sits on the home page.
private struct CardFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}
