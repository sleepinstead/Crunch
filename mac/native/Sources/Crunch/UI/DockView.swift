import AppKit
import SwiftUI

// The dock: board tabs, new board, text tool, background, zoom,
// Recently deleted and Settings.

let boardSwatches = ["#FFFFFF", "#F7F7F5", "#F1EEE8", "#ECEEF1", "#E8ECE6", "#2B2B29", "#191919", "#0D0D0F"]
let densities: [(value: Double, name: String)] = [(0.5, "Sparse"), (0.7, "Airy"), (1, "Default"), (1.4, "Tight"), (2, "Dense")]
func densityIndex(_ d: Double) -> Int {
    densities.indices.min { abs(densities[$0].value - d) < abs(densities[$1].value - d) } ?? 2
}

struct DockView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion
    @State private var tabFrames: [String: CGRect] = [:]
    @State private var dragId: String?
    @State private var dropAt: (id: String, after: Bool)?

    var body: some View {
        if let active = model.active {
            HStack(spacing: 2) {
                tabs(active: active)
                IconButton(icon: "Plus", tip: "New project") { model.createBoard() }
                Rectangle().fill(t.border).frame(width: 1, height: 18).padding(.horizontal, 4)
                IconButton(icon: "Type", on: model.textTool, tip: "Text", tipKey: "T") { model.cmd("textTool", ["on": !model.textTool]) }
                bgButton(active)
                zoomButton
                IconButton(icon: "Archive", on: model.panel == "trash", tip: "Recently deleted") { model.toggle(panel: "trash") }.anchor("open:trash")
                IconButton(icon: "Settings2", on: model.panel == "settings", tip: "Settings", tipKey: "⌘,") { model.toggle(panel: "settings") }.anchor("open:settings")
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).dockShadow(t, radius: Metric.Radius.panel))
            .anchor("dock")
            .chrome(!(model.interacting && model.settings.fadeDock))
            .opacity(model.interacting && model.settings.fadeDock ? 0.35 : 1)
            .animation(Ease.standard(0.2, motion: motion), value: model.interacting)
        }
    }

    // MARK: Tabs

    private func tabs(active: Project) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(model.projects) { p in
                        BoardTab(project: p, active: p.id == active.id, editing: model.renameId == p.id,
                                 dragging: dragId == p.id, dropBefore: dropAt?.id == p.id && dropAt?.after == false,
                                 dropAfter: dropAt?.id == p.id && dropAt?.after == true, press: tabPress(p))
                            .id(p.id)
                            .background(GeometryReader { g in Color.clear.preference(key: TabFramesKey.self, value: [p.id: g.frame(in: .named("tabs"))]) })
                    }
                }
            }
            .coordinateSpace(name: "tabs")
            .onPreferenceChange(TabFramesKey.self) { tabFrames = $0 }
            .frame(maxWidth: min(760, (model.window?.frame.width ?? 1280) * 0.62))
            .fixedSize(horizontal: true, vertical: false)
            .onChange(of: model.activeId) { id in if let id { withAnimation { proxy.scrollTo(id) } } }
        }
    }

    /// A tab: click opens the board, two clicks rename it, a drag reorders, right-click opens its menu.
    private func tabPress(_ p: Project) -> PressArea {
        PressArea(
            onClick: { count, _ in
                guard model.renameId != p.id else { return }
                if count >= 2 { model.renameId = p.id } else { model.select(board: p.id) }
            },
            onDrag: { local in
                guard model.renameId != p.id, let me = tabFrames[p.id] else { return }
                dragId = p.id
                let x = me.minX + local.x
                if let (id, f) = tabFrames.first(where: { $0.value.minX <= x && x <= $0.value.maxX }), id != p.id {
                    dropAt = (id, x > f.midX)
                } else { dropAt = nil }
            },
            onDragEnd: {
                if let d = dragId, let at = dropAt {
                    var ids = model.projects.map(\.id).filter { $0 != d }
                    let i = (ids.firstIndex(of: at.id) ?? 0) + (at.after ? 1 : 0)
                    ids.insert(d, at: min(i, ids.count))
                    model.reorder(ids)
                }
                dragId = nil
                dropAt = nil
            },
            onMenu: { pt in
                model.popover = nil
                model.menu = ContextMenuState(point: pt, world: .zero, kind: "tab", projectId: p.id)
            })
    }

    private struct TabFramesKey: PreferenceKey {
        static var defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, n in n } }
    }

    private struct BoardTab: View {
        let project: Project
        let active: Bool, editing: Bool, dragging: Bool, dropBefore: Bool, dropAfter: Bool
        let press: PressArea
        @EnvironmentObject var model: AppModel
        @Environment(\.tone) private var t
        @State private var hover = false
        private let tipId = UUID()

        var body: some View {
            Group {
                if editing {
                    InlineField(text: project.name, font: Fonts.jakarta(size: 13, weight: 600), minWidth: 24, maxWidth: 220, color: NSColor(t.text)) { v in
                        model.renameId = nil
                        if let v, !v.trimmingCharacters(in: .whitespaces).isEmpty, v.trimmingCharacters(in: .whitespaces) != project.name {
                            model.save(board: project.id, ["name": String(v.trimmingCharacters(in: .whitespaces).prefix(120))])
                        }
                    }
                } else {
                    Text(project.name).lineLimit(1).truncationMode(.tail).frame(maxWidth: 180).allowsHitTesting(false)
                }
            }
            .font(.jakarta(TypeSize.body, active ? 600 : 500))
            .foregroundStyle(active || hover ? t.text : t.text2)
            .padding(.horizontal, 11)
            .frame(height: Metric.icon)
            // Clicks, drags and right-clicks go to the press area (set by the dock, with hover here).
            .background(ZStack {
                RoundedRectangle(cornerRadius: Metric.Radius.icon)
                    .fill(active ? t.surfaceSunk : hover ? t.surfaceHover : .clear)
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.icon).strokeBorder(active ? t.border : .clear, lineWidth: 1))
                    .allowsHitTesting(false)
                pressArea
            })
            .overlay(alignment: .leading) { if dropBefore { Capsule().fill(t.accent).frame(width: 2).padding(.vertical, 6).offset(x: -2) } }
            .overlay(alignment: .trailing) { if dropAfter { Capsule().fill(t.accent).frame(width: 2).padding(.vertical, 6).offset(x: 2) } }
            .opacity(dragging ? 0.4 : 1)
            .animation(.easeOut(duration: 0.12), value: hover)
            // Keyboard: ← → move along the tabs, Return opens one, F2 renames the open board.
            .focusItem("tab-\(project.id)", label: project.name, group: "tabs", selected: active, radius: Metric.Radius.icon, ring: !editing,
                       activate: { model.select(board: project.id) },
                       onKey: { e in
                           guard e.keyCode == 120 else { return false }  // F2: rename this board
                           model.renameId = project.id
                           return true
                       })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(project.name)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.select(board: project.id) }
            .accessibilityAction(named: "Rename") { model.renameId = project.id }
            .onDisappear { Tips.shared.leave(tipId) }
        }

        private var pressArea: PressArea {
            var p = press
            let name = project.name, id = tipId, editing = editing
            p.onHover = { on, rect in
                hover = on
                if on && !editing { Tips.shared.enter(id, label: name, key: nil, rect: rect) } else { Tips.shared.leave(id) }
            }
            return p
        }
    }

    // MARK: Background

    private func bgButton(_ active: Project) -> some View {
        Button { model.popover = model.popover == "background" ? nil : "background" } label: {
            RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(Color.hex(active.bgColor)).frame(width: 16, height: 16)
                .insetRing(Color(white: 0.5, opacity: 0.35), radius: 5)
                .frame(width: Metric.icon, height: Metric.icon)
        }
        .buttonStyle(ChipStyle(on: model.popover == "background", label: "Background"))
        .anchor("background")
        .tooltip("Background")
        .accessibilityLabel("Background")
        .accessibilityValue(model.popover == "background" ? "Open" : "")
    }

    private var zoomButton: some View {
        Button { model.popover = model.popover == "zoom" ? nil : "zoom" } label: {
            Text("\(Int((model.zoom * 100).rounded()))%")
                .font(.jakarta(TypeSize.body, 500, tabular: true))
                .padding(.horizontal, 8)
                .frame(minWidth: 52, minHeight: Metric.icon)
        }
        .buttonStyle(ChipStyle(on: model.popover == "zoom", label: "Zoom"))
        .anchor("zoom")
        .tooltip("Zoom")
        .accessibilityLabel("Zoom \(Int((model.zoom * 100).rounded())) percent")
    }
}

