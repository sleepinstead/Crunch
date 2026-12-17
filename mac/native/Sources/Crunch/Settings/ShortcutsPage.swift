import AppKit
import SwiftUI

/// Settings › Shortcuts: every command on the left, the chosen one's shortcuts on the right.
struct ShortcutsPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var nav: SettingsNav
    @Environment(\.tone) private var t
    @State private var selected: String? = ShortcutCommand.all.first?.id

    private var groups: [(name: String, commands: [ShortcutCommand])] {
        let s = model.settings.shortcuts
        let q = nav.query.trimmingCharacters(in: .whitespaces)
        let hits = ShortcutCommand.all.filter { c in
            switch nav.filter {
            case .all: break
            case .customized: if !s.isCustom(c) { return false }
            case .none: if !s.keys(c).isEmpty { return false }
            }
            return q.isEmpty || c.title.localizedCaseInsensitiveContains(q) || c.detail.localizedCaseInsensitiveContains(q)
                || s.keys(c).contains { $0.label.localizedCaseInsensitiveContains(q) }
        }
        return ShortcutCommand.groups.compactMap { g in
            let mine = hits.filter { $0.group == g }
            return mine.isEmpty ? nil : (g, mine)
        }
    }

    var body: some View {
        let groups = groups
        HStack(alignment: .top, spacing: 20) {
            Group {
                if groups.isEmpty {
                    Text(nav.query.isEmpty ? "No shortcuts here." : "No shortcuts match “\(nav.query)”.")
                        .foregroundStyle(t.text3).multilineTextAlignment(.center).padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Crunch's own list: group names, then rows; ↑ and ↓ move through them.
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                                    Text(g.name).font(.jakarta(TypeSize.caption, 600)).foregroundStyle(t.text3)
                                        .padding(.horizontal, 10).padding(.top, i == 0 ? 4 : 14).padding(.bottom, 4)
                                        .accessibilityAddTraits(.isHeader)
                                    ForEach(g.commands) { c in row(c).id(c.id) }
                                }
                            }
                            .padding(8)
                        }
                        .onChange(of: selected) { id in if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } } }
                    }
                }
            }
            .frame(width: 290)
            .background(t.surfaceSunk)
            .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metric.Radius.panel, style: .continuous).strokeBorder(t.border, lineWidth: 1))

            Group {
                if let selected, let c = ShortcutCommand.byId[selected] { ShortcutDetail(command: c).id(selected) } else {
                    Text("Choose a command to change its shortcut.").foregroundStyle(t.text3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(20)
        .buttonStyle(BtnStyle(kind: .secondary, small: true))
        .onChange(of: nav.query) { _ in keepSelection() }
        .onChange(of: nav.filter) { _ in keepSelection() }
    }

    /// Searching selects the first match when the chosen command isn't one.
    private func keepSelection() {
        let ids = groups.flatMap { $0.commands.map(\.id) }
        if selected.map(ids.contains) != true { selected = ids.first }
    }

    private func row(_ c: ShortcutCommand) -> some View {
        let on = selected == c.id
        return Button { selected = c.id } label: {
            HStack {
                Text(c.title).lineLimit(1)
                Spacer(minLength: 8)
                Text(model.settings.shortcuts.label(c.id) ?? "").font(.jakarta(TypeSize.body, 600)).foregroundStyle(on ? t.accentText.opacity(0.85) : t.text3).monospacedDigit()
            }
            .font(.jakarta(TypeSize.body, on ? 600 : 500))
            .foregroundStyle(on ? t.accentText : t.text)
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .continuous).fill(on ? t.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: Metric.Radius.field, group: "shortcut-commands", selectsOnFocus: true, selected: on, ring: false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.title)
        .accessibilityValue(model.settings.shortcuts.label(c.id) ?? "No shortcut")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One command: its shortcuts, each changed by clicking it and pressing the new keys.
private struct ShortcutDetail: View {
    @Environment(\.tone) private var t
    let command: ShortcutCommand
    @EnvironmentObject var model: AppModel
    /// Which of its shortcuts is being recorded (one past the last: a new one).
    @State private var recording: Int?
    @State private var clash: Clash?
    @State private var problem: String?

    private struct Clash { let slot: Int; let key: KeyCombo; let owner: ShortcutCommand }

    private var keys: [KeyCombo] { model.settings.shortcuts.keys(command) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(command.title).font(.jakarta(TypeSize.display, 700)).accessibilityAddTraits(.isHeader)
            Text(command.detail).font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text3).padding(.top, 4).fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(Array(keys.enumerated()), id: \.offset) { i, k in field(i, k) }
                if keys.isEmpty || recording == keys.count { field(keys.count, nil) }
            }
            .padding(.top, 14)

            if let clash {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(clash.key.label) is already used by “\(clash.owner.title)”.").fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Replace", action: replace).keyboardShortcut(.defaultAction)
                        Button("Cancel") { self.clash = nil }.keyboardShortcut(.cancelAction)
                    }
                }
                .padding(.top, 12)
            } else if let problem {
                Text(problem).foregroundStyle(t.danger).font(.jakarta(TypeSize.caption, 500)).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            } else if recording != nil {
                Text("Press the new keys. Esc cancels.").foregroundStyle(t.text3).font(.jakarta(TypeSize.caption, 500)).padding(.top, 10)
            }

            if clash == nil, recording == nil {
                HStack(spacing: 8) {
                    if !keys.isEmpty && keys.count < 4 { Button("Add Another") { start(keys.count) } }
                    if model.settings.shortcuts.isCustom(command) { Button("Restore Default", action: restore) }
                }
                .controlSize(.small)
                .padding(.top, 14)
            }
        }
    }

    private func field(_ i: Int, _ k: KeyCombo?) -> some View {
        ShortcutField(key: k, recording: recording == i, start: { start(i) }, cancel: { recording = nil }, record: { take($0, slot: i) },
                      clear: k == nil ? nil : { save(removing: i) })
    }

    private func start(_ i: Int) {
        clash = nil
        problem = nil
        recording = i
    }

    private func take(_ k: KeyCombo, slot: Int) {
        recording = nil
        problem = nil
        if slot < keys.count, keys[slot] == k { return }
        if let who = k.reservedFor { problem = "\(k.label) is kept for \(who)."; return }
        if let owner = model.settings.shortcuts.owner(of: k) {
            if owner == command { problem = "\(k.label) is already a shortcut for this." } else { clash = Clash(slot: slot, key: k, owner: owner) }
            return
        }
        save(k, slot: slot)
    }

    private func with(_ k: KeyCombo, slot: Int) -> [KeyCombo] {
        var next = keys
        if slot < next.count { next[slot] = k } else { next.append(k) }
        return next
    }

    private func save(_ k: KeyCombo, slot: Int) { model.setShortcuts([(command, with(k, slot: slot))]) }

    private func save(removing i: Int) {
        clash = nil
        problem = nil
        recording = nil
        guard i < keys.count else { return }
        var next = keys
        next.remove(at: i)
        model.setShortcuts([(command, next)])
    }

    private func replace() {
        guard let c = clash else { return }
        clash = nil
        model.setShortcuts([(c.owner, model.settings.shortcuts.keys(c.owner).filter { $0 != c.key }), (command, with(c.key, slot: c.slot))])
    }

    /// Its own shortcuts again; a command that took one of them meanwhile gives it up.
    private func restore() {
        problem = nil
        let s = model.settings.shortcuts
        var changes: [ShortcutCommand: [KeyCombo]] = [:]
        for k in command.defaults { if let o = s.owner(of: k), o != command { changes[o] = (changes[o] ?? s.keys(o)).filter { $0 != k } } }
        model.setShortcuts(changes.map { ($0.key, $0.value) } + [(command, command.defaults)])
    }
}

