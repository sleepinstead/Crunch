import AppKit
import SwiftUI

// The interface is one SwiftUI view over the canvas. Each control reports its frame; clicks,
// scrolls, pinches and drops anywhere else fall through to the canvas underneath.

struct ChromeRegionKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

/// Frames of controls that popovers and menus anchor to, by name.
struct AnchorKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, n in n } }
}

extension View {
    /// This view takes clicks (and the canvas under it doesn't).
    func chrome(_ on: Bool = true) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: ChromeRegionKey.self, value: on ? [g.frame(in: .named("root"))] : [])
        })
    }
    /// Name this view's frame for popovers anchored to it.
    func anchor(_ name: String) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: AnchorKey.self, value: [name: g.frame(in: .named("root"))])
        })
    }
}

/// The interface's layer over the canvas: holds the SwiftUI hosting view and decides which
/// clicks are the interface's. The filter lives here, not in the hosting view, because SwiftUI
/// hit-tests its own hosting view internally (inside scroll views, for one) and must get
/// honest answers there.
final class OverlayView: NSView {
    let host: NSView
    /// The interface's controls, in this view's coordinates (top left origin).
    var regions: [CGRect] = []
    /// While a dialog or the tour is up, every click belongs to the interface.
    var capturesAll: () -> Bool = { false }

    init(host: NSView) {
        self.host = host
        super.init(frame: .zero)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        guard capturesAll() || regions.contains(where: { $0.contains(p) }) else { return nil }
        // Inside the interface, a spot with nothing hit-testable (padding, a gap) still stops
        // the click: it never reaches the canvas underneath.
        return super.hitTest(point) ?? self
    }

    // AppKit passes a click nobody handled on to the view underneath (the canvas). A click on
    // the interface stays there.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}
}

/// Places one view at a point, kept inside the container with an 8 pt margin.
struct ClampedAt: Layout {
    var point: CGPoint
    /// above: the view's bottom sits `gap` above `point` (popovers over the dock), centred on x.
    var above = false
    var gap: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        let s = v.sizeThatFits(.unspecified)
        let m: CGFloat = 8
        var x = above ? point.x - s.width / 2 : point.x
        var y = above ? point.y - s.height - gap : point.y
        x = max(m, min(x, bounds.width - s.width - m))
        y = max(m, min(y, bounds.height - s.height - m))
        v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(s))
    }
}

// MARK: Tooltips: after a pause, then at once while moving between controls.

@MainActor
final class Tips: ObservableObject {
    static let shared = Tips()
    struct Tip: Equatable { let label: String; let key: String?; let rect: CGRect; var below = false }
    @Published var tip: Tip?
    private var pending: DispatchWorkItem?
    private var warmUntil = Date.distantPast
    private var owner: UUID?

    func enter(_ id: UUID, label: String, key: String?, rect: CGRect, below: Bool = false) {
        hide()
        owner = id
        let delay = Date() < warmUntil ? 0 : 1.0
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.owner == id else { return }
            self.tip = Tip(label: label, key: key, rect: rect, below: below)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func leave(_ id: UUID) {
        guard owner == id else { return }
        hide()
    }

    /// A control was clicked: the next tooltip waits its full time again.
    func pressed() {
        hide()
        warmUntil = .distantPast
    }

    func hide() {
        pending?.cancel()
        // Only after one was really shown: passing over controls shows nothing.
        if tip != nil { warmUntil = Date().addingTimeInterval(0.3) }
        owner = nil
        tip = nil
    }
}

private struct TooltipModifier: ViewModifier {
    let label: String?
    let key: String?
    let below: Bool
    @State private var id = UUID()
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
            .onHover { inside in
                guard let label else { return }
                if inside { Tips.shared.enter(id, label: label, key: key, rect: frame, below: below) } else { Tips.shared.leave(id) }
            }
            .simultaneousGesture(TapGesture().onEnded { Tips.shared.pressed() })
            .onDisappear { Tips.shared.leave(id) }
    }
}

extension View {
    /// A tooltip, with an optional shortcut chip (the web's `data-tip="Label (key)"`).
    /// `below`: under the control rather than over it.
    func tooltip(_ label: String?, key: String? = nil, below: Bool = false) -> some View { modifier(TooltipModifier(label: label, key: key, below: below)) }
}

struct TooltipView: View {
    @ObservedObject var tips = Tips.shared
    @Environment(\.tone) private var t
    var body: some View {
        GeometryReader { g in
            if let tip = tips.tip {
                let below = tip.below || tip.rect.minY < 44
                HStack(spacing: 8) {
                    Text(tip.label)
                    if let k = tip.key {
                        Text(k).font(.jakarta(TypeSize.micro, 500)).foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: Metric.Radius.xs).fill(.white.opacity(0.12)))
                    }
                }
                .font(.jakarta(TypeSize.caption, 500))
                .foregroundStyle(Color.hex(0xF5F5F5))
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.inner, style: .circular).fill(Color.hex(0x1E1E1E))
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.inner, style: .circular).stroke(.white.opacity(0.06), lineWidth: 1))
                    .elevation(.popup, dark: t.dark))
                .fixedSize()
                .modifier(TipPlacement(rect: tip.rect, below: below, container: g.size))
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
    }
}

private struct TipPlacement: ViewModifier {
    let rect: CGRect
    let below: Bool
    let container: CGSize
    @State private var size: CGSize = .zero
    func body(content: Content) -> some View {
        let x = max(8, min(rect.midX - size.width / 2, container.width - size.width - 8))
        let y = below ? rect.maxY + 8 : rect.minY - 8 - size.height
        content
            .background(GeometryReader { g in Color.clear.onAppear { size = g.size } })
            .offset(x: x, y: y)
            .opacity(size == .zero ? 0 : 1)
    }
}
