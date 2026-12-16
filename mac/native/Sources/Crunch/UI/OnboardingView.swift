import AppKit
import SwiftUI

// The welcome tour: full screen, drawn as a Crunch canvas on ruled paper. Six chapters, each a
// small demo you do yourself: press ⌘V and images land, watch a drag snap, press ⌘G to group,
// restyle a canvas. Laid out on a 1440 × 900 board and scaled to the window.

private enum Ink {
    static let ground = Color.hex(0xF7F7F6)
    static let rule = Color.hex(0xE3E3DF)
    static let text = Color.hex(0x191919)
    static let body = Color.hex(0x4A4A47)
    static let muted = Color.hex(0x767672)
    static let faint = Color.hex(0xA3A3A0)
    static let blue = Color.hex(0x2383E2)
    static let guide = Color.hex(0xE5487F)
    static let note = Color.hex(0xFDE68A)
    static let noteInk = Color.hex(0x4A3F10)
}

/// The example pictures, from the app's resources (or the source folder in a debug build).
enum Samples {
    static let images: [NSImage] = (1...5).map { n in
        let name = "onboarding/c\(n).jpg"
        if let url = Bundle.main.resourceURL?.appendingPathComponent(name), let img = NSImage(contentsOf: url) { return img }
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Resources/\(name)")
        return NSImage(contentsOf: src) ?? NSImage()
    }
    static func image(_ i: Int) -> Image { Image(nsImage: images[i % images.count]) }
}

