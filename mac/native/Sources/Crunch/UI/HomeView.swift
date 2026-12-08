import AppKit
import SwiftUI

// The home page: every canvas as a rounded square preview with its name and when it was last used,
// after a big plus that makes a new one.

struct HomeView: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t

    private var ground: Color { t.dark ? .hex(0x191919) : .hex(0xF7F7F6) }
    /// Side margins: the cards keep to a comfortable width on a big screen.
    private var margin: CGFloat { max(40, (size.width - 1240) / 2) }

    var body: some View {
        ZStack(alignment: .top) {
            ground
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 290), spacing: 28, alignment: .top)], alignment: .leading, spacing: 32) {
                        NewCanvasCard()
                        ForEach(model.recent) { CanvasCard(project: $0) }
                    }
                    .padding(.horizontal, margin).padding(.top, 96).padding(.bottom, 56)
                    .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
                    // A click between the cards finishes renaming.
                    .background(PressArea(onClick: { _, _ in model.window?.makeFirstResponder(nil) }))
                }
                .onAppear { model.chrome.reveal = { id in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } }
                .onDisappear { model.chrome.reveal = nil }
            }
            topBar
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
                IconButton(icon: "Archive", on: model.panel == "trash", tip: "Recently deleted") { model.toggle(panel: "trash") }.anchor("open:trash")
                IconButton(icon: "Settings", tip: "Settings", tipKey: model.key("settings")) { model.openSettings() }
            }
            .padding(.leading, 23).padding(.trailing, 17)
        }
        // The same room above and below the buttons, which stay where the sidebar has them.
        .frame(height: SidebarView.headerHeight + 2 * SidebarView.top)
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

private struct NewCanvasCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let shape = RoundedRectangle(cornerRadius: Card.radius, style: .continuous)
            Button { model.newBoard() } label: {
                shape.fill(hover ? t.surfaceHover : t.surface)
                    .overlay(shape.strokeBorder(hover ? t.borderStrong : t.border, lineWidth: 1))
                    .overlay(Icon("Plus", size: 56).foregroundStyle(hover ? t.text : t.text3))
                    .aspectRatio(1, contentMode: .fit)
                    .contentShape(shape)
            }
            .buttonStyle(PressLook())
            .focusItem("canvas-new", group: Card.group, radius: Card.radius, activate: { model.newBoard() }, onKey: { Card.rows($0, "canvas-new", model.chrome) })
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .accessibilityLabel("New canvas")
            Text("New canvas").font(.jakarta(TypeSize.emphasis, 600)).foregroundStyle(t.text).accessibilityHidden(true)
        }
    }

    private struct PressLook: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.985 : 1).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

private struct CanvasCard: View {
    let project: Project
    @EnvironmentObject var model: AppModel
    @ObservedObject private var previews = CanvasPreviews.shared
    @Environment(\.tone) private var t
    @State private var hover = false
    @State private var frame: CGRect = .zero

    private var key: String { "canvas-\(project.id)" }
    private var menuOpen: Bool { model.menu?.kind == "card" && model.menu?.projectId == project.id }
    private func menu(_ p: CGPoint) { model.menu = ContextMenuState(point: p, world: .zero, kind: "card", projectId: project.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            picture
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if model.renameId == project.id {
                        InlineField(text: project.name, font: Fonts.jakarta(size: TypeSize.emphasis, weight: 600), minWidth: 60, maxWidth: 260, color: NSColor(t.text)) { model.rename(board: project.id, to: $0) }
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(t.surface))
                            .insetRing(t.accent, radius: Metric.Radius.sm)
                            .padding(.horizontal, -6).padding(.vertical, -1)
                    } else {
                        Text(project.name).font(.jakarta(TypeSize.emphasis, 600)).foregroundStyle(t.text).lineLimit(1).truncationMode(.tail)
                            .allowsHitTesting(false)
                            .background(PressArea(onClick: { n, _ in if n >= 2 { model.renameId = project.id } }, onMenu: menu))
                    }
                }
                .frame(height: 18)
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(CanvasTime.label(project.usedAt)).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).lineLimit(1)
                }
            }
        }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: Card.radius, style: .continuous)
        let lit = hover || menuOpen
        return Color.hex(project.bgColor)
            .overlay {
                if let img = previews.images[project.id] {
                    Image(decorative: img, scale: 2).resizable().interpolation(.high).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: previews.images[project.id] == nil)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(white: 0.5, opacity: lit ? 0.4 : 0.22), lineWidth: 1))
            .elevation(.panel, dark: t.dark, on: lit)
            .allowsHitTesting(false)
            // The card's own clicks; the ⋯ button above keeps its own.
            .background(PressArea(onClick: { _, _ in model.open(board: project.id) }, onMenu: menu))
            .overlay(alignment: .topTrailing) {
                if lit {
                    IconButton(icon: "Ellipsis") { menu(CGPoint(x: frame.maxX - 40, y: frame.minY + 46)) }
                        .background(RoundedRectangle(cornerRadius: Metric.Radius.icon).fill(t.surface).elevation(.raised, t, radius: Metric.Radius.icon))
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
                           case 51, 117: model.confirmDelete = project; return true  // Delete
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
            .accessibilityAction(named: "Delete") { model.confirmDelete = project }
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
