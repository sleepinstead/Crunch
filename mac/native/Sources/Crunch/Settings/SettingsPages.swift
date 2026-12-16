import AppKit
import SwiftUI

// The Settings window's pages: native controls, with a coloured icon on every row.

/// A row's icon: a white symbol on a coloured tile.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22
    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(color.gradient)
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

    init(_ title: String, _ text: String? = nil, _ symbol: String, _ color: Color) {
        self.title = title
        self.text = text
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        let lit = highlight != nil && (highlight == title || (highlight == "Check for Updates" && title.hasPrefix("Crunch ")))
        HStack(spacing: 9) {
            SettingsIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let text { Text(text).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        // Found by the search: a soft flash round it.
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(lit ? 0.18 : 0)).padding(-4))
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
    }
}

private struct Choice<T: Hashable>: View {
    let label: SettingsLabel
    let value: Binding<T>
    let options: [(T, String)]
    var body: some View {
        SettingsRow(label: label, named: true) {
            Picker(label.title, selection: value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
                .labelsHidden().pickerStyle(.menu).accessibilityHint(label.text ?? "")
        }
    }
}

private struct Check: View {
    let label: SettingsLabel
    let value: Binding<Bool>
    var body: some View {
        SettingsRow(label: label, named: true) { Toggle(label.title, isOn: value).labelsHidden().toggleStyle(.switch).accessibilityHint(label.text ?? "") }
    }
}

private struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { Form(content: content).formStyle(.grouped) }
}

// MARK: General

struct GeneralPage: View {
    @EnvironmentObject var model: AppModel
    @State private var status: String?
    @State private var checking = false
    @State private var legal: LegalText?