/// A shortcut: click it, then press the new one.
private struct ShortcutField: View {
    let key: KeyCombo?
    let recording: Bool
    let start: () -> Void
    let cancel: () -> Void
    let record: (KeyCombo) -> Void
    let clear: (() -> Void)?
    @State private var held = ""
    @State private var hover = false
    @Environment(\.tone) private var t

    private var text: String {
        if recording { return held.isEmpty ? "Press keys…" : held }
        return key?.label ?? "Record Shortcut"
    }

    var body: some View {
        Button { if recording { cancel() } else { start() } } label: {
            Text(text)
                .font(.jakarta(TypeSize.emphasis, 600))
                .foregroundStyle(recording || key == nil ? t.text3 : t.text)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .continuous).fill(hover || recording ? t.surfaceHover : t.surfaceSunk))
                .overlay(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .continuous).strokeBorder(t.accent, lineWidth: 2).opacity(recording ? 1 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if let clear, !recording {
                Button(action: clear) { Icon("X", size: 13).foregroundStyle(t.text3).padding(9).contentShape(Rectangle()) }
                    .buttonStyle(Plain(radius: 6))
                    .opacity(hover ? 1 : 0)
                    .tooltip("Remove this shortcut")
                    .accessibilityLabel("Remove \(key?.label ?? "shortcut")")
            }
        }
        .onHover { hover = $0 }
        .accessibilityLabel(key.map { "Shortcut \($0.label)" } ?? "Record shortcut")
        .background(KeyRecorder(on: recording, held: $held, cancel: cancel, record: record))
    }
}

/// While on, takes the window's key presses, before the menu bar and everything else.
private struct KeyRecorder: NSViewRepresentable {
    let on: Bool
    @Binding var held: String
    let cancel: () -> Void
    let record: (KeyCombo) -> Void

    final class Catcher: NSView {
        var held: (String) -> Void = { _ in }
        var cancel: () -> Void = {}
        var record: (KeyCombo) -> Void = { _ in }
        private var monitor: Any?
        private var observer: NSObjectProtocol?

        func listen(_ on: Bool) {
            guard on != (monitor != nil) else { return }
            if !on { stop(); return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] e in
                guard let self, let w = self.window, e.window === w else { return e }
                switch e.type {
                case .flagsChanged:
                    self.held(KeyCombo.Mods(e.modifierFlags).symbols)
                    return nil
                case .keyUp: return nil
                case .keyDown:
                    if e.isARepeat { return nil }
                    if e.keyCode == 53 && KeyCombo.Mods(e.modifierFlags).isEmpty { self.cancel(); return nil }
                    if let k = KeyCombo(event: e) { self.record(k) }
                    return nil
                default:
                    // A click anywhere else stops recording, and still does what it does.
                    if !self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { DispatchQueue.main.async { self.cancel() } }
                    return e
                }
            }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in self?.cancel() }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            monitor = nil
            observer = nil
            held("")
        }

        override func viewWillMove(toWindow w: NSWindow?) { if w == nil, monitor != nil { stop() } }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) }; if let observer { NotificationCenter.default.removeObserver(observer) } }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) {
        v.cancel = cancel
        v.record = record
        v.held = { s in DispatchQueue.main.async { held = s } }
        // After the view is in its window.
        let on = on
        DispatchQueue.main.async { v.listen(on) }
    }
    static func dismantleNSView(_ v: Catcher, coordinator: ()) { v.stop() }
}
