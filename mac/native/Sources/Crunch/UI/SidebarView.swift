import AppKit
import SwiftUI

// The sidebar: a header with the window buttons, the Design controls for the selection, and the
// Layers tree below them.

func layerName(_ it: CanvasItem) -> String {
    if let n = it.name, !n.isEmpty { return n }
    if it.isNote, it.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { return "Sticky note" }
    if let s = it.shape, it.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { return s.kind.name }
    if it.isText { return String((it.text?.isEmpty == false ? it.text! : "Text").components(separatedBy: "\n")[0].prefix(48)) }
    if it.isVideo || it.isFile { return Media.displayName(it) }
    if let s = it.sourceUrl, s.hasPrefix("http"), let host = URL(string: s)?.host { return host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) }
    return "Image"
}

struct SidebarView: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion
    @State private var frame: CGRect = .zero
    private var shown: Bool { model.sidebarOpen && !model.home }

    /// The header row (the traffic lights, part of the sidebar and sliding with it) and the footer.
    static let headerHeight: CGFloat = 40
    /// The sidebar's top: the same 12 pt margin as every other edge.
    static let top: CGFloat = 12

    var body: some View {
        panel
            .movesAsOne()
            .frame(width: min(280, size.width - 24), height: max(0, size.height - 24))
            // It comes and goes as Recently deleted does.
            // Off screen while hidden, always: that is what keeps Tab out of it.
            .offset(x: shown ? 12 : -min(280, size.width - 24) - 24, y: Self.top)
            .opacity(shown ? 1 : 0)
            .animation(motion == 0 ? nil : Ease.drawer(shown, motion: motion), value: shown)
            .allowsHitTesting(shown)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The traffic lights, and the way home; the rest of the row drags the window, like a title bar.
    private var header: some View {
        ZStack {
            WindowDragArea()
            HStack {
                // 12 pt in from the sidebar's edge, as from its top: the row's 8 pt padding, 3 more,
                // and the dots sit 1 pt inside their 14 pt frames.
                TrafficLights().padding(.leading, 3)
                Spacer()
                Button { model.goHome() } label: { Icon("House", size: 16).frame(width: Metric.small, height: Metric.small) }
                    .buttonStyle(ChipStyle(still: true))
                    .accessibilityLabel("Home")
            }
            .padding(.horizontal, 8)
        }
        .frame(height: Self.headerHeight)
    }

    /// Hides the sidebar, at its bottom left, with the shortcut quietly beside it.
    private var footer: some View {
        HStack(spacing: 4) {
            Button {
                model.cancelPeek()
                model.sidebarPeek = false
                model.sidebarOpen = false
            } label: {
                SidebarGlyph().frame(width: 17, height: 13.4).frame(width: Metric.small, height: Metric.small)
            }
            .buttonStyle(ChipStyle(still: true))
            .accessibilityLabel("Hide sidebar")
            if let k = model.key("toggleSidebar") { Kbd(text: k, plain: true).accessibilityHidden(true) }
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: Self.headerHeight)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(t.border).frame(height: 1)
            // Design for the selection on top (only while something is selected, never scrolling),
            // the layers below it in their own scroll view.
            if !model.selectedItems.isEmpty {
                DesignTab(host: model.panelFrames["sidebar:panel"] ?? frame)
                    .padding(.horizontal, 6).padding(.top, 6)
                Rectangle().fill(t.border).frame(height: 1)
            }
            HStack {
                Text("Layers").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3)
                Spacer()
                if !model.items.isEmpty {
                    Text("\(model.items.count)").font(.jakarta(TypeSize.caption, 500, tabular: true)).foregroundStyle(t.text3)
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LayersTab()
                        .padding(.horizontal, 6).padding(.bottom, 12)
                }
                // The selected layer stays in view when the design section opens above it.
                .onChange(of: model.selection) { sel in
                    guard let id = model.items.last(where: { sel.contains($0.id) }).map({ it in it.groupId?.isEmpty == false ? "g:" + it.groupId! : it.id }) else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
            Rectangle().fill(t.border).frame(height: 1)
            footer
        }
        // Clip the content to the corners first, then draw the surface, hairline and shadow
        // outside it (clipping after the shadow cut it off: the panel vanished on light boards).
        .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.panel))
        .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).elevation(.panel, t, radius: Metric.Radius.panel))
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .chrome(shown)
        // A closed sidebar's controls are off screen: out of the keyboard's way too.
        .environment(\.focusScope, shown ? model.chrome : nil)
        .accessibilityHidden(!shown)
        // Where it is, for hover peeking (UI/SidebarPeek.swift).
        .anchor("sidebar:panel")
    }
}

private extension View {
    /// Everything inside follows this view's own movement, whatever animations it has itself.
    @ViewBuilder func movesAsOne() -> some View {
        if #available(macOS 14, *) { geometryGroup() } else { self }
    }
}

// MARK: Layers

