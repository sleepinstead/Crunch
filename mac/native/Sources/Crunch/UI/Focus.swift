import AppKit
import SwiftUI

// Keyboard focus for the interface, modelled on Base UI's behaviour:
//
// - A FocusScope is one area that takes the keyboard: a menu, popover, dialog, drawer, or the dock
//   and sidebar together (entered with Tab from the board). The newest open scope gets the keys.
// - Tab / ⇧Tab move through its controls in reading order and wrap. Return or Space activates the
//   focused control; Return with nothing focused runs the scope's default action.
// - Controls in a group (segments, swatches, tabs, layer rows) move with the arrow keys instead
//   (roving focus); a group can select as it moves, like a radio group.
// - Menus move with ↑ ↓, Home and End, and jump by typing the start of an item's name.
// - The focus ring shows only for keyboard focus ("focus-visible"); a click hides it.
// - Escape is the scope's to handle first, then the app's (UI/Keys.swift `escape`).
//
// Controls register themselves: every button styled with BtnStyle, ChipStyle or Plain, and
// any view with `.focusItem(…)`, joins the nearest scope in the environment.

@MainActor
final class FocusScope: ObservableObject {
    enum Arrows { case none, vertical }

    struct Item {
        var frame: CGRect = .zero
        var group: String?
        var selectsOnFocus = false
        /// The group's current choice: where Tab lands in the group.
        var selected = false
        var disabled = false
        var label: String?
        var activate: (() -> Void)?
        var onKey: ((NSEvent) -> Bool)?
        var onFocus: (() -> Void)?
    }

    var name: String
    @Published var focused: String?
    @Published var visible = false
    var arrows: Arrows
    var items: [String: Item] = [:]
    var onEscape: (() -> Void)?
    var defaultAction: (() -> Void)?
    /// The scope's own keys, after its controls' (the tour's ← →).
    var keys: ((NSEvent) -> Bool)?
    /// Menus close when a key they don't use is pressed (the key then does its usual thing).
    var closesOnOtherKeys = false
    /// A group laid out as a grid this many wide: ↑ and ↓ move a row (0: a row or list, every arrow moves one).
    var columns = 0
    /// Brings a control into view when the keyboard moves to it (scrolling drawers).
    var reveal: ((String) -> Void)?
    private var typed = ""
    private var typedAt = Date.distantPast

    init(_ name: String, arrows: Arrows = .none) {
        self.name = name
        self.arrows = arrows
    }

    /// Controls in reading order: top to bottom, then left to right.
    var order: [String] {
        // Enabled, and on screen (hidden panels slide their controls out of the window).
        items.filter { !$0.value.disabled && $0.value.frame.maxX > 0 && $0.value.frame.width > 0 }.sorted { a, b in
            let ay = (a.value.frame.minY / 6).rounded(), by = (b.value.frame.minY / 6).rounded()
            return ay != by ? ay < by : a.value.frame.minX < b.value.frame.minX
        }.map(\.key)
    }

    func focus(_ id: String?, visible v: Bool = true) {
        focused = id
        if v { visible = true }
        guard let id, let it = items[id] else { return }
        it.onFocus?()
        reveal?(id)
    }

    /// Tab stops: a group (tabs, segments, swatches) is one stop, its selected item (Base UI's
    /// roving focus); arrows move inside it.
    private var stops: [String] {
        var seen = Set<String>(), out: [String] = []
        let all = order
        for id in all {
            guard let g = items[id]?.group else { out.append(id); continue }
            guard !seen.contains(g) else { continue }
            seen.insert(g)
            let members = all.filter { items[$0]?.group == g }
            out.append(members.first { $0 == focused } ?? members.first { items[$0]?.selected == true } ?? members[0])
        }
        return out
    }

    func move(_ by: Int, within group: String? = nil) {
        let ids = group.map { g in order.filter { items[$0]?.group == g } } ?? stops
        guard !ids.isEmpty else { return }
        let i = focused.flatMap { ids.firstIndex(of: $0) }
        let next = i.map { (($0 + by) % ids.count + ids.count) % ids.count } ?? (by > 0 ? 0 : ids.count - 1)
        focus(ids[next])
        if group != nil, let it = items[ids[next]], it.selectsOnFocus { it.activate?() }
    }

