import AppKit
import SwiftUI

// Settings, in Crunch's own window and look: a dialog over the canvas with a sidebar of pages,
// drawn with Crunch's type, colours, switches, menus and buttons, in Crunch's light or dark theme.

extension AppModel {
    /// Open Settings (on a page), or move it to that page.
    func showSettings(_ page: SettingsPage? = nil) {
        if presenting { endPresent() }
        showMain()
        if let page { settingsNav.go(page) }
        menu = nil
        popover = nil
        // A soft spring: quick to arrive, settling without a bounce.
        withAnimation(motion == 0 ? .easeOut(duration: 0.12) : .spring(response: 0.42 * motion, dampingFraction: 0.82)) { settingsOpen = true }
    }

    func closeSettings() {
        FillCenter.shared.close()
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        // A field being typed in saves first.
        window?.makeFirstResponder(nil)
        withAnimation(.easeIn(duration: motion == 0 ? 0.1 : 0.14 * motion)) { settingsOpen = false }
    }
}

struct SettingsDialog: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t

    private var width: CGFloat { min(860, size.width - 64) }
    private var height: CGFloat { min(640, size.height - 64) }

    var body: some View {
        let nav = model.settingsNav
        HStack(spacing: 0) {
            SettingsSidebar().frame(width: 218)
            Rectangle().fill(t.border).frame(width: 1)
            SettingsMain()
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.sheet, style: .continuous).fill(t.surface))
        .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metric.Radius.sheet, style: .continuous).strokeBorder(t.border, lineWidth: 1))
        .elevation(.popup, t, radius: Metric.Radius.sheet)
        // Native pieces (menus, lists, the colour panel) follow Crunch's theme too.
        .environment(\.colorScheme, t.dark ? .dark : .light)
        .tint(t.accent)
        .font(.jakarta(TypeSize.body, 500))
        .foregroundStyle(t.text)
        .environmentObject(nav)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
        .focusScope("settings", onEscape: { model.closeSettings() })
        // The licence and acknowledgements: a panel over Settings, Settings dimmed behind it.
        .overlay { LegalLayer().environmentObject(nav) }
    }
}

/// The licence or acknowledgements over Settings (watching the page state itself, so it opens at once).
private struct LegalLayer: View {
    @EnvironmentObject var nav: SettingsNav
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    var body: some View {
        ZStack {
            if nav.confirmRestore {
                RoundedRectangle(cornerRadius: Metric.Radius.sheet, style: .continuous).fill(Color.black.opacity(0.18))
                    .onTapGesture { nav.confirmRestore = false }
                    .transition(.opacity)
                ConfirmDialog(title: "Restore all shortcuts?", text: "Every shortcut you changed goes back to what Crunch came with.",
                              confirm: "Restore defaults", onConfirm: {
                                  model.setShortcuts(ShortcutCommand.all.filter(model.settings.shortcuts.isCustom).map { ($0, $0.defaults) })
                              }, onClose: { nav.confirmRestore = false })
                    .focusScope("restore", onEscape: { nav.confirmRestore = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if let l = nav.legal {
                RoundedRectangle(cornerRadius: Metric.Radius.sheet, style: .continuous).fill(Color.black.opacity(0.18))
                    .onTapGesture { nav.legal = nil }
                    .transition(.opacity)
                LegalPanel(text: l) { nav.legal = nil }
                    .id(l)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: nav.legal)
        .animation(.easeOut(duration: 0.18), value: nav.confirmRestore)
    }
}

/// The pages, and the search over every setting.
private struct SettingsSidebar: View {
    @EnvironmentObject var nav: SettingsNav
    @Environment(\.tone) private var t
    @State private var searching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings").font(.jakarta(TypeSize.display, 800)).kerning(-0.4).padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Icon("Search", size: 14).foregroundStyle(t.text3)
                DialogField(placeholder: "Search settings", accessibilityName: "Search settings", text: $nav.find, focused: $searching, tone: t,
                            onSubmit: { if let first = SettingsEntry.matching(nav.find).first { nav.open(first) } },
                            onCancel: { nav.find = "" }, autoFocus: false)
                if !nav.find.isEmpty {
                    Button { nav.find = "" } label: { Icon("X", size: 12).foregroundStyle(t.text3).frame(width: 18, height: 18).contentShape(Rectangle()) }
                        .buttonStyle(Plain(radius: 6)).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            // White on the grey sidebar, with an edge, so it reads as a field.
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surface))
            .overlay(RoundedRectangle(cornerRadius: Metric.Radius.field).strokeBorder(searching ? t.accent : t.borderStrong, lineWidth: searching ? 1.5 : 1))
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if nav.find.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(SettingsPage.allCases) { p in
                            Row(on: nav.page == p, action: { nav.go(p) }) {
                                SettingsIcon(symbol: p.symbol, color: p.tile, size: 22)
                                Text(p.title).font(.jakarta(TypeSize.body, nav.page == p ? 600 : 500))
                            }
                        }
                    } else {
                        let found = SettingsEntry.matching(nav.find)
                        if found.isEmpty {
                            Text("No results").font(.jakarta(TypeSize.body, 500)).foregroundStyle(t.text3).padding(10)
                        }
                        ForEach(found) { e in
                            Row(on: false, action: { nav.open(e) }) {
                                SettingsIcon(symbol: e.symbol, color: e.page.tile, size: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.title).lineLimit(1)
                                    Text(e.page.title).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(t.surfaceSunk.opacity(0.6))
    }

    private struct Row<Content: View>: View {
        let on: Bool
        let action: () -> Void
        @ViewBuilder let content: () -> Content
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 10) { content() }
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.field, style: .continuous).fill(on ? t.surfaceHover : hover ? t.surfaceHover.opacity(0.6) : .clear))
                    .contentShape(Rectangle())
            }
            // Arrow keys move through the pages and open them; the highlight shows where the keyboard is,
            // so no focus ring on top of it.
            .buttonStyle(Plain(radius: Metric.Radius.field, group: "settings-pages", selectsOnFocus: true, selected: on, ring: false))
            .onHover { hover = $0 }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// The page: its title with Back and Forward (and the Shortcuts page's search and filter), the
/// page itself, and Done.
private struct SettingsMain: View {
    @EnvironmentObject var nav: SettingsNav
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var searching = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    IconButton(icon: "ChevronLeft", tip: "Back") { nav.goBack() }.disabled(nav.back.isEmpty).opacity(nav.back.isEmpty ? 0.4 : 1)
                    IconButton(icon: "ChevronRight", tip: "Forward") { nav.goForward() }.disabled(nav.forward.isEmpty).opacity(nav.forward.isEmpty ? 0.4 : 1)
                }
                Text(nav.page.title).font(.jakarta(TypeSize.display, 700)).kerning(-0.3).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if nav.page == .shortcuts {
                    HStack(spacing: 6) {
                        Icon("Search", size: 14).foregroundStyle(t.text3)
                        DialogField(placeholder: "Search shortcuts", accessibilityName: "Search shortcuts", text: $nav.query, focused: $searching, tone: t,
                                    onSubmit: {}, onCancel: { nav.query = "" }, autoFocus: false)
                    }
                    .padding(.horizontal, 10).frame(width: 200, height: 30)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.field).strokeBorder(searching ? t.accent : .clear, lineWidth: 1.5))
                    SettingsMenu(value: $nav.filter, options: SettingsNav.Filter.allCases.map { ($0, $0.rawValue) }, label: "Show")
                }
            }
            .padding(.leading, 14).padding(.trailing, 18).frame(height: 64)
            Rectangle().fill(t.border).frame(height: 1)
            SettingsContent()
            Rectangle().fill(t.border).frame(height: 1)
            HStack(spacing: 10) {
                if nav.page == .shortcuts {
                    Button("Restore all defaults…") { restoreAll() }.buttonStyle(BtnStyle(kind: .ghost, small: true))
                }
                Spacer()
                Button("Done") { model.closeSettings() }.buttonStyle(BtnStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18).frame(height: 60)
        }
    }

    private func restoreAll() { nav.confirmRestore = true }
}

