import AppKit
import SwiftUI

/// Everything over the canvas, in Crunch's design.
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var anchors: [String: CGRect] = [:]
    /// The still window buttons stay until a full-screen page has finished fading out.
    @State private var lightsHeld = false

    var body: some View {
        let tone = model.tone
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                // Empty board.
                if !model.home && model.loaded && model.items.isEmpty && model.pending == 0 {
                    EmptyState().environment(\.tone, model.canvasTone).inFocusScope(model.chrome)
                        .frame(width: g.size.width, height: g.size.height - CanvasView.dockSpace)
                }

                // The logo sits on the canvas, top left, so it follows the canvas's tone; the sidebar
                // slides over it.
                if !model.home, !model.presenting, model.settings.showName {
                    BrandMark(dark: model.canvasTone.dark)
                        .position(x: 16 + 18, y: 16 + 18)
                        .allowsHitTesting(false)
                }

                if let r = model.noteBar, !model.presenting {
                    let below = NoteBarPlace.below(r)
                    NoteBar(below: below).inFocusScope(model.chrome).chrome()
                        .layoutPlaced(NoteBarPlace(rect: r, below: below), size: g.size)
                        .transition(.opacity)
                }
                // Where the sidebar's own button is, so it opens and closes on one spot. The icon stays
                // put and the sidebar slides over it; only its button goes while that is open.
                if !model.home && !model.presenting {
                    ZStack {
                        if !model.sidebarOpen {
                            Button { model.showSidebar() } label: { Color.clear.frame(width: Metric.small, height: Metric.small) }
                                .buttonStyle(ChipStyle())
                                .accessibilityLabel("Show sidebar")
                                .inFocusScope(model.chrome)
                                .chrome()
                        }
                        SidebarGlyph().fill(model.canvasTone.text2).frame(width: 17, height: 13.4)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .frame(width: Metric.small, height: Metric.small)
                    .environment(\.tone, model.canvasTone)
                    .padding(.leading, 20)
                    .padding(.bottom, SidebarView.top + (SidebarView.headerHeight - Metric.small) / 2)
                    .frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading)
                }
                if !model.presenting { SidebarView(size: g.size).inFocusScope(model.chrome) }

                if !model.home && !model.presenting {
                    VStack { Spacer(); DockView().inFocusScope(model.chrome) }
                        .frame(width: g.size.width)
                        .padding(.bottom, 18)
                }

                if model.home {
                    HomeView(size: g.size).inFocusScope(model.chrome)
                        .transition(model.motion == 0 ? .opacity : .opacity.combined(with: .scale(scale: 1.02)))
                }

                TrashPanel(size: g.size)

                // Bottom right: messages, over the update box.
                VStack(alignment: .trailing, spacing: 8) {
                    ToastsView().inFocusScope(model.chrome)
                    if let version = model.updateVersion, model.updateShown, model.panel == nil {
                        UpdateCard(version: version).inFocusScope(model.chrome).chrome()
                            .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                }
                .padding(.trailing, cornerRight(in: g.size))
                .padding(.bottom, cornerBottom(in: g.size))
                .frame(width: g.size.width, height: g.size.height, alignment: .bottomTrailing)

                popovers(in: g.size)
                settingsLayer(in: g.size)
                contextMenu(in: g.size)
                dialogs(in: g.size)
                // Over the dialogs: the new canvas popup has a colour of its own.
                FillPopupView()
                if model.tour { OnboardingView(size: g.size) }
                // The window's buttons over full-screen pages (the tour, New canvas): still, where
                // the home page has them, never part of a page's opening or closing.
                if model.tour || model.canvasDialog != nil || lightsHeld {
                    TrafficLights().padding(.leading, 23).frame(height: SidebarView.headerHeight + 2 * SidebarView.top)
                        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                        .environment(\.tone, model.tour ? .light : tone)
                        .transition(.identity)
                }
                TooltipView()
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .coordinateSpace(name: "root")
        .onChange(of: model.tour || model.canvasDialog != nil) { up in
            if up { lightsHeld = true } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { lightsHeld = false } }
        }
        .onPreferenceChange(AnchorKey.self) { a in
            anchors = a
            model.panelFrames = a.filter { $0.key.hasPrefix("panel:") || $0.key.hasPrefix("open:") || $0.key.hasPrefix("sidebar:") }
        }
        // System pieces (scrollbars, text selection, the traffic lights, sheets) follow the
        // interface's tone rather than the Mac's appearance.
        // The window's own background shows along its top edge: the same colour as what's behind.
        .onAppear { model.window?.backgroundColor = NSColor(Color.hex(edgeColor)) }
        .onChange(of: edgeColor) { c in model.window?.backgroundColor = NSColor(Color.hex(c)) }
        // The window's edge (macOS draws a light rim round dark windows, a top highlight on light
        // ones) follows what fills it: the canvas, or the home page.
        .onAppear { model.window?.appearance = NSAppearance(named: frameDark ? .darkAqua : .aqua) }
        .onChange(of: frameDark) { dark in model.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }
        .environment(\.tone, tone)
        .environment(\.motion, model.motion)
        .font(.jakarta(TypeSize.body, 500))
        .foregroundStyle(tone.text)
    }

    private var frameDark: Bool { Colors.isDark(edgeColor) }

    private var edgeColor: String {
        let ground = model.tone.dark ? "#191919" : "#F7F7F6"
        guard !model.home, let c = model.active?.bgColor, Colors.rgb(c) != nil else { return ground }
        return c
    }

    /// Messages' and the update box's distance from the right: beside Recently deleted while it's open.
    private func cornerRight(in size: CGSize) -> CGFloat {
        model.panel == nil ? 18 : Drawer<EmptyView>.width(in: size) + 24
    }

    /// And from the bottom: level with the dock, or above it when they'd meet.
    private func cornerBottom(in size: CGSize) -> CGFloat {
        guard !model.home, let dock = anchors["dock"], dock.maxX + 12 > size.width - cornerRight(in: size) - UpdateCard.width else { return 18 }
        return size.height - dock.minY + 12
    }

    // MARK: Popovers over the dock

    private func popovers(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if let which = model.popover, let a = anchors[which] {
                dismissLayer { model.popover = nil; FillCenter.shared.close() }
                Group {
                    switch which {
                    case "add": AddMenu()
                    case "shapes": ShapePicker()
                    case "background": BackgroundPopover()
                    default: ZoomMenu()
                    }
                }
                .chrome()
                .layoutPlaced(ClampedAt(point: CGPoint(x: a.midX, y: a.minY), above: true), size: size)
                .id(which)
                .transition(popup(from: CGPoint(x: a.midX, y: a.minY), in: size))
            }
        }
        .animation(Ease.popup(model.popover != nil, motion: model.motion), value: model.popover)
    }

    /// A popup grows out of the point it belongs to as it fades in. (On the view that fills the
    /// window: a transition inside the placing layout never runs.)
    private func popup(from p: CGPoint, in size: CGSize) -> AnyTransition {
        if model.motion == 0 { return .opacity }
        return .opacity.combined(with: .scale(scale: 0.92, anchor: UnitPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height))))
    }

    // MARK: Right-click menus

    private func contextMenu(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if let m = model.menu {
                dismissLayer { model.menu = nil }
                MenuList(entries: Menus.entries(for: m, model: model), onClose: { model.menu = nil }, minWidth: m.kind == "custom" ? 0 : m.kind == "card" ? 144 : 168)
                    .chrome()
                    .layoutPlaced(ClampedAt(point: m.point), size: size)
                    .transition(popup(from: m.point, in: size))
            }
        }
        .animation(Ease.popup(model.menu != nil, motion: model.motion), value: model.menu == nil)
    }

    /// Clicking outside a popover or menu closes it (and the click stops there).
    private func dismissLayer(_ close: @escaping () -> Void) -> some View {
        Color.black.opacity(0.0001).ignoresSafeArea().onTapGesture(perform: close).chrome()
            .simultaneousGesture(DragGesture(minimumDistance: 0).onEnded { _ in close() })
            // Gone at once, so the next click isn't caught while the popup fades.
            .transition(.identity)
    }

    // MARK: Dialogs

    /// Settings, over a dimmed window (under Crunch's menus, so its dropdowns open over it).
    @ViewBuilder private func settingsLayer(in size: CGSize) -> some View {
        ZStack {
            if model.settingsOpen {
                Color.hex(0x0F0F0F, 0.28).ignoresSafeArea().chrome().accessibilityHidden(true)
                    .onTapGesture { model.closeSettings() }
                    .transition(.opacity)
                // Rises into place as it opens; fades as it closes (only the panel moves, the dim stays put).
                SettingsDialog(size: size).chrome()
                    .transition(model.motion == 0 ? .opacity : .asymmetric(
                        insertion: .modifier(active: Arrive(amount: 1), identity: Arrive(amount: 0)),
                        removal: .opacity.combined(with: .scale(scale: 0.98))))
                    .frame(width: size.width, height: size.height)
            }
        }
    }

    @ViewBuilder private func dialogs(in size: CGSize) -> some View {
        // Fades away as it closes (it rises into place itself as it opens).
        ZStack {
            if let d = model.canvasDialog {
                CanvasDialog(draft: d, size: size).chrome()
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 0.985))))
            }
        }
        .animation(model.motion == 0 ? .linear(duration: 0.1) : .timingCurve(0.4, 0, 0.9, 0.6, duration: 0.2 * model.motion), value: model.canvasDialog == nil)
        if model.confirmDelete != nil || model.showKeys || model.urlDialog != nil || model.contactOpen {
            Color.hex(0x0F0F0F, 0.2).ignoresSafeArea().chrome().accessibilityHidden(true)
                // A stray click doesn't throw away a canvas being set up.
                .onTapGesture { if model.canvasDialog == nil { closeTopDialog() } }
                .transition(.opacity)
            Group {
                if let ps = model.confirmDelete {
                    let one = ps.count == 1
                    ConfirmDialog(title: one ? "Delete “\(ps[0].name)”?" : "Delete \(ps.count) canvases?",
                                  text: one ? "This removes the canvas. Its images and text move to Recently deleted, where you can restore them."
                                      : "This removes the canvases. Their images and text move to Recently deleted, where you can restore them.",
                                  confirm: one ? "Delete canvas" : "Delete \(ps.count) canvases", onConfirm: { model.delete(boards: ps) }, onClose: { model.confirmDelete = nil })
                } else if let at = model.urlDialog {
                    UrlDialog(onClose: { model.urlDialog = nil }) { url in model.ingest([.url(url, fallback: nil)], at: at) }
                } else if model.showKeys {
                    ShortcutsDialog { model.showKeys = false }
                } else if model.contactOpen {
                    ContactDialog { model.contactOpen = false }
                }
            }
            .chrome()
            .frame(width: size.width, height: size.height)
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
    }

    /// A click on the dim backdrop: closes the dialog, as Escape does.
    private func closeTopDialog() { model.escape() }
}

