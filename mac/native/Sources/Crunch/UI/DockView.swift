import AppKit
import SwiftUI

// The dock: add (text, sticky note), background, zoom and Recently deleted.

/// The two board colours offered beside the colour picker: light and dark.
let boardSwatches = ["#FFFFFF", "#191919"]
let densities: [(value: Double, name: String)] = [(0.5, "Sparse"), (0.7, "Airy"), (1, "Default"), (1.4, "Tight"), (2, "Dense")]
func densityIndex(_ d: Double) -> Int {
    densities.indices.min { abs(densities[$0].value - d) < abs(densities[$1].value - d) } ?? 2
}

struct DockView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion

    var body: some View {
        if let active = model.active {
            HStack(spacing: 2) {
                // What can be added: images, videos and files from +, then text, notes and shapes.
                IconButton(icon: "Plus", on: model.popover == "add", tip: "Add images, videos or files") { model.popover = model.popover == "add" ? nil : "add" }
                    .anchor("add")
                IconButton(icon: "sf:textformat", on: model.textTool, tip: "Text", tipKey: model.key("addText")) { model.cmd("textTool", ["on": !model.textTool]) }
                IconButton(icon: "sf:note.text", tip: "Sticky note", tipKey: model.key("addNote")) { model.cmd("addNote") }
                IconButton(icon: "sf:square.on.circle", on: model.popover == "shapes", tip: "Shape", tipKey: model.key("addShape")) {
                    if model.popover == "shapes" { model.popover = nil } else { model.openShapes() }
                }
                .anchor("shapes")
                Rectangle().fill(t.border).frame(width: 1, height: 18).padding(.horizontal, 3)
                bgButton(active)
                zoomButton
                IconButton(icon: "Archive", on: model.panel == "trash", tip: "Recently deleted") { model.toggle(panel: "trash") }.anchor("open:trash")
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.panel).fill(t.surface).elevation(.panel, t, radius: Metric.Radius.panel))
            .anchor("dock")
            .chrome(!(model.interacting && model.settings.fadeDock))
            .opacity(model.interacting && model.settings.fadeDock ? 0.35 : 1)
            .animation(Ease.standard(0.2, motion: motion), value: model.interacting)
        }
    }

    // MARK: Background

    private func bgButton(_ active: Project) -> some View {
        Button { model.popover = model.popover == "background" ? nil : "background" } label: {
            Circle().fill(Color.hex(active.bgColor)).frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(Color(white: 0.5, opacity: 0.35), lineWidth: 1))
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

/// The background popover.
struct BackgroundPopover: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var frame: CGRect = .zero

    var body: some View {
        if let p = model.active {
            VStack(alignment: .leading, spacing: 0) {
                BackgroundControls(id: "board-bg", board: p.board, host: frame) { patch in
                    var patch = patch
                    if let v = patch.removeValue(forKey: "strength") as? Double {
                        patch["look"] = CanvasLook.json(strength: v)
                    }
                    model.save(board: p.id, patch)
                }
            }
            .padding(10)
            .frame(width: 264)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.popover).fill(t.surface).elevation(.popup, t, radius: Metric.Radius.popover))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Background")
            .focusScope("background")
            .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        }
    }
}

/// What + adds: images, videos and files from this Mac, an image from a link, or what was copied.
struct AddMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        MenuList(entries: [
            MenuEntry(label: "Upload images, videos or files…", icon: "Upload", shortcut: model.key("addImages")) { model.chooseUpload(at: .center) },
            MenuEntry(label: "Add from URL…", icon: "Link2", shortcut: model.key("addFromURL")) { model.urlDialog = .center },
            MenuEntry(label: "Paste", icon: "ClipboardPaste", shortcut: "⌘V") { model.paste(at: .center) },
        ], onClose: { model.popover = nil }, minWidth: 240)
    }
}

