import SwiftUI

// Crunch's own controls, in its design (no stock macOS controls). Every one takes keyboard focus
// and has a VoiceOver role (UI/Focus.swift); behaviour follows Base UI's components.

/// One disabled look for every control.
enum Disabled { static let opacity = 0.4 }

// MARK: 3D key

enum KeyLook { case light, dark, auto }

/// A pressable keycap: a face sitting on an edge. Hover lifts it a point; pressing sinks it onto
/// its edge (fast down, springy release).
struct KeyButtonStyle: PrimitiveButtonStyle {
    var look: KeyLook = .light
    var depth: CGFloat = 3
    var height: CGFloat = 32
    var padX: CGFloat = 12
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(KeyFace(look: look, depth: depth, height: height, padX: padX, radius: radius))
            .focusItem(radius: radius, activate: configuration.trigger)
    }
}

private struct KeyFace: ButtonStyle {
    let look: KeyLook, depth: CGFloat, height: CGFloat, padX: CGFloat, radius: CGFloat
    var fontSize: CGFloat = TypeSize.body
    @Environment(\.tone) private var tone
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, look: look, depth: depth, height: height, padX: padX, radius: radius, fontSize: fontSize, tone: tone, enabled: enabled)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let look: KeyLook, depth: CGFloat, height: CGFloat, padX: CGFloat, radius: CGFloat
        let fontSize: CGFloat
        let tone: Tone
        let enabled: Bool
        @State private var hover = false

        var body: some View {
            let darkKey = look == .dark || (look == .auto && !tone.dark)
            let face = darkKey ? [Color.hex(0x3B3B39), .hex(0x262624)] : (look == .auto && tone.dark ? [.hex(0xFFFFFF), .hex(0xE9E9E6)] : [.hex(0xFFFFFF), .hex(0xF3F3F1)])
            let ink: Color = darkKey ? .white : .hex(0x191919)
            let light: Color = darkKey ? .white.opacity(0.16) : (look == .auto && tone.dark ? .white : .white.opacity(0.95))
            let ring: Color = darkKey ? .black.opacity(0.35) : (look == .auto && tone.dark ? .white.opacity(0.08) : .hex(0x0F0F0F, 0.1))
            let edge: Color = darkKey ? .hex(0x141413) : (look == .auto && tone.dark ? .hex(0xA3A39E) : .hex(0xD4D4D0))
            let drop: Color = darkKey ? .hex(0x0F0F0F, 0.45) : (look == .auto && tone.dark ? .black.opacity(0.7) : .hex(0x0F0F0F, 0.26))
            let pressed = configuration.isPressed && enabled
            let raised = hover && !pressed && enabled
            // Unavailable (a download running): the key sits pressed in, flat, until it can be used again.
            let sunk = pressed || !enabled
            let edgeH: CGFloat = sunk ? 0 : depth + (raised ? 1 : 0)
            let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
            configuration.label
                .font(.jakarta(fontSize, 500))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(ink.opacity(enabled ? 1 : 0.45))
                .padding(.horizontal, padX)
                .frame(height: height)
                .background(
                    // The website's key (key3d.css), layer for layer:
                    //   0 d*3 d*6 -d*2.5 drop  · a soft shadow, pulled in by its negative spread
                    //   0 d 0 edge             · the edge under the face
                    //   0 0 0 1px ring         · a hairline just outside the face
                    //   inset 0 1px 0 light    · a highlight along the top
                    // Hover raises the face 1 pt (edge and shadow grow); pressed sinks it onto its edge.
                    ZStack {
                        let lift: CGFloat = raised ? 4 : 3
                        let spread = depth * 2.5
                        Group {
                            if sunk {
                                shape.inset(by: 3).fill(drop).blur(radius: 3).offset(y: 2)
                            } else {
                                shape.inset(by: spread).fill(drop).blur(radius: depth * lift).offset(y: depth * lift)
                            }
                        }
                        .allowsHitTesting(false)
                        shape.fill(edge).offset(y: edgeH)
                        shape.inset(by: -1).fill(ring)
                        shape.fill(LinearGradient(colors: face, startPoint: .top, endPoint: .bottom))
                        shape.stroke(light, lineWidth: 1).mask(VStack(spacing: 0) { Rectangle().frame(height: 1.5); Spacer() }).padding(0.5)
                    }
                )
                .offset(y: sunk ? depth : (raised ? -1 : 0))
                .animation(sunk ? Ease.keyPress : Ease.keyRelease, value: sunk)
                .animation(Ease.keyRelease, value: raised)
                .onHover { hover = $0 }
                .contentShape(shape)
        }
    }
}