/// How Settings arrives: from a little smaller, lower and out of focus, to sharp and in place.
private struct Arrive: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.06 * amount, anchor: UnitPoint(x: 0.5, y: 0.6))
            .offset(y: 16 * amount)
            .blur(radius: 10 * amount)
            .opacity(1 - amount)
    }
}

extension View {
    /// Place this view with a custom layout inside a container of the given size.
    func layoutPlaced<L: Layout>(_ layout: L, size: CGSize) -> some View {
        layout { self }.frame(width: size.width, height: size.height)
    }
}

/// "Collect your first inspiration" on an empty board.
struct EmptyState: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    var body: some View {
        VStack(spacing: 0) {
            Text("Collect your first inspiration").font(.jakarta(TypeSize.title, 600)).foregroundStyle(t.text)
            HStack(spacing: 0) {
                Text("Paste an image, video or link with ")
                Text("⌘V").font(.system(size: 11, weight: .semibold)).kerning(0.2).foregroundStyle(t.text)
                    .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(t.surface))
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.sm).strokeBorder(t.borderStrong, lineWidth: 1))
                    .padding(.horizontal, 3)
                Text(", or drop files anywhere.")
            }
            .font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text2).padding(.top, 6)
            HStack(spacing: 8) {
                Button { model.chooseUpload(at: .center) } label: { Label { Text("Upload") } icon: { Icon("Upload", size: 14) } }
                    .buttonStyle(BtnStyle(kind: .secondary, large: true))
                Button { model.urlDialog = .center } label: { Label { Text("From URL") } icon: { Icon("Link2", size: 14) } }
                    .buttonStyle(BtnStyle(kind: .secondary, large: true))
            }
            .labelStyle(TightLabel())
            .padding(.top, 16)
            .chrome()
        }
        .multilineTextAlignment(.center)
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 6) { configuration.icon; configuration.title } }
}