private struct LayerRow: Identifiable {
    enum Kind { case group(id: String, name: String, members: [CanvasItem]), item(CanvasItem, depth: Int) }
    let kind: Kind
    var id: String {
        switch kind { case .group(let id, _, _): return "g:" + id; case .item(let it, _): return it.id }
    }
    var ids: [String] {
        switch kind { case .group(_, _, let m): return m.map(\.id); case .item(let it, _): return [it.id] }
    }
    var members: [CanvasItem] {
        switch kind { case .group(_, _, let m): return m; case .item(let it, _): return [it] }
    }
}

struct LayersTab: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var open: Set<String> = []
    @State private var renaming: String?
    @State private var drag: [String]?
    @State private var drop: (id: String, above: Bool)?
    @State private var rowFrames: [String: CGRect] = [:]

    private var rows: [LayerRow] {
        var out: [LayerRow] = []
        var seen = Set<String>()
        let top = model.items.reversed()  // top of the stack first, like Figma
        for it in top {
            if let g = it.groupId, !g.isEmpty {
                if seen.contains(g) { continue }
                seen.insert(g)
                let members = top.filter { $0.groupId == g }
                out.append(LayerRow(kind: .group(id: g, name: model.groups[g] ?? "Group", members: members)))
                if open.contains(g) { out.append(contentsOf: members.map { LayerRow(kind: .item($0, depth: 1)) }) }
            } else {
                out.append(LayerRow(kind: .item(it, depth: 0)))
            }
        }
        return out
    }

    var body: some View {
        if model.items.isEmpty {
            Text("Nothing on this canvas yet.").foregroundStyle(t.text3).frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 16)
        } else {
            VStack(spacing: 0) {
                ForEach(rows) { r in
                    row(r)
                        .id(r.id)
                        .background(GeometryReader { g in Color.clear.preference(key: RowFrames.self, value: [r.id: g.frame(in: .named("layers"))]) })
                }
            }
            .coordinateSpace(name: "layers")
            .onPreferenceChange(RowFrames.self) { rowFrames = $0 }
            .onChange(of: model.selection) { _ in expandPartlySelected() }
            .onAppear(perform: expandPartlySelected)
        }
    }

    private struct RowFrames: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, n in n } }
    }

    /// Expand a group when one of its members is selected on its own.
    private func expandPartlySelected() {
        let gids = model.items.filter { model.selection.contains($0.id) }.compactMap(\.groupId).filter { !$0.isEmpty }
        let partial = gids.filter { g in model.items.contains { $0.groupId == g && !model.selection.contains($0.id) } }
        if !partial.isEmpty { open.formUnion(partial) }
    }

    private func anchorId(_ r: LayerRow) -> String { r.members.first?.id ?? r.id }

    @ViewBuilder private func row(_ r: LayerRow) -> some View {
        let ids = r.ids
        let selected = ids.allSatisfy { model.selection.contains($0) }
        let partly = !selected && ids.contains { model.selection.contains($0) }
        let hidden = r.members.allSatisfy(\.isHidden)
        let locked = r.members.allSatisfy(\.isLocked)
        let name: String = { if case .group(_, let n, _) = r.kind { return n }; return layerName(r.members[0]) }()
        let isChild: Bool = { if case .item(_, let d) = r.kind { return d > 0 }; return false }()
        LayerRowView(row: r, name: name, selected: selected, partly: partly, hidden: hidden, locked: locked, isChild: isChild,
                     isOpen: { if case .group(let g, _, _) = r.kind { return open.contains(g) }; return false }(),
                     renaming: renaming == r.id,
                     dropAbove: drop?.id == anchorId(r) && drop?.above == true, dropBelow: drop?.id == anchorId(r) && drop?.above == false,
                     press: press(r, ids: ids, selected: selected),
                     onTwisty: { if case .group(let g, _, _) = r.kind { if open.contains(g) { open.remove(g) } else { open.insert(g) } } },
                     onRenamed: { v in
                         renaming = nil
                         guard let v else { return }
                         if case .group(let g, _, _) = r.kind { model.cmd("renameGroup", ["id": g, "name": v.trimmingCharacters(in: .whitespaces).isEmpty ? "Group" : v.trimmingCharacters(in: .whitespaces)]) }
                         else { model.cmd("patch", ["patches": [r.ids[0]: ["name": v.trimmingCharacters(in: .whitespaces)]]]) }
                     })
            // Keyboard: ↑ ↓ move along the layers, Return selects (⇧ adds), F2 renames.
            .focusItem("layer-\(r.id)", label: name, showsTip: false, group: "layers", selected: selected, radius: Metric.Radius.field, ring: renaming != r.id, activate: {
                let add = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                model.cmd("select", ["ids": ids, "how": add ? "toggle" : "replace"])
            }, onKey: { e in
                guard e.keyCode == 120 else { return false }
                renaming = r.id
                return true
            })
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .accessibilityAction { model.cmd("select", ["ids": ids, "how": "replace"]) }
            .accessibilityAction(named: "Rename") { renaming = r.id }
    }

    /// Clicks, drags and right-clicks on a row (AppKit events; see PressArea).
    private func press(_ r: LayerRow, ids: [String], selected: Bool) -> PressArea {
        PressArea(
            onClick: { count, m in
                guard renaming != r.id else { return }
                // Two clicks rename; ⌘ or ⇧ adds the row to the selection or takes it out.
                if count >= 2 { renaming = r.id } else {
                    model.cmd("select", ["ids": ids, "how": m.contains(.shift) || m.contains(.command) ? "toggle" : "replace"])
                }
            },
            onDrag: { local in
                guard renaming != r.id, let me = rowFrames[r.id] else { return }
                drag = ids
                let y = me.minY + local.y
                if let (rid, f) = rowFrames.first(where: { $0.value.minY <= y && y <= $0.value.maxY }),
                   let target = rows.first(where: { $0.id == rid }), !target.ids.contains(where: ids.contains) {
                    drop = (anchorId(target), y < f.midY)
                } else { drop = nil }
            },
            onDragEnd: {
                if let d = drag, let at = drop, let target = rows.first(where: { anchorId($0) == at.id }) {
                    // Dropping "above" a row in the list means higher in the stack.
                    let tid: String = {
                        if case .group(_, _, let m) = target.kind { return at.above ? m.first!.id : m.last!.id }
                        return target.ids[0]
                    }()
                    model.cmd("reorder", ["ids": d, "target": tid, "place": at.above ? "above" : "below"])
                }
                drag = nil
                drop = nil
            },
            onMenu: { p in
                // Right-clicking an unselected row selects it first (like Figma).
                if !selected { model.cmd("select", ["ids": ids, "how": "replace"]) }
                model.menu = ContextMenuState(point: p, world: .zero, kind: "layer", layerIds: ids)
                layerMenuRename = { renaming = r.id }
            })
}
}