    /// Handles a key; true when used.
    func handle(_ e: NSEvent) -> Bool {
        let shift = e.modifierFlags.contains(.shift)
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 48:  // Tab
            move(shift ? -1 : 1)
            return true
        case 53:  // Escape
            guard let onEscape else { return false }
            onEscape()
            return true
        case 36, 76:  // Return
            KeyRouter.shared.keyboardActivation = Date()
            if let f = focused, visible || arrows == .vertical, let a = items[f]?.activate, items[f]?.disabled != true { a(); return true }
            if let d = defaultAction { d(); return true }
            return false
        case 49:  // Space
            KeyRouter.shared.keyboardActivation = Date()
            if let f = focused, visible || arrows == .vertical, let a = items[f]?.activate { a(); return true }
            return false
        default: break
        }
        if let keys, keys(e) { return true }
        if cmd { return dismissForOtherKey() }
        if let f = focused, let k = items[f]?.onKey, k(e) { return true }
        let row = max(1, columns)
        let arrowsKeys: [UInt16: Int] = [123: -1, 124: 1, 125: row, 126: -row]
        if let f = focused, let g = items[f]?.group, let d = arrowsKeys[e.keyCode] {
            move(d, within: g)
            return true
        }
        if arrows == .vertical {
            switch e.keyCode {
            case 125: move(1); return true
            case 126: move(-1); return true
            case 115: focus(order.first); return true  // Home
            case 119: focus(order.last); return true  // End
            case 123, 124: return true
            default:
                if let c = e.characters, c.count == 1, c.rangeOfCharacter(from: .alphanumerics) != nil {
                    typeahead(c.lowercased())
                    return true
                }
            }
        }
        return dismissForOtherKey()
    }

    private func dismissForOtherKey() -> Bool {
        if closesOnOtherKeys { onEscape?() }
        return false
    }

    /// Menus: typing the start of an item's name jumps to it.
    private func typeahead(_ c: String) {
        typed = Date().timeIntervalSince(typedAt) < 0.7 ? typed + c : c
        typedAt = Date()
        let ids = order
        let start = focused.flatMap { ids.firstIndex(of: $0) } ?? -1
        let rotated = Array(ids[(start + 1)...] + ids[...max(0, start)])
        if let hit = rotated.first(where: { (items[$0]?.label ?? "").lowercased().hasPrefix(typed) }) { focus(hit) }
    }
}

/// The open scopes, newest last. The newest gets the keys.
@MainActor
final class KeyRouter {
    static let shared = KeyRouter()
    private(set) var stack: [FocusScope] = []
    private var mouseMonitor: Any?
    /// When the keyboard last pressed a control: what that opens starts with focus inside.
    var keyboardActivation = Date.distantPast
    var openedByKeyboard: Bool { Date().timeIntervalSince(keyboardActivation) < 0.5 || NSApp.currentEvent?.type == .keyDown }

    var top: FocusScope? { stack.last }

    func push(_ s: FocusScope) {
        Tips.shared.hide()
        stack.removeAll { $0 === s }
        stack.append(s)
        if mouseMonitor == nil {
            // A click is pointer use: hide focus rings (keyboard focus only).
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                self?.stack.forEach { $0.visible = false }
                return e
            }
        }
    }

    func pop(_ s: FocusScope) {
        s.visible = false
        stack.removeAll { $0 === s }
    }

    func contains(_ s: FocusScope) -> Bool { stack.contains { $0 === s } }
}

// MARK: Environment and modifiers

private struct FocusScopeKey: EnvironmentKey { static let defaultValue: FocusScope? = nil }
extension EnvironmentValues {
    var focusScope: FocusScope? {
        get { self[FocusScopeKey.self] }
        set { self[FocusScopeKey.self] = newValue }
    }
}