struct ConfirmDialog: View {
    let title: String, text: String, confirm: String
    let onConfirm: () -> Void, onClose: () -> Void
    var body: some View {
        DialogBox {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(text: title)
                DialogText(text: text)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel", action: onClose).buttonStyle(BtnStyle(kind: .secondary))
                    Button(confirm) { onConfirm(); onClose() }.buttonStyle(BtnStyle(kind: .danger))
                }
                .padding(.top, 20)
            }
        }
        // Return straight away cancels: it must never destroy anything. Tab reaches the buttons.
        .focusScope("confirm", defaultAction: onClose)
    }
}

struct UrlDialog: View {
    let onClose: () -> Void
    let onSubmit: (String) -> Void
    @State private var value = ""
    @State private var focused = true
    @Environment(\.tone) private var t
    private var valid: Bool { value.trimmingCharacters(in: .whitespaces).range(of: "^(https?://|data:image/)\\S+$", options: [.regularExpression, .caseInsensitive]) != nil }

    var body: some View {
        DialogBox {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(text: "Add from URL")
                DialogText(text: "Paste a link to an image or a video (MP4 or MOV), or to a page with an image. It’s downloaded and kept on this Mac.")
                HStack(spacing: 8) {
                    DialogField(placeholder: "https://…", text: $value, focused: $focused, tone: t, onSubmit: submit, onCancel: onClose)
                        .modifier(FieldStyle(focused: focused))
                        .focusItem("url", ring: false, onFocus: { focused = true }, focusedNow: focused)
                    Button("Add", action: submit).buttonStyle(BtnStyle(kind: .primary)).disabled(!valid)
                }
                .padding(.top, 16)
            }
        }
        .focusScope("url", defaultAction: submit, initial: "url")
    }

    private func submit() {
        guard valid else { return }
        onSubmit(value.trimmingCharacters(in: .whitespaces))
        onClose()
    }
}