/// Set by a layer's right-click menu so "Rename" can start renaming that row.
@MainActor var layerMenuRename: (() -> Void)?

private struct LayerRowView: View {
    let row: LayerRow
    let name: String
    let selected: Bool, partly: Bool, hidden: Bool, locked: Bool, isChild: Bool
    let isOpen: Bool, renaming: Bool, dropAbove: Bool, dropBelow: Bool
    let press: PressArea
    let onTwisty: () -> Void
    let onRenamed: (String?) -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var hover = false

    // Only the twisty, the rename field and the lock / eye / ungroup buttons take clicks
    // themselves; everywhere else the press area underneath handles them.
    var body: some View {
        HStack(spacing: 6) {
            LayerThumb(row: row).opacity(hidden ? 0.45 : 1).allowsHitTesting(false)
            if renaming {
                InlineField(text: name, font: Fonts.jakarta(size: 13, weight: 500), minWidth: 40, maxWidth: 200, color: NSColor(t.text), onDone: onRenamed)
                    .padding(.horizontal, 6).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(t.surface))
                    .insetRing(t.accent, radius: Metric.Radius.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(name).lineLimit(1).truncationMode(.tail).opacity(hidden ? 0.45 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 1) {
                if case .group = row.kind {
                    act("Ungroup", label: "Ungroup") {
                        model.cmd("select", ["ids": row.ids, "how": "replace"])
                        model.cmd("ungroup")
                    }.opacity(hover ? 1 : 0)
                }
                act(locked ? "Lock" : "LockOpen", label: locked ? "Unlock" : "Lock") { model.cmd("toggleFlag", ["ids": row.ids, "flag": "locked"]) }
                    .opacity(hover || locked || hidden ? 1 : 0)
                act(hidden ? "EyeOff" : "Eye", label: hidden ? "Show" : "Hide") { model.cmd("toggleFlag", ["ids": row.ids, "flag": "hidden"]) }
                    .opacity(hover || locked || hidden ? 1 : 0)
                // A group opens and closes from the arrow at the end of its row, so every
                // thumbnail lines up with the "Layers" heading.
                if case .group = row.kind {
                    Button(action: onTwisty) {
                        Icon("ChevronRight", size: 13).rotationEffect(.degrees(isOpen ? 90 : 0))
                            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.15), value: isOpen)
                            .foregroundStyle(t.text3).frame(width: 22, height: Metric.chip).contentShape(Rectangle())
                    }
                    .buttonStyle(Plain(radius: 4))
                    .accessibilityLabel(isOpen ? "Collapse group" : "Expand group")
                }
            }
        }
        .font(.jakarta(TypeSize.body, 500))
        .foregroundStyle(selected || hover ? t.text : t.text2)
        .padding(.leading, isChild ? 30 : 10).padding(.trailing, 6)
        .frame(height: Metric.control)
        .background(ZStack {
            RoundedRectangle(cornerRadius: Metric.Radius.inner).fill(selected ? t.accentSoft : partly ? t.accentSoft.opacity(0.5) : hover ? t.surfaceHover : .clear)
                .allowsHitTesting(false)
            pressArea
        })
        .overlay(alignment: .top) { if dropAbove { Capsule().fill(t.accent).frame(height: 2).padding(.horizontal, 6).offset(y: -1).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { if dropBelow { Capsule().fill(t.accent).frame(height: 2).padding(.horizontal, 6).offset(y: 1).allowsHitTesting(false) } }
    }

    /// The row's press area, also tracking hover.
    private var pressArea: PressArea {
        var p = press
        p.onHover = { on, _ in hover = on }
        return p
    }

    private func act(_ icon: String, label: String, _ action: @escaping () -> Void) -> some View {
        LayerAct(icon: icon, action: action).accessibilityLabel(label)
    }

    private struct LayerAct: View {
        let icon: String
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                Icon(icon, size: 13).foregroundStyle(hover ? t.text : t.text3)
                    .frame(width: 22, height: Metric.chip)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(hover ? t.surfaceSunk : .clear))
                    .contentShape(Rectangle())
            }.buttonStyle(Plain(radius: 5)).onHover { hover = $0 }
        }
    }
}