/// The background popover (pattern, density, colour).
struct BackgroundPopover: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var frame: CGRect = .zero

    var body: some View {
        if let p = model.active {
            VStack(alignment: .leading, spacing: 0) {
                Segmented(options: [SegOption(id: "dots", label: "Dots", icon: "Grip"), SegOption(id: "grid", label: "Grid", icon: "Grid3x3"), SegOption(id: "plain", label: "Plain", icon: "Square")],
                          selection: p.pattern) { model.save(board: p.id, ["pattern": $0]) }
                if p.pattern != "plain" {
                    HStack {
                        Text("Density").foregroundStyle(t.text3)
                        Spacer()
                        Text(densities[densityIndex(p.density)].name).foregroundStyle(t.text2)
                    }
                    .font(.jakarta(TypeSize.caption, 500))
                    .padding(.horizontal, 2).padding(.top, 14).padding(.bottom, 8)
                    StepSlider(index: densityIndex(p.density), count: densities.count, onChange: { model.save(board: p.id, ["density": densities[$0].value]) },
                               onDoubleClick: { model.save(board: p.id, ["density": 1.0]) })
                }
                Text("Color").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).padding(.horizontal, 2).padding(.top, 14).padding(.bottom, 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 6) {
                    ForEach(boardSwatches, id: \.self) { c in
                        Swatch(color: c, on: p.bgColor.uppercased() == c) { model.save(board: p.id, ["bgColor": c]) }
                    }
                }
                FillRow(id: "board-bg", color: p.bgColor, autoColor: p.bgColor, allowAuto: false, title: "Canvas color", swatches: boardSwatches, host: frame,
                        onCommit: { c in if let c { model.save(board: p.id, ["bgColor": c]) } },
                        onPreview: { c in model.save(board: p.id, ["bgColor": c]) })
                    .padding(.top, 8)
            }
            .padding(10)
            .frame(width: 272)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.popover).fill(t.surface).popShadow(t, radius: Metric.Radius.popover))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Background")
            .focusScope("background")
            .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        }
    }
}