/// The zoom menu.
struct ZoomMenu: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        MenuList(entries: [
            MenuEntry(label: "Zoom in", icon: "Plus", shortcut: model.key("zoomIn")) { model.cmd("zoomBy", ["value": 1.25]) },
            MenuEntry(label: "Zoom out", icon: "Minus", shortcut: model.key("zoomOut")) { model.cmd("zoomBy", ["value": 0.8]) },
            MenuEntry(label: "Zoom to 100%", icon: "Search", shortcut: model.key("actualSize")) { model.cmd("zoomTo", ["value": 1.0]) },
            MenuEntry(label: "Zoom to fit", icon: "Maximize", shortcut: model.key("zoomToFit")) { model.cmd("zoomToFit") },
            .sep,
            MenuEntry(label: "Shortcuts", icon: "Keyboard", shortcut: model.key("shortcuts")) { model.showKeys = true },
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
    /// A drag began here (where the mouse went down), with the keys held.
    var onDragBegin: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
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
            if !dragging { area?.onDragBegin?(start, e.modifierFlags) }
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

/// The Crunch mark, top left: a C in a ring, following the canvas tone. Drawn from
/// design/logo-updated.svg (light) and design/Logo-Inverted.svg (dark), in their 3250-unit box.
struct BrandMark: View {
    var dark: Bool
    var size: CGFloat = 36
    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 3250
            ctx.scaleBy(x: k, y: k)
            let ink = GraphicsContext.Shading.color(dark ? .white : .black)
            let ground = GraphicsContext.Shading.color(dark ? .black : .white)
            func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: 1625 - r, y: 1625 - r, width: 2 * r, height: 2 * r)) }
            ctx.fill(circle(1562.5), with: ground)
            ctx.stroke(circle(1562.5), with: ink, lineWidth: 125)
            ctx.stroke(circle(825), with: ink, lineWidth: 150)
            // The C's opening.
            ctx.fill(Path(CGRect(x: 2262, y: 1375, width: 300, height: 500)), with: ground)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Crunch")
    }
}

/// Toasts: announced to VoiceOver; pointing at them keeps them up (Base UI Toast).
struct ToastsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let v = model.updatedTo {
                ToastPill(text: "Updated to \(v)", action: ("What’s new", model.showWhatsNew), onClose: model.closeWhatsNew)
                    .transition(.opacity.combined(with: .offset(y: 4)))
            }
            ForEach(model.toasts) { t in
                ToastPill(text: t.text, error: t.error, action: t.action.map { a in (a.label, { a.run(); model.closeToast(t.id) }) }) { model.closeToast(t.id) }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.98)), removal: .opacity))
            }
        }
        .onHover { model.toastsHeld = $0 }
    }
}

/// One message: what happened, maybe a button, and a cross.
private struct ToastPill: View {
    static let maxWidth: CGFloat = 320
    let text: String
    var error = false
    var action: (label: String, run: () -> Void)?
    let onClose: () -> Void
    @Environment(\.tone) private var t
    var body: some View {
        HStack(spacing: 8) {
            if error { Circle().fill(t.danger).frame(width: 6, height: 6).accessibilityHidden(true) }
            Text(text).lineLimit(1).foregroundStyle(t.text)
            HStack(spacing: 2) {
                if let action {
                    Button(action: action.run) { Text(action.label).font(.jakarta(TypeSize.body, 600)).fixedSize().padding(.horizontal, 10).frame(height: 26) }
                        .buttonStyle(ToastButton(filled: true))
                        .padding(.leading, 4)
                }
                Button(action: onClose) { Icon("X", size: 14).frame(width: 26, height: 26) }
                    .buttonStyle(ToastButton())
                    .accessibilityLabel("Dismiss")
            }
        }
        .font(.jakarta(TypeSize.body, 500))
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.popover).fill(t.surface).elevation(.popup, t, radius: Metric.Radius.popover))
        .chrome()
        .frame(maxWidth: Self.maxWidth, alignment: .trailing)
        .accessibilityElement(children: .contain)
    }
}

private struct ToastButton: PrimitiveButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(Look(filled: filled))
            .focusItem(radius: Metric.Radius.inner, activate: configuration.trigger)
    }
    private struct Look: ButtonStyle {
        let filled: Bool
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, filled: filled) }
    }
    private struct Face: View {
        let configuration: ButtonStyle.Configuration
        let filled: Bool
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            let step = (filled ? 1 : 0) + (configuration.isPressed ? 2 : hover ? 1 : 0)
            configuration.label
                .foregroundStyle(filled || hover || configuration.isPressed ? t.text : t.text3)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.inner).fill(t.text.opacity([0, 0.07, 0.12, 0.17][step])))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.15), value: step)
        }
    }
}