/// A dialog's text field: takes the keyboard as soon as it is in the window (however the dialog
/// was opened), Return submits, Escape cancels.
struct DialogField: NSViewRepresentable {
    let placeholder: String
    /// Its name for VoiceOver.
    var accessibilityName = "Image link"
    @Binding var text: String
    @Binding var focused: Bool
    let tone: Tone
    let onSubmit: () -> Void
    let onCancel: () -> Void
    /// Its type, when not the usual 13 pt (the New canvas screen's big name).
    var fontSize: CGFloat = 13
    var fontWeight: Double = 400
    /// Takes the keyboard as soon as it appears (off for a second field in the same screen).
    var autoFocus = true

    func makeNSView(context: Context) -> NSTextField {
        let f = AutoFocusField(string: text)
        f.autoFocus = autoFocus
        f.placeholderString = placeholder
        f.setAccessibilityLabel(accessibilityName)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = Fonts.jakarta(size: fontSize, weight: fontWeight) as NSFont
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = context.coordinator
        return f
    }
    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
        // Asked for the keyboard (Tab back to the field).
        if focused, f.currentEditor() == nil, let w = f.window { DispatchQueue.main.async { w.makeFirstResponder(f) } }
        // The interface's own colours, not the system appearance's.
        f.textColor = NSColor(tone.text)
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(tone.text3), .font: Fonts.jakarta(size: fontSize, weight: fontWeight) as NSFont,
        ])
        (f.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(tone.text)
    }
    func makeCoordinator() -> C { C(self) }

    final class C: NSObject, NSTextFieldDelegate {
        var parent: DialogField
        init(_ p: DialogField) { parent = p }
        func controlTextDidChange(_ obj: Notification) { parent.text = (obj.object as? NSTextField)?.stringValue ?? "" }
        func controlTextDidBeginEditing(_ obj: Notification) { parent.focused = true }
        func controlTextDidEndEditing(_ obj: Notification) { parent.focused = false }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(); return true }
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.onCancel(); return true }
            return false
        }
    }

    final class AutoFocusField: NSTextField {
        var autoFocus = true
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, autoFocus else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window else { return }
                w.makeFirstResponder(self)
            }
        }
    }
}