// MARK: Buttons

/// primary: dark fill. secondary: raised surface. danger: red fill. ghost: text only (Skip,
/// Cancel-like). ghostDanger: red text only (Empty). outline: a hairline ring (Previous).
enum BtnKind { case primary, secondary, danger, ghost, ghostDanger, outline }

/// The one button: every text button in the app.
struct BtnStyle: PrimitiveButtonStyle {
    var kind: BtnKind = .secondary
    var small = false
    /// The tour's larger buttons.
    var large = false
    /// A fixed keyboard-focus id, for views that react to it (FocusWithin).
    var focusId: String?

    @Environment(\.tone) private var t

    func makeBody(configuration: Configuration) -> some View {
        Group {
            // Primary and secondary are the website's keys (key3d.css): dark and light.
            if kind == .primary || kind == .secondary {
                let look: KeyLook = kind == .primary ? .auto : (t.dark ? .auto : .light)
                Button(configuration).buttonStyle(KeyFace(look: look, depth: small ? 2 : 3,
                                                          height: large ? Metric.large : small ? Metric.small : Metric.control,
                                                          padX: large ? 14 : small ? 10 : 12, radius: large ? Metric.Radius.group : Metric.Radius.field,
                                                          fontSize: small ? TypeSize.caption : TypeSize.body))
            } else {
                Button(configuration).buttonStyle(BtnLook(kind: kind, small: small, large: large))
            }
        }
        .focusItem(focusId, radius: large ? 10 : 8, activate: configuration.trigger)
    }
}

private struct BtnLook: ButtonStyle {
    let kind: BtnKind, small: Bool, large: Bool
    @Environment(\.tone) private var t
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, kind: kind, small: small, large: large, t: t, enabled: enabled)
    }
    private struct StyleBody: View {
        let configuration: Configuration
        let kind: BtnKind, small: Bool, large: Bool, t: Tone, enabled: Bool
        @State private var hover = false
        var body: some View {
            let r: CGFloat = large ? Metric.Radius.group : Metric.Radius.field
            let shape = RoundedRectangle(cornerRadius: r, style: .circular)
            let on = hover && enabled
            let label = configuration.label
                .lineLimit(1)
                .fixedSize()
                .font(.jakarta(large ? 14 : small ? 12 : 13, large ? 600 : 500))
                .padding(.horizontal, large ? 14 : small ? 10 : 12)
                .frame(height: large ? Metric.large : small ? Metric.small : Metric.control)
            Group {
                switch kind {
                case .primary:
                    label.foregroundStyle(t.primaryText).background(shape.fill(t.primary)).opacity(on ? 0.88 : 1)
                case .danger:
                    label.foregroundStyle(.white).background(shape.fill(t.danger)).opacity(on ? 0.9 : 1)
                case .secondary:
                    label.foregroundStyle(t.text).background(shape.fill(on ? t.surfaceHover : t.surface).raisedShadow(t, radius: r))
                case .ghost:
                    label.foregroundStyle(on ? t.text : t.text2).background(shape.fill(on ? t.surfaceHover : .clear))
                case .ghostDanger:
                    label.foregroundStyle(t.danger).background(shape.fill(on ? t.surfaceHover : .clear))
                case .outline:
                    label.foregroundStyle(t.text).background(shape.fill(on ? t.surfaceHover : .clear)).insetRing(t.borderStrong, radius: r)
                }
            }
            .opacity(enabled ? 1 : Disabled.opacity)
            .scaleEffect(configuration.isPressed && enabled ? 0.98 : 1)
            .contentShape(shape)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

/// Every icon-sized control (icon buttons, the dock's Background and Zoom): no surface of its own,
/// a fill on hover or while on.
struct ChipStyle: PrimitiveButtonStyle {
    var on = false
    /// Its name (a tooltip when focused from the keyboard).
    var label: String?
    var tipKey: String?
    /// Destructive (Delete): red on hover.
    var danger = false
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(ChipLook(on: on, danger: danger))
            .focusItem(label: label, tipKey: tipKey, radius: Metric.Radius.icon, activate: configuration.trigger)
    }
}

private struct ChipLook: ButtonStyle {
    let on: Bool, danger: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, danger: danger) }
    private struct Face: View {
        let configuration: Configuration
        let on: Bool, danger: Bool
        @Environment(\.tone) private var t
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            let lit = (hover && enabled) || on
            configuration.label
                // Red only under the pointer; an open panel's button stays grey.
                .foregroundStyle(danger && hover && enabled ? t.danger : lit ? t.text : t.text2)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.icon, style: .circular).fill(danger && hover && enabled ? t.danger.opacity(0.1) : lit ? t.surfaceHover : .clear))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : Disabled.opacity)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