/// The zoom menu.
struct ZoomMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        MenuList(entries: [
            MenuEntry(label: "Zoom in", icon: "Plus", shortcut: "+") { model.cmd("zoomBy", ["value": 1.25]) },
            MenuEntry(label: "Zoom out", icon: "Minus", shortcut: "−") { model.cmd("zoomBy", ["value": 0.8]) },
            MenuEntry(label: "Zoom to 100%", icon: "Search", shortcut: "⇧0") { model.cmd("zoomTo", ["value": 1.0]) },
            MenuEntry(label: "Zoom to fit", icon: "Maximize", shortcut: "⇧1") { model.cmd("zoomToFit") },
            .sep,
            MenuEntry(label: "Shortcuts", icon: "Keyboard", shortcut: "?") { model.showKeys = true },
        ], onClose: { model.popover = nil })
    }
}

/// Mouse handling for rows and tabs, from AppKit's own events (SwiftUI tap and drag gestures
/// inside scroll views are unreliable): a click with its count and modifiers, a drag once the
/// pointer moves 4 points (reported in the view's own coordinates, from its top left), and a
/// right-click or control-click (reported in the root space, for the menu). Sits behind the
/// row's buttons, which keep their own clicks.
struct PressArea: NSViewRepresentable {
    var onClick: (_ count: Int, _ modifiers: NSEvent.ModifierFlags) -> Void
    var onDrag: ((CGPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    var onMenu: ((CGPoint) -> Void)?
    /// The pointer entered or left, with the area's frame in the root space (for tooltips).
    var onHover: ((Bool, CGRect) -> Void)?

    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.area = self }

    final class V: NSView {
        var area: PressArea?
        private var start: NSPoint?
        private var dragging = false
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { hover(true) }
        override func mouseExited(with e: NSEvent) { hover(false) }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { area?.onHover?(false, .zero) }
        }
        private func hover(_ on: Bool) {
            guard let onHover = area?.onHover, let root = window?.contentView else { return }
            var r = root.convert(bounds, from: self)
            if !root.isFlipped { r.origin.y = root.bounds.height - r.maxY }
            onHover(on, r)
        }

        override func mouseDown(with e: NSEvent) {
            if e.modifierFlags.contains(.control) { menu(e); return }
            start = convert(e.locationInWindow, from: nil)
            dragging = false
        }
        override func mouseDragged(with e: NSEvent) {
            guard let start, let onDrag = area?.onDrag else { return }
            let p = convert(e.locationInWindow, from: nil)
            if !dragging, hypot(p.x - start.x, p.y - start.y) < 4 { return }
            dragging = true
            onDrag(p)
        }
        override func mouseUp(with e: NSEvent) {
            guard start != nil else { return }
            start = nil
            if dragging {
                dragging = false
                area?.onDragEnd?()
            } else {
                area?.onClick(e.clickCount, e.modifierFlags)
            }
        }
        override func rightMouseDown(with e: NSEvent) { menu(e) }

        private func menu(_ e: NSEvent) {
            guard let onMenu = area?.onMenu, let root = window?.contentView else { return }
            let p = root.convert(e.locationInWindow, from: nil)
            onMenu(CGPoint(x: p.x, y: root.isFlipped ? p.y : root.bounds.height - p.y))
        }
    }
}

