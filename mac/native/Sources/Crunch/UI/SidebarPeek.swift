import AppKit

// Hover peeking: the sidebar slides out while the pointer rests against the window's left edge,
// and slides away once the pointer has left it. One pointer watcher (MainWindow's mouse-moved
// monitor) drives it, so the edge and the panel agree.

extension AppModel {
    /// The strip along the left edge that brings the sidebar out.
    static let peekEdge: CGFloat = 8
    /// Where the traffic lights sit when the sidebar is out: pointing there brings it out.
    static let lightsCorner = CGSize(width: 96, height: 52)
    /// The pointer moved, in root coordinates (top left origin).
    func pointerMoved(to p: CGPoint) {
        let panel = panelFrames["sidebar:panel"] ?? .zero
        // The left edge, or the corner where the traffic lights sit (they show with the sidebar, so
        // reaching for them brings it out).
        // The strip's width is a setting (Settings › Interface › Sidebar on hover); Off turns hover
        // peeking off, corner included.
        let strip = CGFloat(AppSettings.sidebarEdgePx[settings.sidebarEdge] ?? Double(Self.peekEdge))
        let edge = strip > 0 && (p.x <= strip || (p.x <= Self.lightsCorner.width && p.y <= Self.lightsCorner.height))
        if sidebarOpen {
            guard sidebarPeek else { return }
            // Peeking: stay while the pointer is on the panel or the edge.
            if edge || panel.insetBy(dx: -6, dy: -6).contains(p) { cancelPeekClose() } else { closePeekSoon() }
            return
        }
        guard edge, canPeek else { peekOpen?.cancel(); peekOpen = nil; return }
        guard peekOpen == nil else { return }
        // A short rest, so a pointer just passing by (or headed for the Dock) doesn't trigger it.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.canPeek, !self.sidebarOpen else { return }
            self.peekOpen = nil
            self.sidebarPeek = true
            self.sidebarOpen = true
        }
        peekOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// The pointer left the window: a peek closes like any other leave.
    func pointerLeftWindow() {
        peekOpen?.cancel()
        peekOpen = nil
        if sidebarPeek { closePeekSoon() }
    }

    /// Nothing else is going on: no button held (dragging something toward the edge), no
    /// dialog, tour or panel drawer in front.
    private var canPeek: Bool {
        NSEvent.pressedMouseButtons == 0 && !modalOpen && !tour && !home && !presenting
    }

    private func closePeekSoon() {
        guard peekClose == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.tryClosePeek() }
        peekClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// Closes a peek unless something in the sidebar is in use (typing, a colour picker or menu
    /// opened from it, a row being dragged); then it checks again shortly.
    private func tryClosePeek() {
        peekClose = nil
        guard sidebarPeek, sidebarOpen else { return }
        let busy = FillCenter.shared.popup != nil || menu != nil || window?.firstResponder is NSText || NSEvent.pressedMouseButtons != 0
        if busy { closePeekSoon(); return }
        sidebarPeek = false
        sidebarOpen = false
    }

    private func cancelPeekClose() {
        peekClose?.cancel()
        peekClose = nil
    }

    /// A click inside a peeking sidebar pins it open (it stays when the pointer leaves).
    func pointerPressed(at p: CGPoint) {
        guard sidebarPeek, (panelFrames["sidebar:panel"] ?? .zero).contains(p) else { return }
        cancelPeek()
        sidebarPeek = false
    }

    /// Open the sidebar to stay.
    func showSidebar() {
        cancelPeek()
        sidebarPeek = false
        sidebarOpen = true
    }

    /// The sidebar was opened or closed outright (⌘S, the header button): nothing pending
    /// should undo that.
    func cancelPeek() {
        peekOpen?.cancel()
        peekOpen = nil
        cancelPeekClose()
    }
}