struct OnboardingView: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.motion) private var motion
    @State private var step = 0
    @State private var shown = false
    @State private var leaving = false
    // The demos' state.
    @State private var pasted = false
    @State private var grouped = false
    @State private var bg = 0
    @State private var pattern = 0
    @State private var held: Set<String> = []
    @State private var pressing = false
    @State private var monitor: Any?

    static let doneKey = "crunch.onboarded"
    private static let names = ["Welcome", "Paste", "Arrange", "Organise", "Look", "Begin"]
    private static let W: CGFloat = 1440, H: CGFloat = 900

    var body: some View {
        let k = min(size.width / Self.W, size.height / Self.H)
        ZStack {
            Ink.ground
            RuledPaper()
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: Self.W, height: Self.H)
                copy
                stage.offset(x: 600, y: 130).id(step).transition(.opacity.combined(with: .offset(x: 18)))
                Button(action: close) { HStack(spacing: 8) { Text("Skip tour"); KeyHint(text: "esc", onDark: false) }.fixedSize() }
                    .buttonStyle(QuietButton()).offset(x: Self.W - 150, y: 16)
            }
            .frame(width: Self.W, height: Self.H)
            .scaleEffect(k)
            .frame(width: size.width, height: size.height)
            .clipped()
            VStack { Spacer(); footer.scaleEffect(k, anchor: .bottom) }
            // The window's own buttons, where the rest of Crunch has them.
            TrafficLights().padding(.leading, 23).padding(.top, 18).frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.tone, .light)
        .opacity(shown && !leaving ? 1 : 0)
        .chrome()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Welcome tour")
        .focusScope("tour", onEscape: close, defaultAction: next, keys: { e in
            switch e.keyCode {
            case 124: next()
            case 123: go(step - 1)
            default: return !e.modifierFlags.contains(.command)
            }
            return true
        })
        .onAppear {
            withAnimation(motion == 0 ? nil : .easeOut(duration: 0.35)) { shown = true }
            watchKeys()
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }

    // MARK: Words

    private var copy: some View {
        let (title, text) = Self.words[step]
        return VStack(alignment: .leading, spacing: 22) {
            Text(title).font(.jakarta(50, 800)).kerning(-2).lineSpacing(-4).foregroundStyle(Ink.text)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(text).font(.jakarta(17, 400)).lineSpacing(17 * 0.6 - 4).foregroundStyle(Ink.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 430, alignment: .leading)
        .id(step)
        .transition(.opacity)
        .offset(x: 96, y: 200)
    }

    private static let words: [(String, String)] = [
        ("Your references, on one endless canvas.", "Crunch is where you collect images and arrange them until the idea is clear. Everything stays on this Mac, in a folder you own."),
        ("Paste anything.", "Copy an image, an image link or a whole web page, then press ⌘V. You can also drop files anywhere. Crunch keeps the original file, so GIFs keep moving and nothing breaks if the site goes away."),
        ("Drag, and it snaps.", "Edges, centres and even gaps light up as you move, and the spacing shows in points. Hold ⌘ while dragging to move freely."),
        ("Group what belongs together.", "Select a few images and press ⌘G. Name the group, then lock, hide or rename anything from Layers in the sidebar. Press N for a sticky note."),
        ("Give each canvas its own mood.", "Pick a background and a pattern for every canvas. Select images to see their palette, present full screen, or export a PNG or PDF."),
        ("That's everything.", "Make a canvas and paste your first image. Press ? at any time to see every shortcut."),
    ]

    // MARK: Stages (760 × 600)

    @ViewBuilder private var stage: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 760, height: 600)
            switch step {
            case 0: welcome
            case 1: paste
            case 2: Snapping(frozen: motion == 0)
            case 3: organise
            case 4: look
            default: begin
            }
        }
        .frame(width: 760, height: 600, alignment: .topLeading)
    }

    private var welcome: some View {
        ZStack(alignment: .topLeading) {
            Pic(i: 0, s: 250).offset(x: 40, y: 40)
            Pic(i: 1, s: 210).offset(x: 310, y: 20)
            Pic(i: 2, s: 190).offset(x: 540, y: 60)
            Pic(i: 3, s: 230).offset(x: 120, y: 320)
            Pic(i: 4, s: 250).offset(x: 380, y: 260)
            Selection(w: 250, h: 250).offset(x: 380, y: 260)
            Tag(text: "Blue hour").offset(x: 380, y: 232)
            Note(text: "Keep the warm pinks for the hero").rotationEffect(.degrees(2)).offset(x: 560, y: 420)
        }
    }

    private var paste: some View {
        ZStack(alignment: .topLeading) {
            if !pasted {
                VStack(spacing: 22) {
                    Button(action: pressPaste) {
                        HStack(spacing: 12) {
                            Key(label: "⌘", big: true, down: held.contains("cmd") || pressing)
                            Key(label: "V", big: true, down: held.contains("v") || pressing)
                        }
                    }
                    .buttonStyle(KeysButton())
                    .accessibilityLabel("Paste three example images")
                    Text("Press ⌘V on your keyboard, or click the keys").font(.jakarta(14, 500)).foregroundStyle(Ink.muted)
                }
                .frame(width: 760, height: 600)
                FileIcon(frozen: motion == 0).offset(x: 600, y: 470)
            } else {
                ForEach(0..<3, id: \.self) { n in
                    Pic(i: n, s: 200).offset(x: 70 + CGFloat(n) * 220, y: 110)
                        .transition(.asymmetric(insertion: .offset(y: -14).combined(with: .opacity).combined(with: .scale(scale: 0.96)), removal: .opacity))
                }
                Selection(w: 640, h: 200).offset(x: 70, y: 110)
                HStack(spacing: 12) {
                    Text("3 images added").font(.jakarta(13, 500)).foregroundStyle(Ink.text)
                    Button("Undo") { withAnimation(.easeOut(duration: 0.2)) { pasted = false } }.buttonStyle(SmallButton())
                }
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white).shadow(color: .black.opacity(0.10), radius: 7, y: 4))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.black.opacity(0.06)))
                .offset(x: 560, y: 530)
            }
        }
    }

    private var organise: some View {
        ZStack(alignment: .topLeading) {
            LayersPanel(grouped: grouped).offset(x: 0, y: 30)
            ZStack(alignment: .topLeading) {
                Pic(i: 0, s: 150).offset(x: 40, y: 130)
                Pic(i: 1, s: 150).offset(x: 206, y: 130)
                Pic(i: 4, s: 150).offset(x: 372, y: 130)
                if grouped {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Ink.blue, lineWidth: 1.5).frame(width: 502, height: 170).offset(x: 30, y: 120)
                    Tag(text: "Lighting").offset(x: 30, y: 92)
                } else {
                    ForEach(0..<3, id: \.self) { n in Selection(w: 150, h: 150).offset(x: 40 + CGFloat(n) * 166, y: 130) }
                }
                Note(text: "Warmer greens on the left?").rotationEffect(.degrees(-1.5)).offset(x: 300, y: 350)
                VStack(alignment: .leading, spacing: 10) {
                    Button(action: pressGroup) {
                        HStack(spacing: 8) {
                            Key(label: "⌘", big: false, down: held.contains("cmd") || pressing)
                            Key(label: "G", big: false, down: held.contains("g") || pressing)
                        }
                    }
                    .buttonStyle(KeysButton())
                    .accessibilityLabel(grouped ? "Ungroup the images" : "Group the three images")
                    Text(grouped ? "Grouped. Press ⌘G again to ungroup." : "Three images are selected. Press ⌘G.")
                        .font(.jakarta(13, 500)).foregroundStyle(Ink.muted)
                }
                .offset(x: 40, y: 360)
            }
            .offset(x: 230)
        }
        .animation(motion == 0 ? nil : .easeOut(duration: 0.25), value: grouped)
    }

    private static let backgrounds: [(UInt32, String)] = [(0xFFFFFF, "White"), (0xF3EEE6, "Paper"), (0xE9EEF8, "Mist"), (0x1E1E1D, "Ink"), (0xF6D9DF, "Blush")]

    private var look: some View {
        let colour = Self.backgrounds[bg].0
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Color.hex(colour)
                PatternFill(kind: pattern, dark: colour == 0x1E1E1D)
                Pic(i: 3, s: 190).offset(x: 40, y: 40)
                Pic(i: 0, s: 190).offset(x: 250, y: 40)
                Pic(i: 2, s: 150).offset(x: 460, y: 70)
                Note(text: "Moodboard v2").offset(x: 470, y: 250)
            }
            .frame(width: 760, height: 410)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
            .animation(.easeOut(duration: 0.3), value: bg)
            HStack {
                HStack(spacing: 10) {
                    Text("Background").font(.jakarta(13, 600)).foregroundStyle(Ink.muted)
                    ForEach(Self.backgrounds.indices, id: \.self) { n in
                        Button { bg = n } label: {
                            RoundedRectangle(cornerRadius: 8).fill(Color.hex(Self.backgrounds[n].0)).frame(width: 28, height: 28)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(n == bg ? Ink.blue : Color.black.opacity(0.15), lineWidth: n == bg ? 2 : 1))
                        }
                        .buttonStyle(Plain(radius: 8)).accessibilityLabel("\(Self.backgrounds[n].1) background")
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    Text("Pattern").font(.jakarta(13, 600)).foregroundStyle(Ink.muted)
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { n in
                            Button { pattern = n } label: {
                                PatternIcon(kind: n).frame(width: 36, height: 28)
                                    .foregroundStyle(n == pattern ? Ink.text : Ink.muted)
                                    .background(RoundedRectangle(cornerRadius: 7).fill(n == pattern ? Color.white : .clear).shadow(color: .black.opacity(n == pattern ? 0.12 : 0), radius: 1, y: 1))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(Plain(radius: 7)).accessibilityLabel(["Dots", "Grid", "Lines", "Plain"][n])
                        }
                    }
                    .padding(3).background(RoundedRectangle(cornerRadius: 10).fill(Color.hex(0xEDEDEB)))
                }
            }
            .frame(width: 760).offset(y: 440)
            HStack {
                HStack(spacing: 6) {
                    Text("Palette").font(.jakarta(13, 600)).foregroundStyle(Ink.muted).padding(.trailing, 4)
                    ForEach([0xF2A6B8, 0x2F6FBF, 0xF4C542, 0x3F8F5A, 0x191919, 0xE8603C] as [UInt32], id: \.self) { c in
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.hex(c)).frame(width: 22, height: 22)
                    }
                }
                Spacer()
                HStack(spacing: 18) {
                    HStack(spacing: 5) {
                        Text("Present").font(.jakarta(13, 600)).foregroundStyle(Ink.body).padding(.trailing, 3)
                        Key(label: "⇧", big: false, small: true); Key(label: "⌘", big: false, small: true); Key(label: "P", big: false, small: true)
                    }
                    Text("Export PNG or PDF").font(.jakarta(13, 600)).foregroundStyle(Ink.body)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
                }
            }
            .frame(width: 760).offset(y: 500)
        }
    }

    private var begin: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3), spacing: 22) {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white)
                .overlay(Image(systemName: "plus").font(.system(size: 40, weight: .light)).foregroundStyle(Ink.faint))
                .aspectRatio(1, contentMode: .fit)
            ForEach(0..<5, id: \.self) { n in
                Samples.image(n).resizable().aspectRatio(1, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
            }
        }
        .frame(width: 760).offset(y: 40)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .center, spacing: 48) {
            HStack(spacing: 6) {
                ForEach(0..<6, id: \.self) { n in
                    Button { go(n) } label: { Chapter(n: n, name: Self.names[n], state: n < step ? .done : n == step ? .current : .ahead) }
                        .buttonStyle(Plain(radius: 6)).accessibilityLabel("Chapter \(n + 1), \(Self.names[n])")
                }
            }
            HStack(spacing: 8) {
                Button { go(step - 1) } label: { HStack(spacing: 10) { Text("Back"); KeyHint(text: "←", onDark: false) }.fixedSize() }.buttonStyle(TourButton(primary: false))
                    .opacity(step > 0 ? 1 : 0).allowsHitTesting(step > 0).accessibilityHidden(step == 0)
                Button(action: next) {
                    HStack(spacing: 10) { Text(["Show me around", "Next", "Next", "Next", "Next", "New canvas"][step]); KeyHint(text: "↩", onDark: true) }.frame(width: 176)
                }
                    .buttonStyle(TourButton(primary: true))
            }
            .frame(width: 340, alignment: .trailing)
        }
        .padding(.leading, 96).padding(.trailing, 80)
        .frame(width: Self.W, height: 112)
        .background(Ink.ground.overlay(alignment: .top) { Rectangle().fill(Color.hex(0xECECEA)).frame(height: 1) })
    }

    // MARK: Actions

    private func next() { step == 5 ? finish() : go(step + 1) }

    private func go(_ n: Int) {
        guard n >= 0, n <= 5, n != step else { return }
        withAnimation(motion == 0 ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.35)) { step = n }
    }

    private func pressPaste() {
        guard !pressing else { return }
        pressing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            pressing = false
            withAnimation(motion == 0 ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.45)) { pasted = true }
        }
    }

    private func pressGroup() {
        guard !pressing else { return }
        pressing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { pressing = false; grouped.toggle() }
    }

    /// The real keyboard drives the keys on screen while the tour is up.
    private func watchKeys() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { e in
            guard model.tour else { return e }
            switch e.type {
            case .flagsChanged:
                if e.modifierFlags.contains(.command) { held.insert("cmd") } else { held.remove("cmd") }
                return e
            case .keyDown:
                let c = e.charactersIgnoringModifiers?.lowercased() ?? ""
                guard e.modifierFlags.contains(.command), c == "v" || c == "g" else { return e }
                held.insert(c)
                if !e.isARepeat {
                    if c == "v", step == 1, !pasted { DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.45)) { pasted = true } } }
                    if c == "g", step == 3 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { grouped.toggle() } }
                }
                return nil
            case .keyUp:
                held.remove(e.charactersIgnoringModifiers?.lowercased() ?? "")
                return e
            default: return e
            }
        }
    }

    private func finish() {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.newBoard() }
    }

    private func close() {
        guard !leaving else { return }
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        withAnimation(.easeIn(duration: 0.2)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { model.tour = false }
    }
}