    var body: some View {
        SettingsForm {
            Section("Updates") {
                SettingsRow(label: SettingsLabel("Crunch \(model.updater.current)", checking ? "Checking…" : status ?? "Checks GitHub when Crunch opens.", "arrow.down.circle.fill", .blue)) {
                    Button("Check for Updates", action: check).disabled(checking)
                }
                Check(label: SettingsLabel("Update automatically", "Downloads new versions, then asks to restart.", "arrow.triangle.2.circlepath", .green),
                      value: model.bind(\.autoUpdate, "autoUpdate"))
                    .onChange(of: model.settings.autoUpdate) { on in if on { model.checkForUpdateQuietly() } }
            }
            Section("Interface") {
                Check(label: SettingsLabel("Show logo", nil, "c.circle.fill", .gray), value: model.bind(\.showName, "showName"))
                Check(label: SettingsLabel("Fade dock while dragging", nil, "dock.rectangle", .indigo), value: model.bind(\.fadeDock, "fadeDock"))
                Choice(label: SettingsLabel("Show sidebar on hover", "From the window’s left edge.", "sidebar.left", .hex(0x2AA5B5)),
                       value: model.bind(\.sidebarEdge, "sidebarEdge"), options: [("off", "Off"), ("narrow", "At the Edge"), ("wide", "Near the Edge")])
            }
            Section("Help") {
                SettingsRow(label: SettingsLabel("Welcome tour", "Pasting, snapping, groups and canvases.", "sparkles", .orange)) {
                    Button("Show Tour") { model.showMain(); model.panel = nil; model.tour = true }
                }
                SettingsRow(label: SettingsLabel("Contact", "Ask, report a bug or share an idea.", "envelope.fill", .green)) {
                    Button("Contact Crunch") { openContact() }
                }
            }
            Section("Legal") {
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
            Section {
                HStack(alignment: .top) {
                    SettingsLabel("Theme", "Auto follows the canvas’s color.", "circle.lefthalf.filled", .indigo)
                    Spacer(minLength: 16)
                    ThemePicker(value: model.bind(\.uiTheme, "uiTheme"), accent: model.settings.accent)
                }
                .padding(.vertical, 4)
                SettingsRow(label: SettingsLabel("Accent color", nil, "paintpalette.fill", .pink)) {
                    AccentPicker()
                }
            }
            Section("Motion") {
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
    private static let options = [("auto", "Auto"), ("light", "Light"), ("dark", "Dark")]

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Self.options, id: \.0) { id, name in
                let on = value == id
                Button { value = id } label: {
                    VStack(spacing: 7) {
                        picture(id)
                            .frame(width: 76, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
                            .padding(4)
                            .overlay(Ring(on: on, hex: accent))
                        Text(name).font(.system(size: 11, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }

    @ViewBuilder private func picture(_ id: String) -> some View {
        switch id {
        case "light": MiniCrunch(dark: false, accent: accent)
        case "dark": MiniCrunch(dark: true, accent: accent)
        default:
            MiniCrunch(dark: false, accent: accent)
                .overlay(MiniCrunch(dark: true, accent: accent).mask(Rectangle().padding(.leading, 38)))
        }
    }

    private struct Ring: View {
        let on: Bool
        let hex: String
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            RoundedRectangle(cornerRadius: 10.5, style: .continuous).strokeBorder(Tone.of(dark: scheme == .dark, accent: hex).accent, lineWidth: 3).opacity(on ? 1 : 0)
        }
    }
}

/// Crunch's window in miniature: dotted canvas, sidebar, dock and a selected image.
private struct MiniCrunch: View {
    let dark: Bool
    let accent: String

    var body: some View {
        let t = Tone.of(dark: dark, accent: accent)
        Canvas { g, size in
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r) }
            g.fill(box(0, 0, size.width, size.height), with: .color(dark ? .hex(0x191919) : .hex(0xF4F4F3)))
            for x in stride(from: 4, through: size.width, by: 6) {
                for y in stride(from: 4, through: size.height, by: 6) {
                    g.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 0.9, height: 0.9)), with: .color(dark ? .white.opacity(0.16) : .black.opacity(0.16)))
                }
            }
            // Sidebar
            g.fill(box(4, 4, 22, 42, 4), with: .color(t.surface))
            g.stroke(box(4, 4, 22, 42, 4), with: .color(t.border), lineWidth: 0.5)
            for (i, c) in [Color.hex(0xFF5F57), .hex(0xFEBC2E), .hex(0x28C840)].enumerated() {
                g.fill(Path(ellipseIn: CGRect(x: 7 + CGFloat(i) * 4, y: 7.5, width: 2.6, height: 2.6)), with: .color(c))
            }
            g.fill(box(6.5, 14, 17, 6, 2), with: .color(t.accent.opacity(dark ? 0.35 : 0.2)))
            for (i, w) in [11.0, 8.0, 12.0].enumerated() { g.fill(box(8.5, 16 + CGFloat(i) * 7, w, 2, 1), with: .color(t.text.opacity(i == 0 ? 0.6 : 0.22))) }
            // Two images, one selected
            g.fill(box(34, 8, 14, 18, 1), with: .color(.hex(0xE8603C)))
            g.fill(Path(ellipseIn: CGRect(x: 37, y: 12, width: 8, height: 8)), with: .color(.hex(0x1B1A17)))
            g.fill(box(53, 8, 15, 18, 1), with: .color(.hex(0xF2C9C0)))
            g.fill(Path { p in p.move(to: CGPoint(x: 60.5, y: 12)); p.addLine(to: CGPoint(x: 66, y: 24)); p.addLine(to: CGPoint(x: 55, y: 24)); p.closeSubpath() }, with: .color(.hex(0xF2B233)))
            g.stroke(box(53, 8, 15, 18), with: .color(t.accent), lineWidth: 1)
            for p in [CGPoint(x: 53, y: 8), CGPoint(x: 68, y: 8), CGPoint(x: 53, y: 26), CGPoint(x: 68, y: 26)] {
                g.fill(box(p.x - 1.3, p.y - 1.3, 2.6, 2.6), with: .color(.white))
                g.stroke(box(p.x - 1.3, p.y - 1.3, 2.6, 2.6), with: .color(t.accent), lineWidth: 0.6)
            }
            // Dock
            g.fill(box(36, 37, 31, 8, 3), with: .color(t.surface))
            g.stroke(box(36, 37, 31, 8, 3), with: .color(t.border), lineWidth: 0.5)
            g.fill(box(38, 39, 10, 4, 1.5), with: .color(t.text.opacity(0.18)))
            for i in 0..<3 { g.fill(Path(ellipseIn: CGRect(x: 51.5 + CGFloat(i) * 5, y: 40, width: 2, height: 2)), with: .color(t.text.opacity(0.4))) }
        }
        .accessibilityHidden(true)
    }
}

/// Crunch blue, a few ready colours, and any other from the system's colour panel.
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
            Section("Snapping") {
                Check(label: SettingsLabel("Snap while dragging", "Hold ⌘ to move freely.", "squareshape.split.2x2.dotted", .pink), value: model.bind(\.snapping, "snapping"))
                Check(label: SettingsLabel("Snap to equal spacing", nil, "distribute.horizontal.center.fill", .purple),
                      value: Binding(get: { model.settings.snapping && model.settings.snapSpacing }, set: { v in model.change(["snapSpacing": v]) { $0.snapSpacing = v } }))
                .disabled(!model.settings.snapping)
            }
            Section("Working") {
                Choice(label: SettingsLabel("Scroll wheel", "Pinch always zooms.", "computermouse.fill", .gray),
                       value: model.bind(\.wheel, "wheel"), options: [("pan", "Pans"), ("zoom", "Zooms")])
                Choice(label: SettingsLabel("New text size", nil, "textformat.size", .orange),
                       value: model.bind(\.textSize, "textSize"), options: [("small", "Small"), ("medium", "Medium"), ("large", "Large")])
            }
            Section("New canvases") {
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
            Section("Look") {
                Choice(label: SettingsLabel("Corners", nil, "app.fill", .orange),
                       value: model.bind(\.imageRadius, "imageRadius"), options: [(0.0, "Square"), (4.0, "Soft"), (10.0, "Round")])
                Check(label: SettingsLabel("Shadow", nil, "square.filled.on.square", .gray), value: model.bind(\.imageShadow, "imageShadow"))
            }
            Section("New images") {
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
            Section("Recently deleted") {
                Choice(label: SettingsLabel("Empty automatically", nil, "trash.fill", .red),
                       value: model.bind(\.trashDays, "trashDays"), options: [(0, "Never"), (30, "After 30 Days"), (90, "After 90 Days")])
            }
            Section("Backup") {
                SettingsRow(label: SettingsLabel("Export everything", "Everything, in one .crunch file.", "square.and.arrow.up.fill", .blue)) {
                    Button("Export…") { exporting = true; model.exportLibrary(on: nav.window, done: { exporting = false }) }.disabled(exporting)
                }
                SettingsRow(label: SettingsLabel("Import", "Adds a .crunch file’s canvases next to yours.", "square.and.arrow.down.fill", .green)) {
                    Button("Import…") { model.importBackup(on: nav.window, started: { importing = true }, done: { importing = false }) }.disabled(importing)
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