private struct LayerThumb: View {
    let row: LayerRow
    @Environment(\.tone) private var t
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            switch row.kind {
            case .group: Icon("Frame", size: 13).foregroundStyle(t.text2)
            case .item(let it, _):
                if let s = it.shape { ShapeGlyph(style: s, line: 1.2).padding(3) } else if let n = it.note { Color.hex(n.hex).overlay(Icon("sf:note.text", size: 13).foregroundStyle(Color.black.opacity(0.65))) } else if it.isText { Icon("sf:textformat", size: 13).foregroundStyle(t.text2) } else {
                    Icon(it.isVideo ? "sf:play.rectangle" : it.isFile ? "sf:doc" : "Image", size: 13).foregroundStyle(t.text2)
                    if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
                    if it.isVideo, image != nil {
                        Image(systemName: "play.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(.white).shadow(radius: 1.5)
                    }
                }
            }
        }
        .frame(width: 22, height: Metric.chip)
        .background(t.surfaceSunk)
        .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.sm))
        .insetRing(t.border, radius: Metric.Radius.sm)
        .onAppear(perform: load)
        .onChange(of: row.members.first?.src) { src in load(src) }
    }
    private func load() {
        guard case .item(let it, _) = row.kind, !it.isText else { return }
        load(it.pictureSrc)
    }
    private func load(_ src: String?) {
        guard let src, !src.isEmpty else { return }
        ImageStore.shared.load(src, size: 128, animated: false, wanted: { true }) { pic in image = pic?.still }
    }
}

// MARK: Design

struct DesignTab: View {
    let host: CGRect
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var scrubBase: CGRect?

    var body: some View {
        let sel = model.selectedItems
        if !sel.isEmpty { content(sel) }
    }

    private func same<T: Equatable>(_ xs: [T]) -> T? { xs.first.flatMap { f in xs.allSatisfy { $0 == f } ? f : nil } }