private struct SettingsContent: View {
    @EnvironmentObject var nav: SettingsNav
    var body: some View {
        Group {
            switch nav.page {
            case .general: GeneralPage()
            case .appearance: AppearancePage()
            case .canvas: CanvasPage()
            case .images: ImagesPage()
            case .shortcuts: ShortcutsPage()
            case .library: LibraryPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.settingsHighlight, nav.highlight)
    }
}

// MARK: Crunch's controls for the pages

/// A switch in Crunch's colours: the accent when on.
struct CrunchSwitch: ToggleStyle {
    @Environment(\.tone) private var t
    @Environment(\.isEnabled) private var enabled
    @Environment(\.motion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? t.accent : t.borderStrong)
                Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            }
            .frame(width: 38, height: 22)
            .opacity(enabled ? 1 : 0.45)
            .animation(motion == 0 ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: configuration.isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: 11))
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A choice in Crunch's style: the chosen option and a chevron, opening Crunch's menu.
struct SettingsMenu<T: Hashable>: View {
    @Binding var value: T
    let options: [(T, String)]
    let label: String
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var hover = false
    @State private var frame: CGRect = .zero
    var body: some View {
        let current = options.first { $0.0 == value }?.1 ?? ""
        Button {
            let pick = $value
            model.menu = ContextMenuState(point: CGPoint(x: frame.minX, y: frame.maxY + 4), world: .zero, kind: "custom",
                                          custom: options.map { o in MenuEntry(label: o.1, icon: o.0 == value ? "Check" : nil, selected: o.0 == value) { pick.wrappedValue = o.0 } })
        } label: {
            HStack(spacing: 6) {
                Text(current).font(.jakarta(TypeSize.body, 600)).foregroundStyle(t.text).lineLimit(1)
                Icon("ChevronDown", size: 12).foregroundStyle(t.text3)
            }
            .padding(.leading, 11).padding(.trailing, 8).frame(height: 30).fixedSize()
            .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(t.surfaceSunk))
            .insetRing(hover ? t.border : .clear, radius: Metric.Radius.field)
            .contentShape(Rectangle())
        }
        .buttonStyle(Plain(radius: Metric.Radius.field))
        .onHover { hover = $0 }
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("root")) }.onChange(of: g.frame(in: .named("root"))) { frame = $0 } })
        .accessibilityLabel(label)
        .accessibilityValue(current)
    }
}