struct ShortcutsDialog: View {
    let onClose: () -> Void
    @Environment(\.tone) private var t
    @EnvironmentObject var model: AppModel

    /// The list, with the shortcuts as they are set now; a command without one is left out.
    private var rows: [(String, String)] {
        let s = model.settings.shortcuts
        func spaced(_ id: String) -> String? { s.keys(ShortcutCommand[id]).first.map { k in (k.mods.symbols.map(String.init) + [String(k.label.dropFirst(k.mods.symbols.count))]).joined(separator: " ") } }
        let boards = (1...9).map { "board\($0)" }
        // "⌥ 1–9" while the nine are in a row; otherwise the first one that has a shortcut.
        let board = boards.contains { s.isCustom(ShortcutCommand[$0]) } ? boards.lazy.compactMap(spaced).first : "⌥ 1–9"
        let stack = [spaced("sendToBack"), spaced("bringToFront")].compactMap { $0 }
        let list: [(String?, String)] = [
        ("⌘ V", "Paste image or link"), ("Drop", "Add files or web images"), ("Drag empty canvas", "Select area"),
        ("Space + drag", "Pan"), ("Scroll", "Pan"), ("Pinch / ⌘ scroll", "Zoom"), (spaced("zoomToFit"), "Zoom to fit"), (spaced("actualSize"), "Zoom to 100%"),
        ("Double-click", "Focus an image"), ("⌥ drag", "Duplicate while moving"), ("Drag outside a corner", "Rotate (⇧ snaps 15°)"),
        (spaced("rotate90"), "Rotate 90°"), ("Tab", "Next layer (⇧ previous)"), (spaced("addText").map { "\($0), then click" }, "Add text"), (spaced("addNote"), "Add sticky note"), (spaced("addShape"), "Add shape"), ("Double-click / ↵", "Edit text"), (spaced("duplicate"), "Duplicate"),
        (stack.count == 2 ? stack.joined(separator: "  ") : nil, "Send back / bring front"), ("⌘ Z", "Undo"), (spaced("settings"), "Settings"), (spaced("toggleSidebar"), "Show or hide sidebar"), ("⌫", "Delete"), (board, "Open a canvas"), (spaced("home"), "Home"),
        ]
        return list.compactMap { k, v in k.map { ($0, v) } }
    }
    var body: some View {
        DialogBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    DialogTitle(text: "Shortcuts")
                    Spacer()
                    IconButton(icon: "X", action: onClose)
                }
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        VStack(spacing: 0) {
                            if i > 0 { Rectangle().fill(t.border).frame(height: 1) }
                            HStack {
                                Text(r.1).font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text2)
                                Spacer()
                                Kbd(text: r.0)
                            }
                            .padding(.vertical, 7)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(.top, 14)
            }
        }
        .focusScope("shortcuts", defaultAction: onClose)
    }
}