    @ViewBuilder private func content(_ sel: [CanvasItem]) -> some View {
        let ids = sel.map(\.id)
        let one = sel.count == 1 ? sel[0] : nil
        let live = Geo.boundsOf(sel) ?? .zero
        // Images and videos take corners and a shadow; the palette is images' only.
        let texts = sel.filter(\.isText), images = sel.filter { $0.isImage || $0.isVideo }
        let allText = texts.count == sel.count
        let units = Set(sel.map { $0.groupId?.isEmpty == false ? $0.groupId! : $0.id }).count
        let grouped = sel.contains { $0.groupId?.isEmpty == false }

        VStack(alignment: .leading, spacing: 0) {
            section(first: true) {
                Text(one.map(layerName) ?? "\(sel.count) layers").font(.jakarta(TypeSize.body, 600)).lineLimit(1).padding(.bottom, 8)
                HStack(spacing: 0) {
                    alignBtn("AlignStartVertical", "Align left", model.key("alignLeft"), units < 2) { model.cmd("align", ["mode": "left"]) }
                    alignBtn("AlignCenterVertical", "Align horizontal centers", model.key("alignHCenter"), units < 2) { model.cmd("align", ["mode": "hcenter"]) }
                    alignBtn("AlignEndVertical", "Align right", model.key("alignRight"), units < 2) { model.cmd("align", ["mode": "right"]) }
                    alignBtn("AlignStartHorizontal", "Align top", model.key("alignTop"), units < 2) { model.cmd("align", ["mode": "top"]) }
                    alignBtn("AlignCenterHorizontal", "Align vertical centers", model.key("alignVCenter"), units < 2) { model.cmd("align", ["mode": "vcenter"]) }
                    alignBtn("AlignEndHorizontal", "Align bottom", model.key("alignBottom"), units < 2) { model.cmd("align", ["mode": "bottom"]) }
                    Rectangle().fill(t.border).frame(width: 1, height: 16).padding(.horizontal, 4)
                    alignBtn("AlignHorizontalDistributeCenter", "Distribute horizontally", model.key("distributeH"), units < 3) { model.cmd("align", ["mode": "dx"]) }
                    alignBtn("AlignVerticalDistributeCenter", "Distribute vertically", model.key("distributeV"), units < 3) { model.cmd("align", ["mode": "dy"]) }
                }
            }
            section {
                grid2 {
                    field("X", tip: "X position", one?.x ?? live.minX, ids: ids) { v, b in { it in var c = it; if one != nil { c.x = v } else { c.x += v - b.minX }; return c } }
                    field("Y", tip: "Y position", one?.y ?? live.minY, ids: ids) { v, b in { it in var c = it; if one != nil { c.y = v } else { c.y += v - b.minY }; return c } }
                }
                grid2 {
                    field("W", tip: "Width", one?.w ?? live.width, ids: ids, min: 1) { v, b in one != nil ? resizeOne(w: v) : scaleTo(w: v, b) }
                    field("H", tip: "Height", one?.h ?? live.height, ids: ids, min: 1) { v, b in one != nil ? resizeOne(h: v) : scaleTo(h: v, b) }
                }
                grid2 {
                    field(icon: "RotateCw", tip: "Rotation", same(sel.map { ($0.degrees * 10).rounded() / 10 }), ids: ids, suffix: "°", snap: 15) { v, _ in { it in var c = it; c.rotation = Geo.normDeg(v); return c } }
                    field(icon: "Blend", tip: "Opacity", same(sel.map { (($0.opacity ?? 1) * 100).rounded() }), ids: ids, min: 0, max: 100, suffix: "%") { v, _ in { it in var c = it; c.opacity = v / 100; return c } }
                }
                if !images.isEmpty { corners(images) }
            }
            // Lines have no text.
            if allText && !texts.allSatisfy(\.isLine) {
                section {
                    let families = texts.map { $0.fontFamily ?? "" }
                    grid2 {
                        field("Size", tip: "Font size", same(texts.map { (($0.fontSize ?? 24) * 10).rounded() / 10 }), ids: ids, min: 1) { v, _ in { it in var c = it; c.fontSize = max(1, v); return c } }
                        WeightPicker(value: same(texts.map { $0.fontWeight ?? 500 })) { w in
                            model.cmd("patch", ["patches": Dictionary(uniqueKeysWithValues: ids.map { ($0, ["fontWeight": w]) })])
                        }
                        // Instrument Serif and Shadows Into Light have one weight each.
                        .disabled(!texts.contains { Fonts.hasWeights($0.fontFamily) })
                    }
                    let colors = texts.map { $0.color ?? "" }
                    // The typeface, then the colour beside it.
                    HStack(spacing: 6) {
                    FontPicker(value: same(families).flatMap { $0.isEmpty ? nil : $0 }, mixed: Set(families).count > 1) { f in
                        model.cmd("patch", ["patches": Dictionary(uniqueKeysWithValues: ids.map { ($0, ["fontFamily": f as Any? ?? NSNull()]) })])
                    }
                    FillRow(id: "text-color", color: same(colors).flatMap { $0.isEmpty ? nil : $0 }, mixed: Set(colors).count > 1,
                            autoColor: texts.allSatisfy({ $0.shape?.fill.map(Colors.isDark) == true }) ? "#FFFFFF"
                                : model.canvasTone.dark && !texts.allSatisfy({ $0.isNote || $0.shape?.fill != nil }) ? "#EDEDEC" : "#191919", host: host,
                            onCommit: { c in model.cmd("patch", ["patches": Dictionary(uniqueKeysWithValues: ids.map { ($0, ["color": c as Any? ?? NSNull()]) })]) },
                            onPreview: { c in
                                model.cmd("preview", ["patches": Dictionary(uniqueKeysWithValues: ids.map { ($0, ["color": c]) })])
                                // A colour drag is one undo step: commit when the mouse is released.
                                previewEndOnMouseUp()
                            }, compact: true)
                        .frame(width: 104)
                    }
                }
            }
            if images.contains(where: \.isImage) {
                section {
                    label("Palette")
                    PaletteRow(sources: Array(Set(images.filter(\.isImage).map(\.src))).sorted())
                }
            }
            section {
                HStack(spacing: 0) {
                    if grouped && units == 1 {
                        arrangeBtn("Ungroup", "Ungroup", model.key("ungroup")) { model.cmd("ungroup") }
                    } else {
                        arrangeBtn("Group", "Group", model.key("group"), disabled: sel.count < 2) { model.cmd("group") }
                    }
                    let allLocked = sel.allSatisfy(\.isLocked), allHidden = sel.allSatisfy(\.isHidden)
                    // Each shows the selection's state (a closed lock: locked), lit while it is on.
                    arrangeBtn(allLocked ? "Lock" : "LockOpen", allLocked ? "Unlock" : "Lock", model.key("lock"), on: allLocked) { model.cmd("toggleFlag", ["ids": ids, "flag": "locked"]) }
                    arrangeBtn(allHidden ? "EyeOff" : "Eye", allHidden ? "Show" : "Hide", model.key("hide"), on: allHidden) { model.cmd("toggleFlag", ["ids": ids, "flag": "hidden"]) }
                    let shadowed = !images.isEmpty && images.allSatisfy { $0.shadow ?? model.settings.imageShadow }
                    arrangeBtn("Shadow", shadowed ? "Remove shadow" : "Add shadow", nil, on: shadowed, disabled: images.isEmpty) {
                        model.cmd("patch", ["patches": Dictionary(uniqueKeysWithValues: images.map { ($0.id, ["shadow": !shadowed]) })])
                    }
                    Rectangle().fill(t.border).frame(width: 1, height: 16).padding(.horizontal, 4)
                    arrangeBtn("BringToFront", "Bring to front", model.key("bringToFront")) { model.cmd("restack", ["where": "front"]) }
                    arrangeBtn("SendToBack", "Send to back", model.key("sendToBack")) { model.cmd("restack", ["where": "back"]) }
                    Rectangle().fill(t.border).frame(width: 1, height: 16).padding(.horizontal, 4)
                    arrangeBtn("Trash2", "Delete", "⌫", danger: true) { model.cmd("delete") }
                }
            }
        }
    }

