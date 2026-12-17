import AppKit
import SwiftUI

// Settings' pages, in Crunch's look: rows on cards, a coloured icon on each, Crunch's switches,
// menus and buttons.

/// A row's icon: a white symbol on a coloured tile.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// A row's icon, name and, when it needs one, a line of explanation.
struct SettingsLabel: View {
    let title: String
    var text: String?
    let symbol: String
    let color: Color
    @Environment(\.settingsHighlight) private var highlight
    @Environment(\.tone) private var t

    init(_ title: String, _ text: String? = nil, _ symbol: String, _ color: Color) {
        self.title = title
        self.text = text
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        let lit = highlight != nil && (highlight == title || (highlight == "Check for Updates" && title.hasPrefix("Crunch ")))
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.jakarta(TypeSize.emphasis, 600)).foregroundStyle(t.text)
                if let text { Text(text).font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3) }
            }
        }
        // Found by the search: a soft flash round it.
        .background(RoundedRectangle(cornerRadius: 8).fill(t.accent.opacity(lit ? 0.16 : 0)).padding(-6))
        .animation(.easeOut(duration: 0.35), value: lit)
    }
}

private extension AppModel {
    /// A setting, as a control's value. Changing it saves it.
    func bind<T>(_ path: WritableKeyPath<AppSettings, T>, _ key: String) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { v in self.change([key: v]) { $0[keyPath: path] = v } })
    }
}

/// A row: its label on the left, its control on the right, centred on each other.
private struct SettingsRow<Control: View>: View {
    let label: SettingsLabel
    /// The control says the row's name itself (VoiceOver would hear it twice).
    var named = false
    @ViewBuilder let control: () -> Control
    var body: some View {
        HStack(spacing: 12) {
            label.accessibilityHidden(named)
            Spacer(minLength: 0)
            control().fixedSize()
        }
        .padding(.horizontal, 14).frame(minHeight: 56)
    }
}

private struct Choice<T: Hashable>: View {
    let label: SettingsLabel
    let value: Binding<T>
    let options: [(T, String)]
    var body: some View {
        SettingsRow(label: label, named: true) {
            SettingsMenu(value: value, options: options, label: label.title).accessibilityHint(label.text ?? "")
        }
    }
}

private struct Check: View {
    let label: SettingsLabel
    let value: Binding<Bool>
    var body: some View {
        SettingsRow(label: label, named: true) { Toggle(label.title, isOn: value).labelsHidden().toggleStyle(CrunchSwitch()).accessibilityHint(label.text ?? "") }
    }
}

/// A page: its sections down a scrolling column, with Crunch's buttons.
private struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) { content() }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(BtnStyle(kind: .secondary, small: true))
    }
}

/// A titled group of rows on a card, a full-width hairline between each.
private struct SettingsSection<Content: View>: View {
    var title: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.tone) private var t
    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.jakarta(TypeSize.body, 600)).foregroundStyle(t.text2).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            }
            _VariadicView.Tree(Rows(line: t.border)) { content() }
                .background(RoundedRectangle(cornerRadius: Metric.Radius.panel, style: .continuous).fill(t.surface))
                .overlay(RoundedRectangle(cornerRadius: Metric.Radius.panel, style: .continuous).strokeBorder(t.border, lineWidth: 1))
        }
    }

    private struct Rows: _VariadicView_MultiViewRoot {
        let line: Color
        func body(children: _VariadicView.Children) -> some View {
            VStack(spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.offset) { i, child in
                    if i > 0 { Rectangle().fill(line).frame(height: 1) }
                    child
                }
            }
        }
    }
}

// MARK: General

struct GeneralPage: View {
    @EnvironmentObject var model: AppModel
    @State private var status: String?
    @State private var checking = false
    @State private var legal: LegalText?

