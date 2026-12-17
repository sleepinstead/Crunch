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
    /// The licence or acknowledgements, open over Settings.
    @Published var legal: LegalText?
    /// Asking before every shortcut goes back to its default.
    @Published var confirmRestore = false

    /// A search result: its page, its row flashing for a moment.
    func open(_ e: SettingsEntry) {
        go(e.page)
        if e.page == .shortcuts { query = e.title }
        highlight = e.title
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.highlight == e.title { self?.highlight = nil } }
    }
    private(set) var back: [SettingsPage] = []
    private(set) var forward: [SettingsPage] = []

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