/// An inline text field that opens with its text selected (tab and layer renaming).
/// Enter or clicking away saves, Escape cancels (nil).
struct InlineField: NSViewRepresentable {
    let text: String
    let font: CTFont
    var minWidth: CGFloat = 24
    var maxWidth: CGFloat = 220
    var color: NSColor = .labelColor
    let onDone: (String?) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = Field(string: text)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = font as NSFont
        f.textColor = color
        f.lineBreakMode = .byClipping
        f.cell?.isScrollable = true
        f.delegate = context.coordinator
        f.onDone = { context.coordinator.finish($0) }
        DispatchQueue.main.async {
            f.window?.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
        }
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let w = (nsView.stringValue as NSString).size(withAttributes: [.font: font as NSFont]).width + 4
        return CGSize(width: min(maxWidth, max(minWidth, w)), height: 18)
    }
    func makeCoordinator() -> C { C(onDone: onDone) }

    final class C: NSObject, NSTextFieldDelegate {
        let onDone: (String?) -> Void
        var done = false
        init(onDone: @escaping (String?) -> Void) { self.onDone = onDone }
        func finish(_ v: String?) {
            guard !done else { return }
            done = true
            onDone(v)
        }
        func controlTextDidEndEditing(_ obj: Notification) { finish((obj.object as? NSTextField)?.stringValue) }
        func controlTextDidChange(_ obj: Notification) { (obj.object as? NSTextField)?.invalidateIntrinsicContentSize() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) { finish(nil); control.window?.makeFirstResponder(nil); return true }
            if sel == #selector(NSResponder.insertNewline(_:)) { finish(control.stringValue); control.window?.makeFirstResponder(nil); return true }
            return false
        }
    }
    final class Field: NSTextField { var onDone: ((String?) -> Void)? }
}

// MARK: Brand, toasts

/// The Crunch mark, top right: a C in a circle, following the canvas tone.
struct BrandMark: View {
    var dark: Bool
    var size: CGFloat = 36
    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 1024
            ctx.translateBy(x: 12 * k, y: 12 * k)
            ctx.scaleBy(x: k, y: k)
            ctx.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 1000, height: 1000)), with: .color(dark ? .white : .black))
            ctx.fill(Path(ellipseIn: CGRect(x: 72, y: 72, width: 856, height: 856)), with: .color(dark ? .black : .white))
            let c = CGMutablePath()
            SVGPath.add(BrandMark.cPath, to: c)
            ctx.fill(Path(c), with: .color(dark ? .white : .black))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Crunch")
    }

    static let cPath = "M773.455 426.136H613.227C612.091 412.879 609.061 400.852 604.136 390.057C599.402 379.261 592.773 369.981 584.25 362.216C575.917 354.261 565.784 348.201 553.852 344.034C541.92 339.678 528.379 337.5 513.227 337.5C486.712 337.5 464.269 343.939 445.898 356.818C427.716 369.697 413.89 388.163 404.42 412.216C395.14 436.269 390.5 465.152 390.5 498.864C390.5 534.47 395.235 564.299 404.705 588.352C414.364 612.216 428.284 630.208 446.466 642.33C464.648 654.261 486.523 660.227 512.091 660.227C526.674 660.227 539.742 658.428 551.295 654.83C562.848 651.042 572.886 645.644 581.409 638.636C589.932 631.629 596.845 623.201 602.148 613.352C607.64 603.314 611.333 592.045 613.227 579.545L773.455 580.682C771.561 605.303 764.648 630.398 752.716 655.966C740.784 681.345 723.833 704.83 701.864 726.42C680.083 747.822 653.095 765.057 620.898 778.125C588.701 791.193 551.295 797.727 508.682 797.727C455.273 797.727 407.356 786.269 364.932 763.352C322.697 740.436 289.269 706.723 264.648 662.216C240.216 617.708 228 563.258 228 498.864C228 434.091 240.5 379.545 265.5 335.227C290.5 290.72 324.212 257.102 366.636 234.375C409.061 211.458 456.409 200 508.682 200C545.424 200 579.231 205.019 610.102 215.057C640.974 225.095 668.057 239.773 691.352 259.091C714.648 278.22 733.398 301.799 747.602 329.83C761.807 357.86 770.424 389.962 773.455 426.136Z"
}

/// Toasts: announced to VoiceOver; pointing at them keeps them up (Base UI Toast).
struct ToastsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            ForEach(model.toasts) { t in
                HStack(spacing: 8) {
                    if t.error { Circle().fill(Color.hex(0xF87171)).frame(width: 6, height: 6) }
                    Text(t.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(.jakarta(TypeSize.body, 500))
                .foregroundStyle(model.tone.dark ? Color.hex(0x171717) : Color.hex(0xFAFAFA))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxWidth: 480)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.group).fill(model.tone.dark ? Color.hex(0xF2F2F1) : Color.hex(0x171717)).shadow(color: .black.opacity(0.3), radius: 12, y: 8))
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.98)), removal: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .onHover { model.toastsHeld = $0 }
        .chrome(!model.toasts.isEmpty)
    }
}
