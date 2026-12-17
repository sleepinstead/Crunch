import AppKit
import SwiftUI

/// Every setting by name, with the words people might search for, so the sidebar's search can
/// take you straight to it.
struct SettingsEntry: Identifiable, Hashable {
    let title: String
    let page: SettingsPage
    let symbol: String
    var words = ""
    /// The row it highlights (its label's title).
    var row: String? = nil
    var id: String { "\(page.rawValue)/\(title)" }

    static let all: [SettingsEntry] = [
        .init(title: "Check for Updates", page: .general, symbol: "arrow.down.circle.fill", words: "version new release"),
        .init(title: "Update automatically", page: .general, symbol: "arrow.triangle.2.circlepath", words: "updates download"),
        .init(title: "Show logo", page: .general, symbol: "c.circle.fill", words: "brand mark name"),
        .init(title: "Fade dock while dragging", page: .general, symbol: "dock.rectangle", words: "toolbar hide"),
        .init(title: "Show sidebar on hover", page: .general, symbol: "sidebar.left", words: "edge peek"),
        .init(title: "Welcome tour", page: .general, symbol: "sparkles", words: "help tutorial intro"),
        .init(title: "Contact", page: .general, symbol: "envelope.fill", words: "bug feedback email support help"),
        .init(title: "Licence", page: .general, symbol: "doc.text.fill", words: "license mit legal open source"),
        .init(title: "Acknowledgements", page: .general, symbol: "heart.text.square.fill", words: "credits licenses licences third party notices fonts icons legal"),
        .init(title: "Theme", page: .appearance, symbol: "circle.lefthalf.filled", words: "dark light mode appearance"),
        .init(title: "Accent color", page: .appearance, symbol: "paintpalette.fill", words: "colour highlight tint"),
        .init(title: "Animation speed", page: .appearance, symbol: "hare.fill", words: "motion fast slow"),
        .init(title: "Reduce motion", page: .appearance, symbol: "wind", words: "animation accessibility"),
        .init(title: "Snap while dragging", page: .canvas, symbol: "squareshape.split.2x2.dotted", words: "snapping align guides"),
        .init(title: "Snap to equal spacing", page: .canvas, symbol: "distribute.horizontal.center.fill", words: "snapping gaps distribute"),
        .init(title: "Scroll wheel", page: .canvas, symbol: "computermouse.fill", words: "mouse zoom pan trackpad"),
        .init(title: "New text size", page: .canvas, symbol: "textformat.size", words: "font type"),
        .init(title: "Pattern", page: .canvas, symbol: "circle.grid.3x3.fill", words: "dots grid lines background"),
        .init(title: "Background", page: .canvas, symbol: "paintbrush.fill", words: "colour color canvas"),
        .init(title: "Corners", page: .images, symbol: "app.fill", words: "radius rounded"),
        .init(title: "Shadow", page: .images, symbol: "square.filled.on.square", words: "drop shadow"),
        .init(title: "Size", page: .images, symbol: "arrow.up.left.and.arrow.down.right", words: "new image scale"),
        .init(title: "Spacing", page: .images, symbol: "square.grid.2x2.fill", words: "gap new images"),
        .init(title: "Paste images", page: .images, symbol: "doc.on.clipboard.fill", words: "cursor center clipboard"),
        .init(title: "Keep original web file", page: .images, symbol: "globe", words: "gif download quality link"),
        .init(title: "Empty automatically", page: .library, symbol: "trash.fill", words: "recently deleted bin clean"),
        .init(title: "Export everything", page: .library, symbol: "square.and.arrow.up.fill", words: "backup save crunch file"),
        .init(title: "Import", page: .library, symbol: "square.and.arrow.down.fill", words: "backup restore crunch file"),
    ]

    /// Settings, then shortcuts, whose name or words hold every word typed.
    static func matching(_ query: String) -> [SettingsEntry] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        func hit(_ s: String) -> Bool { let s = s.lowercased(); return terms.allSatisfy { s.contains($0) } }
        let settings = all.filter { hit($0.title + " " + $0.words + " " + $0.page.title) }
        let keys = ShortcutCommand.all.filter { hit($0.title + " " + $0.detail + " shortcut") }.prefix(8)
            .map { SettingsEntry(title: $0.title, page: .shortcuts, symbol: "keyboard") }
        return settings + keys
    }
}

/// The search at the top of the Settings sidebar: the Mac's own search field, as in System Settings.
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = "Search"
    var large = true

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = placeholder
        f.controlSize = large ? .large : .regular
        f.font = .systemFont(ofSize: NSFont.systemFontSize(for: large ? .large : .regular))
        f.sendsSearchStringImmediately = true
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Search settings")
        return f
    }
    func updateNSView(_ f: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }
    func makeCoordinator() -> C { C(self) }

    final class C: NSObject, NSSearchFieldDelegate {
        var parent: SettingsSearchField
        init(_ p: SettingsSearchField) { parent = p }
        func controlTextDidChange(_ n: Notification) { parent.text = (n.object as? NSSearchField)?.stringValue ?? "" }
        func searchFieldDidEndSearching(_ sender: NSSearchField) { parent.text = "" }
    }
}

private struct SettingsHighlightKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The setting the search just took you to, shown with a soft flash.
    var settingsHighlight: String? {
        get { self[SettingsHighlightKey.self] }
        set { self[SettingsHighlightKey.self] = newValue }
    }
}