    var body: some View {
        SettingsForm {
            SettingsSection("Updates") {
                SettingsRow(label: SettingsLabel("Crunch \(model.updater.current)", checking ? "Checking…" : status ?? "Checks GitHub when Crunch opens.", "arrow.down.circle.fill", .blue)) {
                    Button("Check for Updates", action: check).disabled(checking)
                }
                Check(label: SettingsLabel("Update automatically", "Downloads new versions, then asks to restart.", "arrow.triangle.2.circlepath", .green),
                      value: model.bind(\.autoUpdate, "autoUpdate"))
                    .onChange(of: model.settings.autoUpdate) { on in if on { model.checkForUpdateQuietly() } }
            }
            SettingsSection("Interface") {
                Check(label: SettingsLabel("Show logo", nil, "c.circle.fill", .gray), value: model.bind(\.showName, "showName"))
                Check(label: SettingsLabel("Fade dock while dragging", nil, "dock.rectangle", .indigo), value: model.bind(\.fadeDock, "fadeDock"))
                Choice(label: SettingsLabel("Show sidebar on hover", "From the window’s left edge.", "sidebar.left", .hex(0x2AA5B5)),
                       value: model.bind(\.sidebarEdge, "sidebarEdge"), options: [("off", "Off"), ("narrow", "At the Edge"), ("wide", "Near the Edge")])
            }
            SettingsSection("Help") {
                SettingsRow(label: SettingsLabel("Welcome tour", "Pasting, snapping, groups and canvases.", "sparkles", .orange)) {
                    Button("Show Tour") { model.showMain(); model.panel = nil; model.tour = true }
                }
                SettingsRow(label: SettingsLabel("Contact", "Ask, report a bug or share an idea.", "envelope.fill", .green)) {
                    Button("Contact Crunch") { openContact() }
                }
            }
            SettingsSection("Legal") {
                SettingsRow(label: SettingsLabel("Licence", "Crunch is free and open source, under the MIT License.", "doc.text.fill", .gray)) {
                    Button("Show Licence") { legal = .licence }
                }
                SettingsRow(label: SettingsLabel("Acknowledgements", "Fonts, icons, illustrations and libraries Crunch is built with.", "heart.text.square.fill", .pink)) {
                    Button("Show Acknowledgements") { legal = .notices }
                }
            }
        }
        .sheet(item: $legal) { LegalSheet(text: $0) }
    }

    private func check() {
        checking = true
        status = nil
        model.updater.handle("update_check", args: [:]) { result in
            DispatchQueue.main.async {
                checking = false
                switch result {
                case .success(let v):
                    if let info = v as? [String: Any], let version = info["version"] as? String {
                        // The update card is in Crunch's own window.
                        model.panel = nil
                        model.found(update: version, asked: true)
                        model.showMain()
                    } else { status = "You have the newest version." }
                case .failure(let e): status = e.message
                }
            }
        }
    }
}

// MARK: Appearance

struct AppearancePage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsForm {
            SettingsSection {
                SettingsRow(label: SettingsLabel("Theme", "Auto follows the canvas’s color.", "circle.lefthalf.filled", .indigo)) {
                    ThemePicker(value: model.bind(\.uiTheme, "uiTheme"), accent: model.settings.accent)
                }
                SettingsRow(label: SettingsLabel("Accent color", nil, "paintpalette.fill", .pink)) {
                    AccentPicker()
                }
            }
            SettingsSection("Motion") {
                Choice(label: SettingsLabel("Animation speed", nil, "hare.fill", .orange),
                       value: model.bind(\.motionSpeed, "motionSpeed"), options: [("snappy", "Snappy"), ("normal", "Normal"), ("relaxed", "Relaxed")])
                Choice(label: SettingsLabel("Reduce motion", nil, "wind", .hex(0x3B9FD8)),
                       value: model.bind(\.reduceMotion, "reduceMotion"), options: [("system", "Same as Mac"), ("on", "Always")])
            }
        }
    }
}