extension View {
    /// Makes this view a keyboard focus scope while it's shown (menus, popovers, dialogs, drawers).
    /// `active`: for views that stay in place while hidden (drawers), the scope opens with them.
    func focusScope(_ name: String, active: Bool = true, arrows: FocusScope.Arrows = .none, closesOnOtherKeys: Bool = false,
                    onEscape: (() -> Void)? = nil, defaultAction: (() -> Void)? = nil, initial: String? = nil,
                    keys: ((NSEvent) -> Bool)? = nil, columns: Int = 0) -> some View {
        modifier(ScopeModifier(name: name, active: active, arrows: arrows, closesOnOtherKeys: closesOnOtherKeys,
                               onEscape: onEscape, defaultAction: defaultAction, initial: initial, keys: keys, columns: columns))
    }

    /// Joins an existing scope (the dock and sidebar share the app's).
    func inFocusScope(_ scope: FocusScope) -> some View { environment(\.focusScope, scope) }

    /// Makes this view a keyboard stop in the nearest scope.
    func focusItem(_ id: String? = nil, label: String? = nil, showsTip: Bool = true, tipKey: String? = nil, group: String? = nil, selected: Bool = false, selectsOnFocus: Bool = false, radius: CGFloat = 8,
                   ring: Bool = true, disabled: Bool = false, activate: (() -> Void)? = nil,
                   onKey: ((NSEvent) -> Bool)? = nil, onFocus: (() -> Void)? = nil, focusedNow: Bool = false) -> some View {
        modifier(ItemModifier(id: id, label: label, showsTip: showsTip, tipKey: tipKey, group: group, selected: selected, selectsOnFocus: selectsOnFocus, radius: radius, ring: ring,
                              disabled: disabled, activate: activate, onKey: onKey, onFocus: onFocus, focusedNow: focusedNow))
    }
}

private struct ScopeModifier: ViewModifier {
    let name: String
    let active: Bool
    let arrows: FocusScope.Arrows
    let closesOnOtherKeys: Bool
    let onEscape: (() -> Void)?
    let defaultAction: (() -> Void)?
    let initial: String?
    let keys: ((NSEvent) -> Bool)?
    var columns = 0
    @StateObject private var scope = FocusScope("")

    func body(content: Content) -> some View {
        scope.name = name
        scope.arrows = arrows
        scope.closesOnOtherKeys = closesOnOtherKeys
        scope.onEscape = onEscape
        scope.defaultAction = defaultAction
        scope.keys = keys
        scope.columns = columns
        return ScrollViewReader { proxy in
            content
                .environment(\.focusScope, scope)
                .onAppear {
                    scope.reveal = { id in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                    if active { open() }
                }
                .onChange(of: active) { on in if on { open() } else { KeyRouter.shared.pop(scope) } }
                .onDisappear { KeyRouter.shared.pop(scope) }
        }
    }

    private func open() {
        scope.focused = initial
        scope.visible = false
        KeyRouter.shared.push(scope)
        // Opened from the keyboard (Base UI): focus starts on the first control, visibly.
        if KeyRouter.shared.openedByKeyboard {
            DispatchQueue.main.async {
                if scope.focused == nil { scope.move(1) } else { scope.visible = true }
            }
        }
    }
}

private struct ItemModifier: ViewModifier {
    let id: String?
    let label: String?
    let showsTip: Bool
    let tipKey: String?
    let group: String?
    let selected: Bool
    let selectsOnFocus: Bool
    let radius: CGFloat
    let ring: Bool
    let disabled: Bool
    let activate: (() -> Void)?
    let onKey: ((NSEvent) -> Bool)?
    let onFocus: (() -> Void)?
    /// A text field that has the keyboard: the scope's focus follows it, so Tab moves on from there.
    let focusedNow: Bool
    @Environment(\.focusScope) private var scope
    @Environment(\.isEnabled) private var enabled
    @State private var auto = UUID().uuidString