    // MARK: Corners

    /// Each corner on its own, opened with the button beside the radius.
    @State private var eachCorner = false

    /// The images' corner radius, as in Figma: one number, or one per corner.
    @ViewBuilder private func corners(_ images: [CanvasItem]) -> some View {
        let usual = model.settings.imageRadius
        let ids = images.map(\.id), radii = images.map { $0.radii(usual) }
        // Past half of the shortest side there is nothing left to round.
        let most = images.map { (min($0.w, $0.h) / 2).rounded(.up) }.max() ?? 0
        let all = same(radii).flatMap { r in r.allSatisfy { $0 == r[0] } ? r[0] : nil }
        HStack(spacing: 6) {
            field(icon: "CornerTL", tip: "Corner radius", all, ids: ids, min: 0, max: most) { v, _ in { it in var c = it; c.corners = [v, v, v, v]; return c } }
            IconButton(icon: "Corners", on: eachCorner, size: 28, iconSize: 15, tip: "Each corner") { eachCorner.toggle() }
        }
        .padding(.bottom, eachCorner ? 6 : 0)
        if eachCorner {
            grid2 { corner(0, "CornerTL", "Top left", radii, ids, most, usual); corner(1, "CornerTR", "Top right", radii, ids, most, usual) }
            HStack(spacing: 6) { corner(3, "CornerBL", "Bottom left", radii, ids, most, usual); corner(2, "CornerBR", "Bottom right", radii, ids, most, usual) }
        }
    }

    private func corner(_ i: Int, _ icon: String, _ name: String, _ radii: [[Double]], _ ids: [String], _ most: Double, _ usual: Double) -> some View {
        field(icon: icon, tip: "\(name) radius", same(radii.map { $0[i] }), ids: ids, min: 0, max: most) { v, _ in
            { it in
                var c = it, r = it.radii(usual)
                r[i] = v
                c.corners = r
                return c
            }
        }
    }