/// An icon button (30 × 30 by default).
struct IconButton: View {
    let icon: String
    var on = false
    var size: CGFloat = Metric.icon
    var iconSize: CGFloat = 16
    var tip: String?
    var tipKey: String?
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: iconSize).frame(width: size, height: size)
        }
        .buttonStyle(ChipStyle(on: on, label: tip, tipKey: tipKey, danger: danger))
        .tooltip(tip, key: tipKey)
        .accessibilityLabel(tip ?? icon)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Segmented

struct SegOption<ID: Hashable>: Identifiable {
    let id: ID
    let label: String
    var icon: String?
}

struct Segmented<ID: Hashable>: View {
    let options: [SegOption<ID>]
    let selection: ID
    var compact = false
    let onSelect: (ID) -> Void
    @Environment(\.tone) private var t
    @Environment(\.controlLabel) private var name
    /// The options move with the arrow keys and select as they go (a radio group).
    @State private var group = UUID().uuidString

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { o in
                SegButton(option: o, on: o.id == selection, compact: compact, group: group) { onSelect(o.id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name ?? "")
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.group, style: .circular).fill(t.surfaceSunk))
        .insetRing(t.border, radius: Metric.Radius.group)
        .frame(minWidth: compact ? 150 : nil)
    }

    private struct SegButton: View {
        let option: SegOption<ID>
        let on: Bool
        let compact: Bool
        let group: String
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: { if !on { action() } }) {
                HStack(spacing: 6) {
                    if let i = option.icon { Icon(i, size: 14) }
                    Text(option.label).lineLimit(1)
                }
                .font(.jakarta(compact ? 12 : 13, 500))
                .foregroundStyle(on || hover ? t.text : t.text2)
                .padding(.horizontal, compact ? 8 : 0)
                .frame(maxWidth: .infinity)
                .frame(height: compact ? Metric.compact : Metric.small)
                .background(Group {
                    if on { RoundedRectangle(cornerRadius: Metric.Radius.inner, style: .circular).fill(t.surface).raisedShadow(t, radius: Metric.Radius.inner) }
                })
                .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: 7, group: group, selectsOnFocus: true, selected: on, label: option.label))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: on)
            .accessibilityLabel(option.label)
            .accessibilityAddTraits(on ? [.isSelected] : [])
        }
    }
}

// MARK: Switch

struct Switch: View {
    let on: Bool
    let action: (Bool) -> Void
    @Environment(\.controlLabel) private var name
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion

    var body: some View {
        Button { action(!on) } label: {
            ZStack(alignment: .leading) {
                Capsule().fill(on ? t.accent : t.borderStrong)
                Circle().fill(.white).frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    .offset(x: on ? 16 : 2)
            }
            .frame(width: 34, height: 20)
            .animation(Ease.standard(0.15, motion: motion), value: on)
        }
        .buttonStyle(Plain(radius: 10))
        .accessibilityRepresentation { Toggle(name ?? "", isOn: Binding(get: { on }, set: { action($0) })) }
    }
}

// MARK: Slider