// MARK: Pieces

/// Ruled paper: a hairline every 32 points, the tour's ground.
private struct RuledPaper: View {
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = 32
            var p = Path()
            while y < size.height { p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)); y += 32 }
            ctx.fill(p, with: .color(Ink.rule))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Pic: View {
    let i: Int, s: CGFloat
    var body: some View {
        Samples.image(i).resizable().aspectRatio(contentMode: .fill).frame(width: s, height: s)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.08), radius: 8, y: 6)
            .accessibilityHidden(true)
    }
}

private struct Selection: View {
    let w: CGFloat, h: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().strokeBorder(Ink.blue, lineWidth: 1.5).frame(width: w, height: h)
            ForEach([CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)], id: \.x.hashValue.description) { p in
                RoundedRectangle(cornerRadius: 2).fill(.white).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Ink.blue, lineWidth: 1.5))
                    .frame(width: 8, height: 8).offset(x: p.x - 4, y: p.y - 4)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct Tag: View {
    let text: String
    var body: some View {
        Text(text).font(.jakarta(11.5, 600)).foregroundStyle(.white).padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Ink.blue))
    }
}

private struct Note: View {
    let text: String
    var body: some View {
        Text(text).font(.jakarta(13, 600)).foregroundStyle(Ink.noteInk).lineSpacing(13 * 0.35 - 3)
            .frame(width: 150, alignment: .leading).padding(14)
            .background(Ink.note.shadow(color: Color.hex(0x503C00, 0.18), radius: 4, y: 2))
    }
}