/// Auto, Light and Dark, as small pictures of Crunch.
private struct ThemePicker: View {
    @Binding var value: String
    let accent: String
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion
    private static let options = [("auto", "Auto", "circle.lefthalf.filled"), ("light", "Light", "sun.max"), ("dark", "Dark", "moon")]

    /// Auto, Light or Dark, as one segmented control in Crunch's style.
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.options, id: \.0) { id, name, symbol in
                let on = value == id
                Button { withAnimation(motion == 0 ? nil : .easeOut(duration: 0.18)) { value = id } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                        Text(name).font(.jakarta(TypeSize.body, on ? 600 : 500))
                    }
                    .foregroundStyle(on ? t.text : t.text2)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: Metric.Radius.inner, style: .continuous).fill(t.dark ? Color.white.opacity(0.16) : Color.white)
                                .shadow(color: .black.opacity(t.dark ? 0.25 : 0.08), radius: 0.5, y: 0.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Plain(radius: Metric.Radius.inner, group: "theme", selectsOnFocus: true, selected: on))
                .accessibilityLabel("\(name) theme")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Metric.Radius.group, style: .continuous).fill(t.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)))
    }
}

private struct AccentPicker: View {
    @EnvironmentObject var model: AppModel
    private static let presets: [(String, String)] = [("", "Crunch Blue"), ("#8B5CF6", "Purple"), ("#EC4899", "Pink"), ("#EF4444", "Red"), ("#F97316", "Orange"), ("#16A34A", "Green"), ("#78716C", "Graphite")]

    var body: some View {
        let now = model.settings.accent.uppercased()
        HStack(spacing: 8) {
            ForEach(Self.presets, id: \.0) { hex, name in
                let on = now == hex
                Button { model.change(["accent": hex]) { $0.accent = hex } } label: {
                    Circle().fill(Color.hex(hex.isEmpty ? "#2383E2" : hex))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                        .overlay(Circle().fill(.white).frame(width: 5.5, height: 5.5).opacity(on ? 1 : 0))
                        .padding(2)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
            Divider().frame(height: 16).padding(.horizontal, 2)
            CircleWell(label: "Custom accent color", hex: now.isEmpty ? "#2383E2" : now) { hex in
                if hex != model.settings.accent { model.changeLive("accent", hex) { $0.accent = hex } }
            }
        }
    }
}

/// A round colour well: the colour inside a spectrum ring. Opens the system's colour panel.
private struct CircleWell: View {
    let label: String
    let hex: String
    let onChange: (String) -> Void

    var body: some View {
        Well(label: label, hex: hex, onChange: onChange)
            .frame(width: 22, height: 22)
            .help("Choose any color")
    }

    private struct Well: NSViewRepresentable {
        let label: String
        let hex: String
        let onChange: (String) -> Void

        func makeNSView(context: Context) -> RoundWell {
            let w = RoundWell(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
            w.isBordered = false
            w.target = context.coordinator
            w.action = #selector(Coordinator.changed(_:))
            w.setAccessibilityLabel(label)
            return w
        }
        func updateNSView(_ w: RoundWell, context: Context) {
            context.coordinator.onChange = onChange
            if let c = NSColor(cgColor: Colors.cg(hex)), w.color.hexString != c.hexString { w.color = c }
        }
        func makeCoordinator() -> Coordinator { Coordinator() }

        final class Coordinator: NSObject {
            var onChange: (String) -> Void = { _ in }
            @objc func changed(_ w: NSColorWell) { if let hex = w.color.hexString { onChange(hex) } }
        }
    }
}

private final class RoundWell: NSColorWell {
    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }
    override var wantsUpdateLayer: Bool { false }
    override var color: NSColor { didSet { needsDisplay = true } }
    override var focusRingMaskBounds: NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { open() }
    override func accessibilityPerformPress() -> Bool { open(); return true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 49 { open() } else { super.keyDown(with: event) } }
    private func open() {
        activate(true)
        NSColorPanel.shared.showsAlpha = false
        NSColorPanel.shared.orderFront(nil)
    }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds).fill() }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds.insetBy(dx: 1, dy: 1)
        ctx.setLineWidth(2)
        let c = CGPoint(x: r.midX, y: r.midY), steps = 60
        for i in 0..<steps {
            let from = CGFloat(i) / CGFloat(steps) * 2 * .pi
            ctx.setStrokeColor(NSColor(hue: CGFloat(i) / CGFloat(steps), saturation: 0.75, brightness: 0.95, alpha: 1).cgColor)
            ctx.addArc(center: c, radius: r.width / 2 - 1, startAngle: from, endAngle: from + 2 * .pi / CGFloat(steps) + 0.02, clockwise: false)
            ctx.strokePath()
        }
        let inner = r.insetBy(dx: 3.5, dy: 3.5)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: inner)
        ctx.setStrokeColor(NSColor.gray.withAlphaComponent(0.4).cgColor)
        ctx.setLineWidth(0.5)
        ctx.strokeEllipse(in: inner.insetBy(dx: 0.25, dy: 0.25))
    }
}