struct StepSlider: View {
    let index: Int
    let count: Int
    let onChange: (Int) -> Void
    var onDoubleClick: (() -> Void)?
    @Environment(\.tone) private var t
    @Environment(\.controlLabel) private var name
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 16
            let x = count > 1 ? CGFloat(index) / CGFloat(count - 1) * w : 0
            ZStack(alignment: .leading) {
                Capsule().fill(t.borderStrong).frame(height: 4).padding(.horizontal, 0)
                Capsule().fill(t.text).frame(width: x + 8, height: 4)
                Circle().fill(.white).frame(width: 16, height: 16)
                    .overlay(Circle().stroke(.black.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                    .scaleEffect(dragging ? 1.1 : 1)
                    .offset(x: x)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    dragging = true
                    let i = Int(((v.location.x - 8) / max(1, w) * CGFloat(count - 1)).rounded())
                    let c = min(count - 1, max(0, i))
                    if c != index { onChange(c) }
                }
                .onEnded { _ in dragging = false })
            .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick?() })
        }
        .frame(height: 20)
        // ← → (or ↓ ↑) step, Home and End go to the ends, Return resets.
        .focusItem(radius: 10, activate: onDoubleClick, onKey: { e in
            switch e.keyCode {
            case 123, 125: if index > 0 { onChange(index - 1) }
            case 124, 126: if index < count - 1 { onChange(index + 1) }
            case 115: onChange(0)
            case 119: onChange(count - 1)
            default: return false
            }
            return true
        })
        .accessibilityRepresentation {
            Slider(value: Binding(get: { Double(index) }, set: { onChange(Int($0.rounded())) }), in: 0...Double(max(1, count - 1)), step: 1) { Text(name ?? "") }
        }
    }
}

// MARK: Text input

struct FieldStyle: ViewModifier {
    var focused: Bool
    var height: CGFloat = 32
    /// The accent ring and halo while typing; off where a plain border reads better.
    var accent = true
    @Environment(\.tone) private var t
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.jakarta(TypeSize.body, 400))
            .foregroundStyle(t.text)
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .circular).fill(t.surfaceSunk))
            .insetRing(focused && accent ? t.accent : t.border, radius: Metric.Radius.field)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .circular).stroke(focused && accent ? t.accentSoft : .clear, lineWidth: 6).padding(-1.5))
    }
}

// MARK: Kbd

struct Kbd: View {
    let text: String
    var plain = false  // inside menus: no box
    @Environment(\.tone) private var t
    var body: some View {
        Text(text)
            .font(.jakarta(TypeSize.micro, 500))
            .foregroundStyle(plain ? t.text3 : t.text2)
            .padding(.horizontal, plain ? 0 : 5)
            .padding(.vertical, plain ? 0 : 1)
            .background(Group { if !plain { RoundedRectangle(cornerRadius: Metric.Radius.xs).fill(t.surfaceSunk) } })
            .overlay(Group { if !plain { RoundedRectangle(cornerRadius: Metric.Radius.xs).strokeBorder(t.border, lineWidth: 1) } })
            .fixedSize()
    }
}

// MARK: Menu

struct MenuEntry: Identifiable {
    let id = UUID()
    var label = ""
    var icon: String?
    var shortcut: String?
    var disabled = false
    var danger = false
    var separator = false
    /// The current choice (a select's value): highlighted when the menu opens.
    var selected = false
    /// The label's own font (a font picker shows each family in its face) and a note after it.
    var labelFont: Font? = nil
    var detail: String? = nil
    var action: () -> Void = {}
    static var sep: MenuEntry { MenuEntry(separator: true) }
}

struct MenuList: View {
    let entries: [MenuEntry]
    let onClose: () -> Void
    var minWidth: CGFloat = 220
    @Environment(\.tone) private var t