    private func previewEndOnMouseUp() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { e in
            DispatchQueue.main.async {
                model.cmd("previewEnd")
                if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            }
            return e
        }
    }
    @State private var monitor: Any?

    // Move / scale the whole selection relative to its bounds.
    private func scaleTo(w v: Double, _ b: CGRect) -> (CanvasItem) -> CanvasItem { scale(v / b.width, b) }
    private func scaleTo(h v: Double, _ b: CGRect) -> (CanvasItem) -> CanvasItem { scale(v / b.height, b) }
    private func scale(_ k: Double, _ b: CGRect) -> (CanvasItem) -> CanvasItem {
        { it in
            var c = it
            c.x = b.minX + (it.x - b.minX) * k; c.y = b.minY + (it.y - b.minY) * k
            c.w = it.w * k; c.h = it.h * k
            if it.isText && !it.isBox { c.fontSize = (it.fontSize ?? 24) * k }
            return c
        }
    }
    private func resizeOne(w: Double? = nil, h: Double? = nil) -> (CanvasItem) -> CanvasItem {
        { it in
            var c = it
            // A note's sides are its own.
            if it.isBox {
                let least = it.isShape ? ShapeStyle.minSide : NoteStyle.minSide
                c.w = max(least, w ?? it.w); c.h = max(least, h ?? it.h); return c
            }
            let nw = w ?? (h! * it.w / it.h), nh = h ?? (w! * it.h / it.w)
            c.w = max(1, nw); c.h = max(1, nh)
            if it.isText { c.fontSize = (it.fontSize ?? 24) * (nw / it.w) }
            return c
        }
    }

    private func section<C: View>(first: Bool = false, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Rectangle().fill(t.border).frame(height: 1) }
            VStack(alignment: .leading, spacing: 0) { c() }
                .padding(.horizontal, 10).padding(.top, first ? 8 : 12).padding(.bottom, 12)
        }
    }
    private func label(_ s: String) -> some View { Text(s).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).padding(.bottom, 8) }
    private func grid2<C: View>(@ViewBuilder _ c: () -> C) -> some View { HStack(spacing: 6) { c() }.padding(.bottom, 6) }

    private func arrangeBtn(_ icon: String, _ tip: String, _ key: String?, on: Bool = false, disabled: Bool = false, danger: Bool = false, _ action: @escaping () -> Void) -> some View {
        IconButton(icon: icon, on: on, size: 28, iconSize: 15, tip: tip, tipKey: key, danger: danger, action: action)
            .disabled(disabled)
            .frame(maxWidth: .infinity)
    }

    private func alignBtn(_ icon: String, _ tip: String, _ key: String?, _ disabled: Bool, _ action: @escaping () -> Void) -> some View {
        IconButton(icon: icon, size: 28, iconSize: 15, tip: tip, tipKey: key, action: action)
            .disabled(disabled)
            .frame(maxWidth: .infinity)
    }

    /// A number with Figma-style scrubbing on its label. `make` builds the change from the value
    /// and the selection's bounds when the edit began.
    private func field(_ text: String? = nil, icon: String? = nil, tip: String, _ value: Double?, ids: [String], min: Double? = nil, max: Double? = nil, suffix: String? = nil,
                       snap: Double? = nil, make: @escaping (Double, CGRect) -> (CanvasItem) -> CanvasItem) -> some View {
        NumberField(label: text, icon: icon, tip: tip, value: value, min: min, max: max, suffix: suffix, snap: snap,
                    onCommit: { v in
                        let b = Geo.boundsOf(model.selectedItems) ?? .zero
                        model.cmd("patch", ["patches": patches(ids, make(v, b))])
                    },
                    onScrub: { v in
                        if scrubBase == nil { scrubBase = Geo.boundsOf(model.selectedItems) }
                        model.cmd("preview", ["patches": patches(ids, make(v, scrubBase ?? .zero))])
                    },
                    onScrubEnd: {
                        scrubBase = nil
                        model.cmd("previewEnd")
                    })
    }

    /// Only the fields that changed are sent.
    private func patches(_ ids: [String], _ fn: (CanvasItem) -> CanvasItem) -> [String: [String: Any]] {
        var out: [String: [String: Any]] = [:]
        // Previews are built from the layers as they were when the preview began.
        let base = model.canvas.store?.previewBaseItems ?? [:]
        for id in ids {
            guard let cur = base[id] ?? model.canvas.store?.items[id] else { continue }
            let next = fn(cur)
            guard let a = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(cur)) as? [String: Any],
                  let b = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(next)) as? [String: Any] else { continue }
            var f: [String: Any] = [:]
            for k in Set(a.keys).union(b.keys) where !(a[k].map { "\($0)" } == b[k].map { "\($0)" }) { f[k] = b[k] ?? NSNull() }
            if !f.isEmpty { out[id] = f }
        }
        return out
    }
}

private struct NumberField: View {
    let label: String?
    let icon: String?
    let tip: String
    let value: Double?
    let min: Double?, max: Double?
    let suffix: String?
    /// Shift while scrubbing snaps to multiples of this (rotation: 15°); otherwise Shift moves 10× faster.
    var snap: Double? = nil
    let onCommit: (Double) -> Void
    let onScrub: (Double) -> Void
    let onScrubEnd: () -> Void
    @Environment(\.tone) private var t
    @State private var text = ""
    @State private var hover = false
    @State private var scrub: (x: CGFloat, v: Double)?
    @FocusState private var focused: Bool

    /// The value with its unit right after it ("0°", "100%"), as the field shows it.
    private var shown: String { value.map { v in String(Int(v.rounded())) + (suffix ?? "") } ?? "" }
    /// What was typed, without the unit or spaces.
    private func parse(_ s: String) -> Double? { Double(s.filter { "0123456789.-".contains($0) }) }
    private func clamp(_ v: Double) -> Double { Swift.min(max ?? .infinity, Swift.max(min ?? -.infinity, v)) }

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let icon { Icon(icon, size: 13) } else { Text(label ?? "").font(.jakarta(TypeSize.caption, 500)) }
            }
            .foregroundStyle(t.text3)
            .frame(minWidth: 19, alignment: .leading)
            .padding(.leading, 9).padding(.trailing, 2)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in if value != nil { inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard let value else { return }
                    if scrub == nil { scrub = (g.startLocation.x, value) }
                    let shift = NSEvent.modifierFlags.contains(.shift)
                    var v: Double = scrub!.v + Double(g.location.x - scrub!.x) * (shift && snap == nil ? 10.0 : 1.0)
                    if shift, let snap { v = (v / snap).rounded() * snap }
                    onScrub(clamp(v.rounded()))
                }
                .onEnded { _ in if scrub != nil { scrub = nil; onScrubEnd() } })
            .tooltip("\(tip) · drag to adjust")
            TextField(value == nil ? "Mixed" : "", text: $text)
                .textFieldStyle(.plain)
                .font(.jakarta(TypeSize.body, 400, tabular: true))
                .foregroundStyle(t.text)
                .focused($focused)
                .onSubmit { focused = false }
                .onChange(of: focused) { f in
                    if !f {
                        // Re-confirming the displayed (rounded) value is not an edit.
                        if text != shown, let v = parse(text) { onCommit(clamp(v)) } else { text = shown }
                    }
                }
                .onExitCommand { text = shown; focused = false }
                .accessibilityLabel(tip)
                .onMoveCommand { dir in
                    guard let value, dir == .up || dir == .down else { return }
                    onCommit(clamp(value + (dir == .up ? 1 : -1) * (NSEvent.modifierFlags.contains(.shift) ? 10 : 1)))
                }
                .padding(.leading, 2).padding(.trailing, 8)
        }
        .frame(height: Metric.small)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
        .insetRing(focused ? t.accent : hover ? t.border : .clear, radius: Metric.Radius.field)
        .onHover { hover = $0 }
        .focusItem(ring: false, disabled: value == nil && label == nil, onFocus: { focused = true }, focusedNow: focused)
        .onAppear { text = shown }
        .onChange(of: shown) { s in if !focused { text = s } }
    }
}

