import AppKit
import Combine
import SwiftUI

/// The pages of the Settings window, in the sidebar's order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, canvas, images, shortcuts, library
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The sidebar tile's colour.
    var tile: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .indigo
        case .canvas: return .orange
        case .images: return .blue
        case .shortcuts: return Color(white: 0.45)
        case .library: return .brown
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .canvas: return "scribble.variable"
        case .images: return "photo.on.rectangle"
        case .shortcuts: return "keyboard"
        case .library: return "books.vertical"
        }
    }
}

/// Which page is showing, the pages before and after it, and the Shortcuts page's search.
@MainActor
final class SettingsNav: ObservableObject {
    enum Filter: String, CaseIterable { case all = "All Shortcuts", customized = "Customized", none = "No Shortcut" }

    @Published private(set) var page: SettingsPage
    @Published var query = ""
    @Published var filter = Filter.all
    /// The sidebar's search (every setting), and the row it last took you to.
    @Published var find = ""
    @Published var highlight: String?

    /// A search result: its page, its row flashing for a moment.
    func open(_ e: SettingsEntry) {
        go(e.page)
        if e.page == .shortcuts { query = e.title }
        highlight = e.title
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.highlight == e.title { self?.highlight = nil } }
    }
    private(set) var back: [SettingsPage] = []
    private(set) var forward: [SettingsPage] = []
    /// What the buttons and panels on the pages attach their sheets to.
    weak var window: NSWindow?

    init(page: SettingsPage) { self.page = page }

    func go(_ p: SettingsPage) {
        guard p != page else { return }
        back.append(page)
        forward = []
        page = p
    }
    func goBack() { if let p = back.popLast() { forward.append(page); page = p } }
    func goForward() { if let p = forward.popLast() { back.append(page); page = p } }
}

/// The Settings window: a native window with a sidebar, following the Mac's light or dark mode.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate {
    let window: NSWindow
    let nav: SettingsNav
    private let model: AppModel
    private let onClose: () -> Void
    private var watching: Set<AnyCancellable> = []
    private var search: NSSearchToolbarItem?

    private static let lastPage = "crunch.settingsPage"
    private static let shortcutItems: [NSToolbarItem.Identifier] = [.flexibleSpace, .crunchSearch, .crunchFilter, .crunchMore]

    init(model: AppModel, page: SettingsPage?, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        nav = SettingsNav(page: page ?? UserDefaults.standard.string(forKey: Self.lastPage).flatMap(SettingsPage.init) ?? .general)
        // Close only, as settings windows are.
        window = SettingsNSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 600), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()

        let side = NSHostingController(rootView: SettingsSidebar().environmentObject(nav))
        let main = NSHostingController(rootView: SettingsContent().environmentObject(nav).environmentObject(model))
        side.sizingOptions = []
        main.sizingOptions = []
        let split = NSSplitViewController()
        let sideItem = NSSplitViewItem(sidebarWithViewController: side)
        sideItem.minimumThickness = 196
        sideItem.maximumThickness = 196
        sideItem.canCollapse = false
        split.addSplitViewItem(sideItem)
        let mainItem = NSSplitViewItem(viewController: main)
        mainItem.minimumThickness = 560
        split.addSplitViewItem(mainItem)

        window.contentViewController = split
        window.setContentSize(NSSize(width: 780, height: 600))
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.isExcludedFromWindowsMenu = false
        window.toolbarStyle = .unified
        let bar = NSToolbar(identifier: "CrunchSettings")
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.allowsUserCustomization = false
        window.toolbar = bar
        window.delegate = self
        nav.window = window
        window.center()
        window.setFrameAutosaveName("CrunchSettings")
        window.setContentSize(NSSize(width: 780, height: 600))

        // Back, Forward and the title follow the page; the Shortcuts page adds its own buttons.
        nav.$page.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.pageChanged() }.store(in: &watching)
        pageChanged()
    }

    func show() {
        #if DEBUG
        if TestScript.active {
            window.setFrameOrigin(NSPoint(x: -6000, y: 100))
            window.orderFront(nil)
            return
        }
        #endif
        window.makeKeyAndOrderFront(nil)
    }

    private func pageChanged() {
        let p = nav.page
        window.title = p.title
        UserDefaults.standard.set(p.rawValue, forKey: Self.lastPage)
        // The colour panel belongs to the page that opened it.
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        guard let bar = window.toolbar else { return }
        let has = bar.items.contains { $0.itemIdentifier == .crunchSearch }
        if p == .shortcuts, !has {
            for id in Self.shortcutItems { bar.insertItem(withItemIdentifier: id, at: bar.items.count) }
        } else if p != .shortcuts, has {
            nav.query = ""
            for id in Self.shortcutItems { if let i = bar.items.firstIndex(where: { $0.itemIdentifier == id }) { bar.removeItem(at: i) } }
            search = nil
        }
        bar.items.first { $0.itemIdentifier == .crunchBack }?.isEnabled = !nav.back.isEmpty
        bar.items.first { $0.itemIdentifier == .crunchForward }?.isEnabled = !nav.forward.isEmpty
    }

    func windowWillClose(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        watching = []
        onClose()
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator, .crunchBack, .crunchForward] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) + Self.shortcutItems }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func image(_ name: String, _ label: String) -> NSImage { NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage() }
        switch id {
        case .crunchBack, .crunchForward:
            let isBack = id == .crunchBack
            let i = NSToolbarItem(itemIdentifier: id)
            i.image = image(isBack ? "chevron.left" : "chevron.right", isBack ? "Back" : "Forward")
            i.label = isBack ? "Back" : "Forward"
            i.toolTip = i.label
            i.isBordered = true
            i.isNavigational = true
            i.target = self
            i.action = isBack ? #selector(goBack(_:)) : #selector(goForward(_:))
            // They follow the history (pageChanged), not the responder chain.
            i.autovalidates = false
            i.isEnabled = !(isBack ? nav.back : nav.forward).isEmpty
            return i
        case .crunchSearch:
            let i = NSSearchToolbarItem(itemIdentifier: id)
            i.searchField.delegate = self
            i.searchField.placeholderString = "Search Shortcuts"
            i.preferredWidthForSearchField = 170
            i.resignsFirstResponderWithCancel = true
            search = i
            return i
        case .crunchFilter:
            let i = NSMenuToolbarItem(itemIdentifier: id)
            i.image = image("line.3.horizontal.decrease", "Filter")
            i.label = "Filter"
            i.toolTip = "Filter shortcuts"
            i.showsIndicator = false
            let m = NSMenu()
            for f in SettingsNav.Filter.allCases {
                let mi = NSMenuItem(title: f.rawValue, action: #selector(filterPicked(_:)), keyEquivalent: "")
                mi.target = self
                mi.state = nav.filter == f ? .on : .off
                m.addItem(mi)
            }
            i.menu = m
            return i
        case .crunchMore:
            let i = NSMenuToolbarItem(itemIdentifier: id)
            i.image = image("ellipsis", "More")
            i.label = "More"
            i.toolTip = "More"
            i.showsIndicator = false
            let m = NSMenu()
            let reset = NSMenuItem(title: "Restore All Defaults…", action: #selector(restoreAll(_:)), keyEquivalent: "")
            reset.target = self
            m.addItem(reset)
            i.menu = m
            return i
        default: return nil
        }
    }

    @objc private func goBack(_ sender: Any?) { nav.goBack() }
    @objc private func goForward(_ sender: Any?) { nav.goForward() }

    @objc private func filterPicked(_ item: NSMenuItem) {
        nav.filter = SettingsNav.Filter(rawValue: item.title) ?? .all
        item.menu?.items.forEach { $0.state = $0 === item ? .on : .off }
    }

    func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSSearchField { nav.query = f.stringValue } }
    func searchFieldDidEndSearching(_ sender: NSSearchField) { nav.query = "" }

    @objc private func restoreAll(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Restore all shortcuts to their defaults?"
        alert.informativeText = "Every shortcut you changed goes back to what Crunch came with."
        alert.addButton(withTitle: "Restore Defaults")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            self.model.setShortcuts(ShortcutCommand.all.filter(self.model.settings.shortcuts.isCustom).map { ($0, $0.defaults) })
        }
    }
}