/// A Mac key, drawn as on Apple's keyboards: a soft white top, a darker lip, and a press that
/// sinks it and shrinks its shadow.
private struct Key: View {
    let label: String
    let big: Bool
    var small = false
    var down = false
    var body: some View {
        let side: CGFloat = big ? 104 : small ? 22 : 40
        let r: CGFloat = big ? 16 : small ? 5 : 9
        let lip: CGFloat = big ? 4 : small ? 1 : 2
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        Text(label).font(.system(size: big ? 38 : small ? 12 : 16, weight: .medium)).foregroundStyle(Color.hex(0x2A2A28))
            .frame(width: side, height: side)
            .background(shape.fill(LinearGradient(colors: down ? [.hex(0xF4F4F2), .hex(0xECECEA)] : [.white, .hex(0xF2F2F0)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(Color.black.opacity(down ? 0.14 : 0.10), lineWidth: 1))
            .overlay(shape.stroke(Color.white, lineWidth: 1).padding(1).mask(shape.padding(1).offset(y: 1)).opacity(down ? 0 : 0.9))
            .background(shape.fill(Color.hex(0xCACAC6)).offset(y: down ? 0 : lip))
            .shadow(color: .black.opacity(down ? 0.06 : 0.12), radius: down ? 1 : big ? 9 : 3, y: down ? 1 : big ? 6 : 2)
            .offset(y: down ? lip : 0)
            .animation(down ? .easeOut(duration: 0.05) : .interpolatingSpring(stiffness: 600, damping: 16), value: down)
            .accessibilityHidden(true)
    }
}

/// Clicking the keys presses them a little on hover, fully while held.
private struct KeysButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.offset(y: configuration.isPressed ? 2 : 0)
            .animation(configuration.isPressed ? .easeOut(duration: 0.05) : .interpolatingSpring(stiffness: 600, damping: 16), value: configuration.isPressed)
    }
}

private struct FileIcon: View {
    let frozen: Bool
    var body: some View {
        TimelineView(.animation(paused: frozen)) { tl in
            let t = frozen ? 0 : tl.date.timeIntervalSinceReferenceDate
            let a = sin(t * 2 * .pi / 3.6)
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 34, height: 42).shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                Text("poster.png").font(.jakarta(11, 500)).foregroundStyle(Ink.muted)
            }
            .offset(x: -4 + 4 * a, y: -3 + 3 * a)
        }
        .accessibilityHidden(true)
    }
}

