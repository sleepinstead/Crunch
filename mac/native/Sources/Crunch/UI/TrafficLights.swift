import AppKit
import SwiftUI

/// The window's close, minimise and zoom buttons, as part of the sidebar's header so they slide in
/// and out with it. They are macOS's own buttons (`NSWindow.standardWindowButton(_:for:)`), so
/// they look and behave exactly as the running macOS draws them: grey while the window isn't
/// active, symbols on hover, ⌥ on the green one to zoom instead of entering full screen.
struct TrafficLights: NSViewRepresentable {
    /// Crunch's own light or dark interface, which can differ from the Mac's: the buttons and
    /// their inactive dots are drawn for the sidebar they sit on, not for the system setting.
    @Environment(\.tone) private var t
    func makeNSView(context: Context) -> LightsView { LightsView() }
    func updateNSView(_ v: LightsView, context: Context) {
        let name: NSAppearance.Name = t.dark ? .darkAqua : .aqua
        if v.appearance?.name != name { v.appearance = NSAppearance(named: name) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LightsView, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

final class LightsView: NSView {
    private let buttons: [NSButton]
    /// The inactive look: grey dots under each button, shown while the window isn't active.
    private var dots: [NSView] = []
    private var inside = false
    private var observers: [NSObjectProtocol] = []

    init() {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { NSWindow.standardWindowButton($0, for: style) }
        super.init(frame: .zero)
        // The system's spacing: each button's own width plus 6 pt.
        var x: CGFloat = 0
        for b in buttons {
            b.setFrameOrigin(NSPoint(x: x, y: 0))
            let d: CGFloat = 12
            let dot = NSView(frame: NSRect(x: b.frame.midX - d / 2, y: b.frame.midY - d / 2, width: d, height: d))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = d / 2
            dot.layer?.borderWidth = 0.5
            dot.isHidden = true
            dots.append(dot)
            addSubview(dot)
            addSubview(b)
            x += b.frame.width + 6
        }
        tint()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override var intrinsicContentSize: NSSize {
        NSSize(width: buttons.last.map { $0.frame.maxX } ?? 0, height: buttons.map(\.frame.height).max() ?? 0)
    }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let w = window else { return }
        buttons[safe: 0]?.target = w
        buttons[safe: 0]?.action = #selector(NSWindow.performClose(_:))
        buttons[safe: 1]?.target = w
        buttons[safe: 1]?.action = #selector(NSWindow.performMiniaturize(_:))
        buttons[safe: 2]?.target = self
        buttons[safe: 2]?.action = #selector(zoom(_:))
        // Grey while the window isn't the active one, coloured again when it is.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.redraw() }
            })
        }
        // Switching to another app leaves this window key, so the app's own activation counts too.
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.redraw() }
            })
        }
        redraw()
    }

    /// Green: full screen, or zoom with ⌥ (as the system's own button does).
    @objc private func zoom(_ sender: Any?) {
        guard let w = window else { return }
        if NSEvent.modifierFlags.contains(.option) { w.performZoom(sender) } else { w.toggleFullScreen(sender) }
    }

    // Hovering any of the three shows all their symbols, as in a title bar. The buttons ask their
    // superview whether the pointer is in their group.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { inside = true; redraw() }
    override func mouseExited(with event: NSEvent) { inside = false; redraw() }
    @objc func _mouseInGroup(_ button: NSButton) -> Bool { inside }

    /// Away from the window AppKit draws these standalone buttons blank, so the inactive state is
    /// drawn here: grey dots, as macOS shows them, with the colours back while hovered.
    private var active: Bool { guard let w = window else { return true }; return NSApp.isActive && (w.isKeyWindow || w.isMainWindow) }

    private func redraw() {
        let grey = !active
        // Hovered, the buttons show over the dots (colour where AppKit draws it, grey otherwise).
        buttons.forEach { $0.isHidden = grey && !inside; $0.needsDisplay = true }
        dots.forEach { $0.isHidden = !grey }
    }

    private func tint() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for dot in dots {
                dot.layer?.backgroundColor = (dark ? NSColor(white: 1, alpha: 0.2) : NSColor(white: 0, alpha: 0.12)).cgColor
                dot.layer?.borderColor = (dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.06)).cgColor
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); tint() }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
