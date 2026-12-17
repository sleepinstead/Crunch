import AppKit
import Quartz
import SwiftUI

/// The window: the canvas, with the interface (SwiftUI) over it. Clicks, scrolls, pinches and
/// drops that miss the interface go to the canvas.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    let window: CrunchWindow
    let canvas: CanvasView
    let model: AppModel
    private let root: RootContainer
    private let overlay: OverlayView
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var moveMonitor: Any?
    private var flagsMonitor: Any?

    init(updater: Updater) {
        window = CrunchWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        canvas = CanvasView(frame: .zero)
        model = AppModel(canvas: canvas, updater: updater)
        root = RootContainer(model: model)
        let sink = RegionSink()
        let host = NSHostingView(rootView: AnyView(
            // The interface covers the whole window, title bar strip included, in the same
            // coordinates as the canvas (no safe-area inset).
            RootView()
                .ignoresSafeArea()
                .environmentObject(model)
                .onPreferenceChange(ChromeRegionKey.self) { sink.view?.regions = $0 }
        ))
        overlay = OverlayView(host: host)
        sink.view = overlay
        overlay.capturesAll = { [unowned model] in model.modalOpen || model.home }
        super.init()

        window.title = "Crunch"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 740, height: 480)
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(srgbRed: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF5 / 255, alpha: 1)
        window.fallbackResponder = root

        for v in [canvas, overlay] as [NSView] {
            v.frame = root.bounds
            v.autoresizingMask = [.width, .height]
            root.addSubview(v)
        }
        window.contentView = root
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Crunch")
        // A frame saved when the window could be smaller.
        if window.frame.width < window.minSize.width || window.frame.height < window.minSize.height {
            var f = window.frame
            f.size = NSSize(width: max(f.width, window.minSize.width), height: max(f.height, window.minSize.height))
            window.setFrame(f, display: false)
        }
        model.window = window
        FillCenter.shared.window = window
        keyMonitor = model.installKeys()
        // The pointer, for the sidebar's hover peeking (UI/SidebarPeek.swift).
        window.acceptsMouseMovedEvents = true
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) { [weak self] e in
            guard let self, e.window === self.window, let v = self.window.contentView else { return e }
            let p = v.convert(e.locationInWindow, from: nil)
            let root = CGPoint(x: p.x, y: v.isFlipped ? p.y : v.bounds.height - p.y)
            if v.bounds.contains(p) { self.model.pointerMoved(to: root) } else { self.model.pointerLeftWindow() }
            return e
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            if let self, e.window === self.window { self.canvas.modifiersChanged(e.modifierFlags) }
            return e
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, e.window === self.window, let v = self.window.contentView else { return e }
            let p = v.convert(e.locationInWindow, from: nil)
            let root = CGPoint(x: p.x, y: v.isFlipped ? p.y : v.bounds.height - p.y)
            self.model.closePanelIfOutside(root)
            self.model.pointerPressed(at: root)
            return e
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        hideSystemLights()
        _ = window.makeFirstResponder(root)
        model.start()
    }

    /// The window's own buttons stay hidden: the traffic lights are part of the sidebar
    /// (UI/TrafficLights.swift), sliding in and out with it.
    private func hideSystemLights() {
        for t in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(t)?.isHidden = true }
    }

    // AppKit can bring its buttons back when it lays the title bar out again.
    func windowDidResize(_ notification: Notification) { hideSystemLights() }
    func windowDidEnterFullScreen(_ notification: Notification) { hideSystemLights() }
    func windowDidExitFullScreen(_ notification: Notification) { hideSystemLights() }
    func windowDidBecomeKey(_ notification: Notification) { hideSystemLights() }
    func windowDidResignKey(_ notification: Notification) {
        // A held Space ends when the window loses the keyboard.
        model.setSpace(false)
        Tips.shared.hide()
    }
    func windowWillClose(_ notification: Notification) {
        (NSApp.delegate as? AppDelegate)?.mainWindowWillClose()
        model.saveForQuit()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let moveMonitor { NSEvent.removeMonitor(moveMonitor) }
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        keyMonitor = nil
        clickMonitor = nil
    }
}

/// Holds the overlay weakly for the preference callback (no retain cycle through the view).
private final class RegionSink {
    weak var view: OverlayView?
}

/// The window. Nothing focused means the board has the keyboard: `makeFirstResponder(nil)` (or
/// the window itself) hands it to the root view, which takes Undo, Copy, Paste, Select All and Delete for the canvas.
final class CrunchWindow: NSWindow {
    weak var fallbackResponder: NSResponder?

    // Quick Look (videos and files) is controlled from the window.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = QuickLook.shared
        panel.delegate = QuickLook.shared
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        // Fields that end editing hand the keyboard to the window (or to nothing): the board.
        return super.makeFirstResponder(responder == nil || responder === self ? fallbackResponder : responder)
    }

    #if DEBUG
    /// Scripted test runs keep the window off-screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        TestScript.active ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
    #endif
}

/// The window's content view and the board's keyboard focus: the Edit menu's commands land here
/// when no text field is being edited.
final class RootContainer: NSView, NSMenuItemValidation {
    private unowned let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { .zero }
    override func drawFocusRingMask() {}
    // Keys the shortcuts don't use: no beep.
    override func keyDown(with event: NSEvent) {}

    private var free: Bool { !model.modalOpen && !model.tour && !model.home }

    @objc func undo(_ sender: Any?) { if free { model.cmd("undo") } }
    @objc func redo(_ sender: Any?) { if free { model.cmd("redo") } }
    @objc func copy(_ sender: Any?) { if free { model.copySelection() } }
    @objc func paste(_ sender: Any?) { if free { model.paste() } }
    @objc override func selectAll(_ sender: Any?) { if free { model.cmd("selectAll") } }
    @objc func delete(_ sender: Any?) { if free { model.cmd("delete") } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard free else { return false }
        switch item.action {
        case #selector(undo(_:)), #selector(redo(_:)): return model.loaded
        case #selector(copy(_:)): return model.selectedItems.contains { !$0.isText && !$0.isLocked }
        case #selector(paste(_:)): return model.loaded
        case #selector(selectAll(_:)): return !model.items.isEmpty
        case #selector(delete(_:)): return !model.selection.isEmpty
        default: return true
        }
    }
}