/// An image glides into line between two others; the guides and gaps light up once it lands.
private struct Snapping: View {
    let frozen: Bool
    var body: some View {
        TimelineView(.animation(paused: frozen)) { tl in
            let p = frozen ? 0.6 : tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4
            let travel = max(0, min(1, (p - 0.08) / 0.37))
            let e = 1 - pow(1 - travel, 3)
            let show = p < 0.4 ? 0 : p < 0.48 ? (p - 0.4) / 0.08 : p < 0.88 ? 1 : max(0, 1 - (p - 0.88) / 0.12)
            ZStack(alignment: .topLeading) {
                Pic(i: 1, s: 200).offset(x: 60, y: 170)
                Pic(i: 3, s: 200).offset(x: 490, y: 170)
                ZStack(alignment: .topLeading) {
                    Pic(i: 2, s: 170)
                    Selection(w: 170, h: 170)
                    Image(systemName: "cursorarrow").font(.system(size: 20)).foregroundStyle(Ink.text).offset(x: 120, y: 130)
                }
                .offset(x: 290 + 46 * (1 - e), y: 170 - 58 * (1 - e))
                Group {
                    Rectangle().fill(Ink.guide).frame(width: 670, height: 1).offset(x: 40, y: 170)
                    Rectangle().fill(Ink.guide).frame(width: 30, height: 1).offset(x: 260, y: 255)
                    Rectangle().fill(Ink.guide).frame(width: 30, height: 1).offset(x: 460, y: 255)
                    Measure(text: "30").offset(x: 263, y: 230)
                    Measure(text: "30").offset(x: 463, y: 230)
                }
                .opacity(show)
            }
        }
    }
}