private extension NSColor {
    var hexString: String? {
        guard let c = usingColorSpace(.sRGB) else { return nil }
        func v(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", v(c.redComponent), v(c.greenComponent), v(c.blueComponent))
    }
}

// MARK: Canvas

struct CanvasPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsForm {
            SettingsSection("Snapping") {
                Check(label: SettingsLabel("Snap while dragging", "Hold ⌘ to move freely.", "squareshape.split.2x2.dotted", .pink), value: model.bind(\.snapping, "snapping"))
                Check(label: SettingsLabel("Snap to equal spacing", nil, "distribute.horizontal.center.fill", .purple),
                      value: Binding(get: { model.settings.snapping && model.settings.snapSpacing }, set: { v in model.change(["snapSpacing": v]) { $0.snapSpacing = v } }))
                .disabled(!model.settings.snapping)
            }
            SettingsSection("Working") {
                Choice(label: SettingsLabel("Scroll wheel", "Pinch always zooms.", "computermouse.fill", .gray),
                       value: model.bind(\.wheel, "wheel"), options: [("pan", "Pans"), ("zoom", "Zooms")])
                Choice(label: SettingsLabel("New text size", nil, "textformat.size", .orange),
                       value: model.bind(\.textSize, "textSize"), options: [("small", "Small"), ("medium", "Medium"), ("large", "Large")])
            }
            SettingsSection("New canvases") {
                Choice(label: SettingsLabel("Pattern", nil, "circle.grid.3x3.fill", .hex(0x2AA5B5)),
                       value: model.bind(\.newPattern, "newPattern"), options: [("dots", "Dots"), ("grid", "Grid"), ("lines", "Lines"), ("plain", "Plain")])
                SettingsRow(label: SettingsLabel("Background", nil, "paintbrush.fill", .green)) {
                    HStack(spacing: 8) {
                        ForEach(boardSwatches, id: \.self) { c in
                            let on = model.settings.newColor.uppercased() == c
                            Button { model.change(["newColor": c]) { $0.newColor = c } } label: {
                                Circle().fill(Color.hex(c)).frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(.gray.opacity(0.5), lineWidth: 0.5))
                                    .overlay(Circle().fill(Colors.isDark(c) ? .white : .black).frame(width: 5.5, height: 5.5).opacity(on ? 1 : 0))
                                    .padding(2).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c == "#FFFFFF" ? "White" : "Black")
                            .accessibilityAddTraits(on ? [.isSelected] : [])
                        }
                        Divider().frame(height: 16).padding(.horizontal, 2)
                        CircleWell(label: "Background", hex: model.settings.newColor) { hex in
                            if hex != model.settings.newColor { model.changeLive("newColor", hex) { $0.newColor = hex } }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Images

struct ImagesPage: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SettingsForm {
            SettingsSection("Look") {
                Choice(label: SettingsLabel("Corners", nil, "app.fill", .orange),
                       value: model.bind(\.imageRadius, "imageRadius"), options: [(0.0, "Square"), (4.0, "Soft"), (10.0, "Round")])
                Check(label: SettingsLabel("Shadow", nil, "square.filled.on.square", .gray), value: model.bind(\.imageShadow, "imageShadow"))
            }
            SettingsSection("New images") {
                Choice(label: SettingsLabel("Size", nil, "arrow.up.left.and.arrow.down.right", .blue),
                       value: model.bind(\.imageSize, "imageSize"), options: [("small", "Small"), ("medium", "Medium"), ("large", "Large")])
                Choice(label: SettingsLabel("Spacing", nil, "square.grid.2x2.fill", .purple),
                       value: model.bind(\.imageGap, "imageGap"), options: [("tight", "Tight"), ("normal", "Normal"), ("loose", "Loose")])
                Choice(label: SettingsLabel("Paste images", nil, "doc.on.clipboard.fill", .indigo),
                       value: model.bind(\.pasteAt, "pasteAt"), options: [("cursor", "At the Cursor"), ("center", "In the Center")])
                Check(label: SettingsLabel("Keep original web file", "Downloads the full file. GIFs stay animated.", "globe", .green), value: model.bind(\.preferOriginal, "preferOriginal"))
            }
        }
    }
}

// MARK: Library

struct LibraryPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var nav: SettingsNav
    @State private var importing = false
    @State private var exporting = false

    var body: some View {
        SettingsForm {
            SettingsSection("Recently deleted") {
                Choice(label: SettingsLabel("Empty automatically", nil, "trash.fill", .red),
                       value: model.bind(\.trashDays, "trashDays"), options: [(0, "Never"), (30, "After 30 Days"), (90, "After 90 Days")])
            }
            SettingsSection("Backup") {
                SettingsRow(label: SettingsLabel("Export everything", "Everything, in one .crunch file.", "square.and.arrow.up.fill", .blue)) {
                    Button("Export…") { exporting = true; model.exportLibrary(on: model.window, done: { exporting = false }) }.disabled(exporting)
                }
                SettingsRow(label: SettingsLabel("Import", "Adds a .crunch file’s canvases next to yours.", "square.and.arrow.down.fill", .green)) {
                    Button("Import…") { model.importBackup(on: model.window, started: { importing = true }, done: { importing = false }) }.disabled(importing)
                }
            }
        }
    }
}

// MARK: Legal

enum LegalText: String, Identifiable {
    case licence, notices
    var id: String { rawValue }
    var title: String { self == .licence ? "Licence" : "Acknowledgements" }
    /// Bundled by build-native.sh; read from the source tree in debug builds.
    var body: String {
        let file = self == .licence ? "LICENSE.txt" : "notices.txt"
        if let url = Bundle.main.resourceURL?.appendingPathComponent(file), let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent(self == .licence ? "../../../../../LICENSE" : "../../../Resources/notices.txt")
        return (try? String(contentsOf: src, encoding: .utf8)) ?? "Not found."
    }
}

private struct LegalSheet: View {
    let text: LegalText
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            Text(text.title).font(.headline).padding(.vertical, 12)
            Divider()
            LegalTextView(string: text.body)
            Divider()
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 600, height: 520)
    }
}

/// Plain selectable text; AppKit, since the acknowledgements run to thousands of lines.
private struct LegalTextView: NSViewRepresentable {
    let string: String
    func makeNSView(context: Context) -> NSScrollView {
        let v = NSTextView.scrollableTextView()
        let t = v.documentView as! NSTextView
        t.isEditable = false
        t.isSelectable = true
        t.drawsBackground = false
        t.textContainerInset = NSSize(width: 16, height: 14)
        t.font = .systemFont(ofSize: 12)
        t.textColor = .labelColor
        t.string = string
        v.drawsBackground = false
        return v
    }
    func updateNSView(_ v: NSScrollView, context: Context) {}
}