    // Base UI Menu: ↑ ↓ move the highlight (and the pointer moves it too), Home / End, typing
    // jumps to an item, Return or Space chooses, Escape or any other key closes.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Rows are keyed by position: the entries are rebuilt on every update.
            ForEach(Array(cleaned.enumerated()), id: \.offset) { i, e in
                if e.separator {
                    Rectangle().fill(t.border).frame(height: 1).padding(.vertical, 5).padding(.horizontal, -5)
                        .accessibilityHidden(true)
                } else {
                    MenuRow(key: "row-\(i)", entry: e) { onClose(); e.action() }
                }
            }
        }
        .padding(5)
        .frame(minWidth: minWidth, alignment: .leading)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: Metric.Radius.popover, style: .circular).fill(t.surface).popShadow(t, radius: Metric.Radius.popover))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu")
        .focusScope("menu", arrows: .vertical, closesOnOtherKeys: true, onEscape: onClose,
                    initial: cleaned.firstIndex(where: \.selected).map { "row-\($0)" })
    }

    /// No leading, trailing or doubled separators.
    private var cleaned: [MenuEntry] {
        var out: [MenuEntry] = []
        for e in entries {
            if e.separator && (out.isEmpty || out.last?.separator == true) { continue }
            out.append(e)
        }
        while out.last?.separator == true { out.removeLast() }
        return out
    }

    private struct MenuRow: View {
        let key: String
        let entry: MenuEntry
        let action: () -> Void
        @Environment(\.tone) private var t
        @Environment(\.focusScope) private var scope
        var body: some View {
            FocusReader(id: key) { highlighted, _ in row(highlighted) }
        }
        private func row(_ highlighted: Bool) -> some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    Group { if let i = entry.icon { Icon(i, size: 15) } else { Color.clear } }
                        .frame(width: 16, height: 16)
                        .foregroundStyle(entry.danger ? t.danger : t.text2)
                    Text(entry.label).font(entry.labelFont ?? .jakarta(TypeSize.body, 500)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 260, alignment: .leading)
                    Spacer(minLength: 8)
                    if let d = entry.detail { Text(d).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3) }
                    if let s = entry.shortcut { Kbd(text: s, plain: true) }
                }
                .font(.jakarta(TypeSize.body, 500))
                .foregroundStyle(entry.danger ? t.danger : t.text)
                .padding(.horizontal, 8)
                .frame(height: Metric.control)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .circular).fill(highlighted && !entry.disabled ? t.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusItem(key, label: entry.label, ring: false, disabled: entry.disabled, activate: action)
            .disabled(entry.disabled)
            .opacity(entry.disabled ? Disabled.opacity : 1)
            .onHover { inside in
                // The pointer moves the same highlight the keyboard does.
                if inside { scope?.focus(key, visible: false) } else if scope?.focused == key { scope?.focused = nil }
            }
            .accessibilityLabel(entry.label)
            .accessibilityHint(entry.shortcut ?? "")
            .accessibilityAddTraits(entry.selected ? .isSelected : [])
        }
    }
}

// MARK: Dialog

struct DialogBox<Content: View>: View {
    var width: CGFloat = Metric.dialog
    @ViewBuilder let content: () -> Content
    @Environment(\.tone) private var t
    var body: some View {
        content()
            .padding(20)
            .frame(width: width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.panel, style: .circular).fill(t.surface).popShadow(t, radius: Metric.Radius.panel))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
    }
}

struct DialogTitle: View {
    let text: String
    @Environment(\.tone) private var t
    var body: some View { Text(text).font(.jakarta(TypeSize.title, 600)).kerning(-0.15).foregroundStyle(t.text).accessibilityAddTraits(.isHeader) }
}

struct DialogText: View {
    let text: String
    @Environment(\.tone) private var t
    var body: some View { Text(text).font(.jakarta(TypeSize.body, 400)).foregroundStyle(t.text2).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
}

// MARK: Settings rows

struct SetCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.tone) private var t
    var body: some View {
        VStack(spacing: 0) { content() }
            .insetRing(t.border, radius: Metric.Radius.popover)
    }
}

struct SetRow<Control: View>: View {
    let title: String
    var text: String?
    var stack = false
    var first = false
    /// Title and text stay on one line each (cut short, in full as a tooltip): rows are compact
    /// and never change height.
    var oneLine = true
    @ViewBuilder let control: () -> Control
    @Environment(\.tone) private var t

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(t.border).frame(height: 1) }
            Group {
                if stack {
                    VStack(alignment: .leading, spacing: 8) { copy; control().environment(\.controlLabel, title) }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                } else {
                    HStack(spacing: 12) { copy; Spacer(minLength: 0); control().environment(\.controlLabel, title).fixedSize() }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text).lineLimit(oneLine ? 1 : nil).accessibilityHidden(true)
            if let text {
                if oneLine {
                    Text(text).font(.jakarta(TypeSize.caption, 400)).foregroundStyle(t.text3).lineLimit(1).truncationMode(.tail).tooltip(text)
                } else {
                    Text(text).font(.jakarta(TypeSize.caption, 400)).foregroundStyle(t.text3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct SectionLabel: View {
    let text: String
    @Environment(\.tone) private var t
    var body: some View {
        Text(text).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 4).padding(.top, 14).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The name of the setting a control belongs to (from SetRow), for VoiceOver.
private struct ControlLabelKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var controlLabel: String? {
        get { self[ControlLabelKey.self] }
        set { self[ControlLabelKey.self] = newValue }
    }
}