private struct Measure: View {
    let text: String
    var body: some View {
        Text(text).font(.jakarta(11, 700, tabular: true)).foregroundStyle(.white).padding(.horizontal, 5).frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(Ink.guide))
    }
}

private struct LayersPanel: View {
    let grouped: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Layers").font(.jakarta(12, 600)).foregroundStyle(Ink.muted).padding(.bottom, 8)
            if grouped {
                row(icon: "number", name: "Lighting", count: "3", on: true)
                ForEach(0..<3, id: \.self) { _ in row(thumb: true, name: "Image", indent: true) }
            } else {
                ForEach(0..<3, id: \.self) { _ in row(thumb: true, name: "Image", on: true) }
            }
            row(icon: "note.text", name: "Note")
        }
        .padding(.horizontal, 10).padding(.vertical, 14)
        .frame(width: 200, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white).shadow(color: .black.opacity(0.05), radius: 3, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.black.opacity(0.06)))
    }

    private func row(icon: String? = nil, thumb: Bool = false, name: String, count: String = "", on: Bool = false, indent: Bool = false) -> some View {
        HStack(spacing: 8) {
            if thumb { RoundedRectangle(cornerRadius: 3).fill(Color.hex(0xD8D2C8)).frame(width: 16, height: 16) }
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 16, height: 16).background(RoundedRectangle(cornerRadius: 3).fill(Color.hex(0xE9E9E7))) }
            Text(name).font(.jakarta(13, 500)).foregroundStyle(Ink.text)
            Spacer(minLength: 0)
            Text(count).font(.jakarta(12, 500)).foregroundStyle(Ink.faint)
        }
        .padding(.leading, indent ? 26 : 8).padding(.trailing, 8).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.hex(0xEAF3FD) : .clear))
    }
}

private struct PatternFill: View {
    let kind: Int, dark: Bool
    var body: some View {
        Canvas { ctx, size in
            let c = dark ? Color.hex(0x3A3A38) : Color.hex(0xD4D4D0)
            var p = Path()
            stride(from: 11.0, to: size.height, by: 22).forEach { y in
                stride(from: 11.0, to: size.width, by: 22).forEach { x in
                    switch kind {
                    case 0: p.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    case 1: p.addRect(CGRect(x: x, y: y - 11, width: 1, height: 22)); p.addRect(CGRect(x: x - 11, y: y, width: 22, height: 1))
                    case 2: if x < 12 { p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)) }
                    default: break
                    }
                }
            }
            ctx.fill(p, with: .color(c))
        }
        .allowsHitTesting(false)
    }
}