private final class SettingsNSWindow: NSWindow {
    #if DEBUG
    /// Scripted test runs keep the window off-screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { TestScript.active ? frameRect : super.constrainFrameRect(frameRect, to: screen) }
    #endif
}

private extension NSToolbarItem.Identifier {
    static let crunchBack = Self("crunch.back"), crunchForward = Self("crunch.forward"), crunchSearch = Self("crunch.search"), crunchFilter = Self("crunch.filter"), crunchMore = Self("crunch.more")
}

/// The list of pages.
private struct SettingsSidebar: View {
    @EnvironmentObject var nav: SettingsNav
    var body: some View {
        VStack(spacing: 0) {
            SettingsSearchField(text: $nav.find).padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6)
            if nav.find.trimmingCharacters(in: .whitespaces).isEmpty {
                List(selection: Binding(get: { Optional(nav.page) }, set: { if let p = $0 { nav.go(p) } })) {
                    ForEach(SettingsPage.allCases) { p in
                        // As in System Settings: a white symbol on a coloured tile.
                        Label { Text(p.title) } icon: { SettingsIcon(symbol: p.symbol, color: p.tile, size: 20) }
                            .tag(p)
                    }
                }
                .listStyle(.sidebar)
            } else {
                let found = SettingsEntry.matching(nav.find)
                List {
                    ForEach(found) { e in
                        Button { nav.open(e) } label: {
                            HStack(spacing: 7) {
                                SettingsIcon(symbol: e.symbol, color: e.page.tile, size: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.title).lineLimit(1)
                                    Text(e.page.title).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.sidebar)
                .overlay { if found.isEmpty { Text("No Results").foregroundStyle(.secondary) } }
            }
        }
    }
}

private struct SettingsContent: View {
    @EnvironmentObject var nav: SettingsNav
    @EnvironmentObject var model: AppModel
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
        .modifier(AccentTint(hex: model.settings.accent))
    }
}

/// Crunch's accent on the window's switches and buttons, for the Mac's light or dark mode.
struct AccentTint: ViewModifier {
    let hex: String
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.tint(Tone.of(dark: scheme == .dark, accent: hex).accent) }
}