    func body(content: Content) -> some View {
        let key = id ?? auto
        if let scope {
            // Kept current on every update (the closures change with the view's state).
            var it = scope.items[key] ?? FocusScope.Item()
            it.group = group
            it.selected = selected
            it.selectsOnFocus = selectsOnFocus
            it.disabled = disabled || !enabled
            it.label = label
            it.activate = activate
            it.onKey = onKey
            it.onFocus = onFocus
            scope.items[key] = it
        }
        return content
            .id(key)
            .background(GeometryReader { g in
                // Recorded on every layout, so a control that joins a scope later has its place.
                let _ = scope?.items[key]?.frame = g.frame(in: .named("root"))
                Color.clear
            })
            .overlay { if let scope, ring { FocusRing(scope: scope, id: key, radius: radius, tip: showsTip ? label : nil, tipKey: tipKey) } }
            .onChange(of: focusedNow) { on in if on, scope?.focused != key { scope?.focused = key } }
            .onDisappear {
                scope?.items[key] = nil
                if scope?.focused == key { scope?.focused = nil }
            }
    }
}

/// The keyboard focus ring: 2 pt of accent, 2 pt outside the control (`:focus-visible`).
private struct FocusRing: View {
    @ObservedObject var scope: FocusScope
    let id: String
    let radius: CGFloat
    /// A tooltip to show while focused from the keyboard (as on hover).
    let tip: String?
    let tipKey: String?
    @Environment(\.tone) private var t
    @State private var tipId = UUID()

    var body: some View {
        let on = scope.visible && scope.focused == id
        RoundedRectangle(cornerRadius: radius + 3, style: .circular)
            .strokeBorder(t.accent, lineWidth: 2)
            .padding(-3)
            .opacity(on ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: on) { focused in
                guard let tip else { return }
                if focused, let r = scope.items[id]?.frame { Tips.shared.enter(tipId, label: tip, key: tipKey, rect: r) } else { Tips.shared.leave(tipId) }
            }
    }
}

/// Reads whether a control is the scope's current item (menus highlight it rather than ringing it).
struct FocusReader<Content: View>: View {
    let id: String
    @ViewBuilder let content: (_ focused: Bool, _ visible: Bool) -> Content
    @Environment(\.focusScope) private var scope
    var body: some View {
        if let scope { Observed(scope: scope, id: id, content: content) } else { content(false, false) }
    }
    private struct Observed: View {
        @ObservedObject var scope: FocusScope
        let id: String
        let content: (Bool, Bool) -> Content
        var body: some View { content(scope.focused == id, scope.visible) }
    }
}

/// Whether keyboard focus is on any of some controls (`:focus-within`): hover-only actions stay
/// visible while the keyboard is on them.
struct FocusWithin<Content: View>: View {
    let ids: [String]
    @ViewBuilder let content: (_ within: Bool) -> Content
    @Environment(\.focusScope) private var scope
    var body: some View {
        if let scope { Observed(scope: scope, ids: ids, content: content) } else { content(false) }
    }
    private struct Observed: View {
        @ObservedObject var scope: FocusScope
        let ids: [String]
        let content: (Bool) -> Content
        var body: some View { content(scope.visible && scope.focused.map(ids.contains) == true) }
    }
}

// MARK: Buttons that join the scope

/// Plain buttons (icon buttons, rows, swatches) that take keyboard focus.
struct Plain: PrimitiveButtonStyle {
    var radius: CGFloat = 8
    /// Shrinks a little while pressed (the sidebar toggle).
    var pressScale: CGFloat = 1
    var group: String?
    var selectsOnFocus = false
    var selected = false
    /// Shown as a tooltip when the keyboard focuses it (icon buttons).
    var label: String?
    var tipKey: String?
    var ring = true
    var focusId: String?
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(PlainLook(pressScale: pressScale))
            .focusItem(focusId, label: label, tipKey: tipKey, group: group, selected: selected, selectsOnFocus: selectsOnFocus, radius: radius, ring: ring, activate: configuration.trigger)
    }
}

private struct PlainLook: ButtonStyle {
    let pressScale: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? pressScale : 1)
    }
}