private struct PatternIcon: View {
    let kind: Int
    var body: some View {
        Canvas { ctx, size in
            let o = CGPoint(x: size.width / 2 - 8, y: size.height / 2 - 8)
            var p = Path()
            switch kind {
            case 0: for x in [4.0, 8, 12] { for y in [4.0, 8, 12] { p.addEllipse(in: CGRect(x: o.x + x - 0.9, y: o.y + y - 0.9, width: 1.8, height: 1.8)) } }
                ctx.fill(p, with: .foreground)
            case 1: p.addRoundedRect(in: CGRect(x: o.x + 2.5, y: o.y + 2.5, width: 11, height: 11), cornerSize: CGSize(width: 1.5, height: 1.5))
                for v in [6.2, 9.8] { p.move(to: CGPoint(x: o.x + v, y: o.y + 2.5)); p.addLine(to: CGPoint(x: o.x + v, y: o.y + 13.5)); p.move(to: CGPoint(x: o.x + 2.5, y: o.y + v)); p.addLine(to: CGPoint(x: o.x + 13.5, y: o.y + v)) }
                ctx.stroke(p, with: .foreground, lineWidth: 1.3)
            case 2: for y in [4.5, 8, 11.5] { p.move(to: CGPoint(x: o.x + 2.5, y: o.y + y)); p.addLine(to: CGPoint(x: o.x + 13.5, y: o.y + y)) }
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            default: p.addRoundedRect(in: CGRect(x: o.x + 2.5, y: o.y + 2.5, width: 11, height: 11), cornerSize: CGSize(width: 1.5, height: 1.5))
                ctx.stroke(p, with: .foreground, lineWidth: 1.3)
            }
        }
    }
}

private struct Chapter: View {
    enum State { case done, current, ahead }
    let n: Int, name: String, state: State
    @SwiftUI.State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .leading) {
                Capsule().fill(hover && state == .ahead ? Color.hex(0xD9D9D5) : Color.hex(0xE4E4E1))
                Capsule().fill(state == .current ? Ink.blue : Ink.text).scaleEffect(x: state == .ahead ? 0.0001 : 1, anchor: .leading)
            }
            .frame(height: 4)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(n + 1)").font(.jakarta(11, 600, tabular: true)).foregroundStyle(state == .current ? Ink.blue : Ink.faint)
                Text(name).font(.jakarta(13, 600)).foregroundStyle(state == .current || hover ? Ink.text : Ink.muted)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5), value: state)
    }
}

private struct TourButton: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, primary: primary) }
    private struct Face: View {
        let configuration: Configuration, primary: Bool
        @State private var hover = false
        var body: some View {
            configuration.label.font(.jakarta(14, 600)).foregroundStyle(primary ? .white : Ink.text)
                .padding(.horizontal, 18).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(primary ? (hover ? Color.hex(0x333333) : Ink.text) : (hover ? Color.hex(0xE4E4E2) : Color.hex(0xEDEDEB))))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .onHover { hover = $0 }
        }
    }
}

private struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label.font(.jakarta(13, 600)).foregroundStyle(Ink.muted).padding(.horizontal, 12).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(hover ? Color.hex(0xEDEDEB) : .clear)).onHover { hover = $0 }
        }
    }
}

/// A key's name inside a button, as on the New canvas screen: small and quiet.
private struct KeyHint: View {
    let text: String, onDark: Bool
    var body: some View {
        Text(text).font(.jakarta(11, 600)).foregroundStyle(onDark ? Color.white.opacity(0.85) : Ink.muted)
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(onDark ? Color.white.opacity(0.16) : Color.black.opacity(0.07)))
            .accessibilityHidden(true)
    }
}

private struct SmallButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.jakarta(12.5, 600)).foregroundStyle(Ink.text).padding(.horizontal, 10).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.hex(0xEFEFED)))
    }
}