/// The typeface of the selected text: a native pop-up menu, each family drawn in its own face with
/// its category beside it, the current one checked.
private struct FontPicker: View {
    let value: String?
    let mixed: Bool
    let onPick: (String?) -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var hover = false
    @State private var frame: CGRect = .zero

    var body: some View {
        Button(action: open) {
            HStack(spacing: 0) {
                Text(mixed ? "Mixed" : Fonts.shortName(value))
                    .font(Font(Fonts.text(size: 13, weight: 500, family: mixed ? nil : value)))
                    .foregroundStyle(t.text).lineLimit(1).truncationMode(.tail)
                    .padding(.leading, 9)
                Spacer(minLength: 4)
                Icon("ChevronDown", size: 12).foregroundStyle(t.text3).padding(.trailing, 8)
            }
            .frame(height: Metric.small).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
            .insetRing(hover ? t.border : .clear, radius: Metric.Radius.field)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 7))
        .onHover { hover = $0 }
        .tooltip("Font")
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .accessibilityLabel("Font")
        .accessibilityValue(mixed ? "Mixed" : Fonts.familyName(value))
    }

    /// The app's own menu, under the button: each family in its face, its category beside it.
    private func open() {
        model.menu = ContextMenuState(point: CGPoint(x: frame.minX, y: frame.maxY + 4), world: .zero, kind: "custom",
                                      custom: Fonts.families.map { f in
                                          let on = !mixed && f.id == value
                                          return MenuEntry(label: f.name, icon: on ? "Check" : nil, selected: on,
                                                           labelFont: Font(Fonts.text(size: 15, weight: 500, family: f.id)), detail: f.category) { onPick(f.id) }
                                      })
    }
}

private struct WeightPicker: View {
    let value: Double?
    let onPick: (Double) -> Void
    static let weights: [(Double, String)] = [(300, "Light"), (400, "Regular"), (500, "Medium"), (600, "Semibold"), (700, "Bold")]
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            model.menu = ContextMenuState(point: CGPoint(x: frame.minX, y: frame.maxY + 4), world: .zero, kind: "custom",
                                          custom: Self.weights.map { w in MenuEntry(label: w.1, icon: value == w.0 ? "Check" : nil, selected: value == w.0) { onPick(w.0) } })
        } label: {
            HStack(spacing: 0) {
                Text("Weight").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).padding(.leading, 9).padding(.trailing, 2)
                // Room for the longest name ("Semibold"), so the button never changes width.
                ZStack(alignment: .leading) {
                    Text("Semibold").hidden()
                    Text(Self.weights.first { $0.0 == value }?.1 ?? "Mixed").foregroundStyle(t.text)
                }
                .font(.jakarta(TypeSize.body, 400)).lineLimit(1).padding(.leading, 2)
                Icon("ChevronDown", size: 12).foregroundStyle(t.text3).padding(.leading, 6).padding(.trailing, 8)
            }
            .frame(height: Metric.small).fixedSize()
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
            .insetRing(hover ? t.border : .clear, radius: Metric.Radius.field)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 7))
        .opacity(enabled ? 1 : Disabled.opacity)
        .onHover { hover = enabled && $0 }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .accessibilityLabel("Weight")
        .accessibilityValue(Self.weights.first { $0.0 == value }?.1 ?? "Mixed")
    }
}

/// A region that moves the window when dragged and zooms it on a double-click (System Settings ›
/// Desktop & Dock › "Double-click a window's title bar to"), like a title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) {}
    final class V: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) {
            guard let w = window else { return }
            if e.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { w.performMiniaturize(nil) } else if action != "None" { w.performZoom(nil) }
            } else {
                w.performDrag(with: e)
            }
        }
    }
}
