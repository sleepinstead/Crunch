import AppKit
import SwiftUI

// The welcome tour: a card with a little looping
// scene on top, a segmented progress bar, and Previous / Next. Each step brings its own colour.

private struct TourStep {
    let kicker: String, title: String
    let text: Text
    let ink: Color
    let scene: Int
}

private func strong(_ s: String, _ t: Tone) -> Text { Text(s).font(.jakarta(TypeSize.emphasis, 600)).foregroundColor(t.text) }

private func tourSteps(_ t: Tone) -> [TourStep] {
    [
        TourStep(kicker: "Welcome", title: "A home for every reference",
                 text: Text("Crunch is a moodboard for collecting and arranging images. Everything stays on your computer."), ink: .hex(0xD9541F), scene: 0),
        TourStep(kicker: "Collect", title: "Paste anything",
                 text: Text("Copy an image or a link and press ") + strong("⌘V", t) + Text(". You can also drop files anywhere. Crunch saves the full file."), ink: .hex(0x2383E2), scene: 1),
        TourStep(kicker: "Arrange", title: "Drag, and it snaps",
                 text: Text("Edges, centres and even spacing light up as you move things, so boards line up without trying."), ink: .hex(0xD23F8F), scene: 2),
        TourStep(kicker: "Organise", title: "Group what belongs together",
                 text: Text("Select a few and press ") + strong("⌘G", t) + Text(". Rename, lock or hide them from Layers in the sidebar."), ink: .hex(0x0F7B6C), scene: 3),
        TourStep(kicker: "Make it yours", title: "Set the mood of each board",
                 text: Text("Pick a background colour and a pattern for every project. Each tab in the dock is its own board."), ink: .hex(0x7254C4), scene: 4),
    ]
}

struct OnboardingView: View {
    let size: CGSize
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @Environment(\.motion) private var motion
    @State private var i = 0
    @State private var dir: CGFloat = 1
    @State private var shown = false
    @State private var leaving = false

    static let doneKey = "crunch.onboarded"

    var body: some View {
        let steps = tourSteps(t)
        let step = steps[i]
        let last = i == steps.count - 1
        let w = min(440, size.width - 32)
        ZStack {
            Color.hex(0x0F0F0F, 0.28).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            VStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Color.hex(0xF7F7F5)
                        TourScene(kind: step.scene, frozen: motion == 0)
                            .id(i)
                            .transition(.asymmetric(insertion: .offset(x: 28 * dir).combined(with: .opacity), removal: .identity))
                    }
                    .frame(height: 220)
                    .clipped()
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.hex(0x0F0F0F, 0.06)).frame(height: 1) }
                    // On the scene's light board whatever the theme.
                    IconButton(icon: "X", tip: "Close tour", action: close).environment(\.tone, .light).padding(10)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        ForEach(0..<steps.count, id: \.self) { n in
                            ZStack(alignment: .leading) {
                                Capsule().fill(t.border)
                                GeometryReader { g in
                                    Capsule().fill(step.ink).frame(width: n <= i ? g.size.width : 0)
                                }
                            }
                            .frame(height: 3)
                            .clipShape(Capsule())
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { go(n) }
                        }
                    }
                    .animation(motion == 0 ? nil : .timingCurve(0.25, 0.8, 0.25, 1, duration: 0.45), value: i)
                    .padding(.bottom, 18)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Step \(i + 1) of \(steps.count)")
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(step.kicker).font(.jakarta(TypeSize.caption, 600)).foregroundStyle(step.ink)
                            Spacer()
                            Text("\(i + 1) of \(steps.count)").font(.jakarta(TypeSize.caption, 500, tabular: true)).foregroundStyle(t.text3)
                        }
                        Text(step.title).font(.jakarta(TypeSize.display, 700)).kerning(-0.4).foregroundStyle(t.text).accessibilityAddTraits(.isHeader)
                            .lineSpacing(20 * 0.25 - 4).padding(.top, 8)
                        step.text.font(.jakarta(TypeSize.emphasis, 400)).foregroundStyle(t.text2).lineSpacing(14 * 0.5 - 4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 63, alignment: .topLeading)
                            .padding(.top, 8)
                    }
                    .id(i)
                    .transition(.asymmetric(insertion: .offset(x: 14 * dir).combined(with: .opacity), removal: .identity))
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    if i == 0 {
                        Button("Skip", action: close).buttonStyle(BtnStyle(kind: .ghost, large: true))
                    } else {
                        Button { go(i - 1) } label: { HStack(spacing: 6) { Icon("ChevronLeft", size: 15); Text("Previous") } }
                            .buttonStyle(BtnStyle(kind: .outline, large: true))
                    }
                    Spacer()
                    Button(action: { last ? close() : go(i + 1) }) {
                        HStack(spacing: 6) {
                            Text(last ? "Start collecting" : "Next")
                            Icon(last ? "ArrowRight" : "ChevronRight", size: 15)
                        }
                        .font(.jakarta(TypeSize.emphasis, 600))
                    }
                    .buttonStyle(KeyButtonStyle(look: .auto, height: 36, padX: 14, radius: 10))
                }
                .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 22)
            }
            .frame(width: w)
            .background(RoundedRectangle(cornerRadius: Metric.Radius.sheet).fill(t.surface))
            .clipShape(RoundedRectangle(cornerRadius: Metric.Radius.sheet))
            .overlay(RoundedRectangle(cornerRadius: Metric.Radius.sheet).strokeBorder(Color.hex(0x0F0F0F, 0.06), lineWidth: 1))
            .shadow(color: .hex(0x0F0F0F, 0.35 * 0.7), radius: 26, y: 24)
            .shadow(color: .hex(0x0F0F0F, 0.12), radius: 8, y: 6)
            .scaleEffect(shown && !leaving ? 1 : (leaving ? 0.98 : 0.97))
            .offset(y: shown && !leaving ? 0 : (leaving ? 6 : 14))
            .opacity(shown && !leaving ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture {}
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityLabel("Welcome tour")
        }
        .opacity(leaving ? 0 : 1)
        .chrome()
        // ← → page through, Return goes on (or activates the focused button), Tab reaches the
        // buttons, Escape closes.
        .focusScope("tour", onEscape: close, defaultAction: { last ? close() : go(i + 1) }, keys: { e in
            switch e.keyCode {
            case 124: if last { close() } else { go(i + 1) }
            case 123: go(i - 1)
            default: return !e.modifierFlags.contains(.command)  // the board's keys wait
            }
            return true
        })
        .onAppear {
            withAnimation(motion == 0 ? nil : .timingCurve(0.2, 0.9, 0.3, 1.05, duration: 0.45)) { shown = true }
        }
    }

    private func go(_ n: Int) {
        guard n >= 0, n < 5, n != i else { return }
        dir = n > i ? 1 : -1
        withAnimation(motion == 0 ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.4)) { i = n }
    }

    private func close() {
        guard !leaving else { return }
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        withAnimation(.easeIn(duration: 0.2)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { model.tour = false }
    }
}

// MARK: Keyframes

/// CSS-style keyframes: `stops` are (fraction of the loop, value); the timing function applies to
/// each segment, like a CSS animation with `infinite both`.
private enum KF {
    static func at(_ t: Double, dur: Double, delay: Double = 0, _ stops: [(Double, Double)], ease: Bezier = .linear) -> Double {
        let local = t - delay
        let p = local < 0 ? 0 : local.truncatingRemainder(dividingBy: dur) / dur
        guard let first = stops.first else { return 0 }
        if p <= first.0 { return first.1 }
        for k in 1..<stops.count where p <= stops[k].0 {
            let a = stops[k - 1], b = stops[k]
            let f = b.0 == a.0 ? 1 : (p - a.0) / (b.0 - a.0)
            return a.1 + (b.1 - a.1) * ease.y(f)
        }
        return stops.last!.1
    }
}

/// A CSS cubic-bezier timing function.
private struct Bezier {
    let x1, y1, x2, y2: Double
    static let linear = Bezier(x1: 0, y1: 0, x2: 1, y2: 1)
    static let easeOut = Bezier(x1: 0, y1: 0, x2: 0.58, y2: 1)

    func y(_ x: Double) -> Double {
        if x1 == y1 && x2 == y2 { return x }
        // Solve x(s) = x by Newton, then bisection as a fallback.
        func cx(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * s * x1 + 3 * (1 - s) * s * s * x2 + s * s * s }
        func cy(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * s * y1 + 3 * (1 - s) * s * s * y2 + s * s * s }
        func dx(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * x1 + 6 * (1 - s) * s * (x2 - x1) + 3 * s * s * (1 - x2) }
        var s = x
        for _ in 0..<8 {
            let e = cx(s) - x
            if abs(e) < 1e-5 { return cy(s) }
            let d = dx(s)
            if abs(d) < 1e-6 { break }
            s -= e / d
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<30 {
            let v = cx(s)
            if abs(v - x) < 1e-5 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return cy(s)
    }
}

// MARK: Scenes

private let blue = Color.hex(0x2383E2)

/// One step's looping scene. Time runs from when the scene appears; with motion reduced it stays
/// on a representative still.
private struct TourScene: View {
    let kind: Int
    let frozen: Bool
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(paused: frozen)) { ctx in
            let t = frozen ? [2.6, 3.0, 3.0, 3.0, 1.0][kind] : ctx.date.timeIntervalSince(start)
            GeometryReader { g in
                let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                ZStack(alignment: .topLeading) {
                    switch kind {
                    case 0: welcome(t, g.size, c)
                    case 1: paste(t, c)
                    case 2: arrange(t, c)
                    case 3: group(t, c)
                    default: style(t, g.size, c)
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
        }
    }

    // 1. Welcome: posters pop onto the board.
    @ViewBuilder private func welcome(_ t: Double, _ size: CGSize, _ c: CGPoint) -> some View {
        SceneBoard(pattern: .dots(0.11), color: .hex(0xF7F7F5))
        let kinds: [Poster.Kind] = [.sun, .arches, .bauhaus, .grid]
        let ys: [Double] = [6, -8, 4, -4], rs: [Double] = [-6, 3, -2, 5]
        let pop = Bezier(x1: 0.3, y1: 1.5, x2: 0.5, y2: 1)
        ForEach(0..<4, id: \.self) { n in
            let d = Double(n) * 0.12
            let op = KF.at(t, dur: 5.2, delay: d, [(0, 0), (0.14, 1), (0.86, 1), (1, 0)], ease: pop)
            let dy = KF.at(t, dur: 5.2, delay: d, [(0, ys[n] + 18), (0.14, ys[n]), (1, ys[n])], ease: pop)
            let sc = KF.at(t, dur: 5.2, delay: d, [(0, 0.7), (0.14, 1), (0.86, 1), (1, 0.94)], ease: pop)
            let rot = KF.at(t, dur: 5.2, delay: d, [(0, 0), (0.14, rs[n]), (1, rs[n])], ease: pop)
            Item(w: 66, h: 84) { Poster(kind: kinds[n]) }
                .scaleEffect(sc).rotationEffect(.degrees(rot))
                .opacity(min(1, max(0, op)))
                .position(x: c.x + CGFloat(n - 2) * 80 + 40, y: c.y + dy)
        }
        spark(t, at: CGPoint(x: size.width * 0.18 + 4.5, y: size.height * 0.22 + 4.5), d: 9, color: .hex(0xF2B33D), delay: 0.5)
        spark(t, at: CGPoint(x: size.width * 0.84 - 3.5, y: size.height * 0.28 + 3.5), d: 7, color: .hex(0x2383E2), delay: 0.65)
        spark(t, at: CGPoint(x: size.width * 0.74 - 5.5, y: size.height * 0.82 - 5.5), d: 11, color: .hex(0xE0459A), delay: 0.8, radius: 3)
    }

    private func spark(_ t: Double, at p: CGPoint, d: CGFloat, color: Color, delay: Double, radius: CGFloat? = nil) -> some View {
        let op = KF.at(t, dur: 5.2, delay: delay, [(0, 0), (0.1, 1), (0.2, 1), (0.8, 1), (1, 0)], ease: .easeOut)
        let sc = KF.at(t, dur: 5.2, delay: delay, [(0, 0), (0.1, 1.3), (0.2, 1), (0.8, 1), (1, 0.6)], ease: .easeOut)
        return RoundedRectangle(cornerRadius: radius ?? d / 2).fill(color).frame(width: d, height: d)
            .scaleEffect(max(0.001, sc)).opacity(op).position(p)
    }

    // 2. Paste: ⌘V, a placeholder, the image, selected.
    @ViewBuilder private func paste(_ t: Double, _ c: CGPoint) -> some View {
        SceneBoard(pattern: .dots(0.11), color: .hex(0xF7F7F5))
        Keys(labels: ["⌘", "V"], t: t, dur: 4, press: (0.06, 0.10, 0.13, 0.16))
            .position(x: c.x, y: 35)
        let box = KF.at(t, dur: 4, [(0, 0), (0.14, 0), (0.2, 1), (0.9, 1), (1, 0)])
        let boxScale = KF.at(t, dur: 4, [(0, 0.92), (0.14, 0.92), (0.2, 1), (1, 1)])
        let imgEase = Bezier(x1: 0.25, y1: 0.8, x2: 0.25, y2: 1)
        let img = KF.at(t, dur: 4, [(0, 0), (0.3, 0), (0.4, 1), (1, 1)], ease: imgEase)
        let imgScale = KF.at(t, dur: 4, [(0, 1.04), (0.3, 1.04), (0.4, 1), (1, 1)], ease: imgEase)
        let sel = KF.at(t, dur: 4, [(0, 0), (0.44, 0), (0.48, 1), (1, 1)])
        Item(w: 100, h: 124) {
            ZStack {
                Shimmer(t: t)
                Poster(kind: .bauhaus).scaleEffect(imgScale).opacity(img)
            }
        }
        .overlay(SelectionBox().opacity(sel))
        .scaleEffect(boxScale).opacity(box)
        .position(x: c.x, y: c.y + 17)
    }

    // 3. Arrange: the last tile slides in and snaps.
    @ViewBuilder private func arrange(_ t: Double, _ c: CGPoint) -> some View {
        SceneBoard(pattern: .dots(0.11), color: .hex(0xF7F7F5))
        let kinds: [Poster.Kind] = [.sun, .arches, .waves]
        let drag = Bezier(x1: 0.45, y1: 0, x2: 0.1, y2: 1)
        let away = KF.at(t, dur: 4.4, [(0, 1), (0.12, 1), (0.44, 0), (0.88, 0), (1, 1)], ease: drag)
        let guides = KF.at(t, dur: 4.4, [(0, 0), (0.42, 0), (0.46, 1), (0.84, 1), (0.9, 0), (1, 0)])
        ForEach(0..<3, id: \.self) { n in
            let x = c.x + CGFloat(n - 1) * 100
            if n == 2 {
                Item(w: 76, h: 96, lift: away) { Poster(kind: kinds[n]) }
                    .rotationEffect(.degrees(5 * away))
                    .position(x: x + 34 * away, y: c.y + 30 * away)
            } else {
                Item(w: 76, h: 96) { Poster(kind: kinds[n]) }.position(x: x, y: c.y)
            }
        }
        Group {
            Rectangle().fill(Color.hex(0xF24822)).frame(width: 276, height: 1).position(x: c.x, y: c.y - 48 + 0.5)
            GapMark().position(x: c.x - 50, y: c.y + 0.5)
            GapMark().position(x: c.x + 50, y: c.y + 0.5)
        }
        .opacity(guides)
    }

    // 4. Group: three selected, ⌘G, a frame forms.
    @ViewBuilder private func group(_ t: Double, _ c: CGPoint) -> some View {
        SceneBoard(pattern: .dots(0.11), color: .hex(0xF7F7F5))
        let kinds: [Poster.Kind] = [.grid, .type, .sun]
        let cy = c.y + 15
        let frameEase = Bezier(x1: 0.25, y1: 0.8, x2: 0.25, y2: 1)
        let frame = KF.at(t, dur: 4.6, [(0, 0), (0.44, 0), (0.5, 1), (0.9, 1), (1, 0)], ease: frameEase)
        let frameScale = KF.at(t, dur: 4.6, [(0, 1.06), (0.44, 1.06), (0.5, 1), (1, 1)], ease: frameEase)
        ForEach(0..<3, id: \.self) { n in
            let on = [0.10, 0.16, 0.22][n]
            let picked = KF.at(t, dur: 4.6, [(0, 0), (on, 0), (on + 0.02, 1), (0.44, 1), (0.46, 0), (1, 0)])
            Item(w: 66, h: 84) { Poster(kind: kinds[n]) }
                .overlay(Rectangle().strokeBorder(blue, lineWidth: 1.5).opacity(picked))
                .position(x: c.x + CGFloat(n - 1) * 80, y: cy)
        }
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Color.hex(0x2383E2, 0.05))
            RoundedRectangle(cornerRadius: 4).strokeBorder(blue, lineWidth: 1.5)
            Text("Group").font(.jakarta(10, 600)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(blue))
                .fixedSize()
                .alignmentGuide(.top) { d in d.height + 4 }
                .offset(x: -1.5)
        }
        .frame(width: 250, height: 108)
        .scaleEffect(frameScale).opacity(frame)
        .position(x: c.x, y: cy)
        Keys(labels: ["⌘", "G"], t: t, dur: 4.6, press: (0.36, 0.40, 0.43, 0.46))
            .position(x: c.x, y: 35)
    }

    // 5. Style: the board's colour and pattern change.
    @ViewBuilder private func style(_ t: Double, _ size: CGSize, _ c: CGPoint) -> some View {
        let phase = Int((t.truncatingRemainder(dividingBy: 8)) / 2)
        switch phase {
        case 0: SceneBoard(pattern: .dots(0.12), color: .hex(0xF7F7F5))
        case 1: SceneBoard(pattern: .grid, color: .hex(0xF6EDE3))
        case 2: SceneBoard(pattern: .plain, color: .hex(0xE8EEF6))
        default: SceneBoard(pattern: .lightDots, color: .hex(0x1D1D1C))
        }
        Item(w: 84, h: 104) { Poster(kind: .arches) }.position(x: c.x, y: c.y - 13)
        let ring = KF.at(t, dur: 8, [(0, 0), (0.22, 0), (0.25, 30), (0.47, 30), (0.5, 60), (0.72, 60), (0.75, 90), (0.97, 90), (1, 0)],
                         ease: Bezier(x1: 0.45, y1: 0, x2: 0.1, y2: 1))
        ZStack(alignment: .topLeading) {
            HStack(spacing: 8) {
                ForEach([0xF7F7F5, 0xF6EDE3, 0xE8EEF6, 0x1D1D1C] as [UInt32], id: \.self) { v in
                    RoundedRectangle(cornerRadius: 6).fill(Color.hex(v)).frame(width: 22, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.hex(0x0F0F0F, 0.12), lineWidth: 1))
                }
            }
            .padding(6)
            RoundedRectangle(cornerRadius: 9).stroke(blue, lineWidth: 2).frame(width: 28, height: 28)
                .offset(x: 3 + ring, y: 3)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(.white)
            .shadow(color: .hex(0x0F0F0F, 0.12), radius: 8, y: 6)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hex(0x0F0F0F, 0.06), lineWidth: 1)))
        .position(x: c.x, y: size.height - 18 - 17)
    }
}

private enum BoardPattern { case dots(Double), lightDots, grid, plain }

/// The little canvas behind each scene: the board colour and its pattern.
private struct SceneBoard: View {
    let pattern: BoardPattern
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            let step: CGFloat = 18
            switch pattern {
            case .plain: break
            case .grid:
                var p = Path()
                var x: CGFloat = 0
                while x < size.width { p.addRect(CGRect(x: x, y: 0, width: 1, height: size.height)); x += step }
                var y: CGFloat = 0
                while y < size.height { p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)); y += step }
                ctx.fill(p, with: .color(.black.opacity(0.06)))
            case .dots, .lightDots:
                let ink: Color
                if case .dots(let a) = pattern { ink = .black.opacity(a) } else { ink = .white.opacity(0.14) }
                var p = Path()
                var y: CGFloat = 9
                while y < size.height + step {
                    var x: CGFloat = 9
                    while x < size.width + step { p.addEllipse(in: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)); x += step }
                    y += step
                }
                ctx.fill(p, with: .color(ink))
            }
        }
        .allowsHitTesting(false)
    }
}

/// An image on the scene's board: square-ish corners and the item shadow.
private struct Item<C: View>: View {
    let w: CGFloat, h: CGFloat
    var lift: Double = 0
    @ViewBuilder let content: () -> C
    var body: some View {
        content()
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.35 + 0.1 * lift), radius: 8 + 6 * lift, y: 6 + 6 * lift)
    }
}

private struct SelectionBox: View {
    var body: some View {
        ZStack {
            Rectangle().strokeBorder(blue, lineWidth: 1.5)
            GeometryReader { g in
                ForEach(0..<4, id: \.self) { k in
                    Rectangle().fill(.white).frame(width: 7, height: 7)
                        .overlay(Rectangle().strokeBorder(blue, lineWidth: 1.5))
                        .position(x: k % 2 == 0 ? 0 : g.size.width, y: k < 2 ? 0 : g.size.height)
                }
            }
        }
    }
}

private struct Shimmer: View {
    let t: Double
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let p = t.truncatingRemainder(dividingBy: 1)
            LinearGradient(stops: [.init(color: .hex(0xECECEA), location: 0.3), .init(color: .hex(0xF7F7F5), location: 0.5), .init(color: .hex(0xECECEA), location: 0.7)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: w * 3, height: g.size.height)
                .offset(x: -2 * w * (1 - p))
        }
        .clipped()
    }
}

/// The pink spacing mark between two tiles, with its "24" badge.
private struct GapMark: View {
    private let pink = Color.hex(0xFF24BD)
    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(pink).frame(width: 24, height: 1).padding(.top, 3)
            HStack { Rectangle().fill(pink).frame(width: 1, height: 7); Spacer(); Rectangle().fill(pink).frame(width: 1, height: 7) }.frame(width: 24)
            Text("24").font(.jakarta(9, 700)).foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(pink))
                .fixedSize()
                .padding(.top, 9)
        }
        .frame(width: 40, height: 30, alignment: .top)
        .offset(y: 12)
    }
}

/// Two small 3D keys that press together on a loop (`.key3d--sm` with the ob-key animations).
private struct Keys: View {
    let labels: [String]
    let t: Double
    let dur: Double
    let press: (Double, Double, Double, Double)  // start sinking, down, start rising, up
    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(labels.enumerated()), id: \.offset) { n, l in
                let down = KF.at(t, dur: dur, delay: Double(n) * 0.08,
                                 [(0, 0), (press.0, 0), (press.1, 1), (press.2, 1), (press.3, 0), (1, 0)],
                                 ease: Bezier(x1: 0.3, y1: 0.75, x2: 0.1, y2: 1))
                KeyCap(label: l, down: down)
            }
        }
    }
}

private struct KeyCap: View {
    let label: String
    let down: Double
    var body: some View {
        let depth: CGFloat = 2
        let shape = RoundedRectangle(cornerRadius: 8)
        ZStack {
            shape.fill(Color.hex(0xD4D4D0)).offset(y: depth * (1 - down))
                .shadow(color: .hex(0x0F0F0F, 0.26), radius: 3 + 3 * (1 - down), y: 2 + 4 * (1 - down))
            ZStack {
                shape.fill(LinearGradient(colors: [.white, .hex(0xF3F3F1)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(Color.hex(0x0F0F0F, 0.1), lineWidth: 1)
                Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.hex(0x191919))
            }
            .offset(y: depth * down)
        }
        .frame(width: 30, height: 30)
    }
}

// MARK: Posters: purely graphic compositions, never stand-ins for photographs.

struct Poster: View {
    enum Kind { case sun, arches, grid, bauhaus, waves, type }
    let kind: Kind

    var body: some View {
        Canvas { ctx, size in
            // viewBox 0 0 100 124, preserveAspectRatio xMidYMid slice
            let s = max(size.width / 100, size.height / 124)
            ctx.translateBy(x: (size.width - 100 * s) / 2, y: (size.height - 124 * s) / 2)
            ctx.scaleBy(x: s, y: s)
            Self.draw(kind, in: &ctx)
        }
    }

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path { Path(CGRect(x: x, y: y, width: w, height: h)) }
    private static func svg(_ d: String) -> Path {
        let p = CGMutablePath()
        SVGPath.add(d, to: p)
        return Path(p)
    }

    private static func draw(_ kind: Kind, in ctx: inout GraphicsContext) {
        switch kind {
        case .sun:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0xE8603C)))
            ctx.fill(Path(ellipseIn: CGRect(x: 20, y: 22, width: 60, height: 60)), with: .color(.hex(0x1B1A17)))
            for (y, a) in [(92.0, 1.0), (100, 0.7), (108, 0.4)] { ctx.fill(rect(0, y, 100, 4), with: .color(.hex(0xF4D9B5, a))) }
        case .arches:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0x1F3D33)))
            for i in 0..<4 {
                let x = 18 + Double(i) * 4, y = 70 - Double(i) * 2, r = 32 - Double(i) * 4
                ctx.stroke(svg("M \(x) 124 V \(y) a \(r) \(r) 0 0 1 \(2 * r) 0 V 124"),
                           with: .color(.hex(0xEFE6D2, 1 - Double(i) * 0.2)), lineWidth: 2.4)
            }
            ctx.fill(Path(ellipseIn: CGRect(x: 44, y: 20, width: 12, height: 12)), with: .color(.hex(0xE9B44C)))
        case .grid:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0xF1EEE7)))
            var dots = Path()
            for r in 0..<6 { for c in 0..<5 { dots.addEllipse(in: CGRect(x: 18 + Double(c) * 16 - 2.6, y: 22 + Double(r) * 16 - 2.6, width: 5.2, height: 5.2)) } }
            ctx.fill(dots, with: .color(.hex(0x2C4BD8)))
            ctx.fill(rect(50, 54, 32, 32), with: .color(.hex(0xE5402F)))
        case .bauhaus:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0xF3C9C2)))
            ctx.fill(svg("M 0 124 L 50 40 L 100 124 Z"), with: .color(.hex(0xF2B632)))
            ctx.fill(svg("M 20 40 a 30 30 0 0 1 60 0 Z"), with: .color(.hex(0x2546C9)))
            ctx.fill(Path(ellipseIn: CGRect(x: 68, y: 86, width: 20, height: 20)), with: .color(.hex(0x1B1A17)))
        case .waves:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0xC9D8F0)))
            for i in 0..<6 {
                ctx.stroke(svg("M -5 \(40 + i * 14) q 13 -10 26 0 t 26 0 t 26 0 t 26 0"),
                           with: .color(.hex(0x203C8F, 0.35 + Double(i) * 0.12)), lineWidth: 3)
            }
        case .type:
            ctx.fill(rect(0, 0, 100, 124), with: .color(.hex(0x191919)))
            ctx.fill(rect(10, 88, 34, 3), with: .color(.hex(0xE8603C)))
            ctx.withCGContext { cg in
                let font = Fonts.jakarta(size: 54, weight: 800)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font, .kern: -3.0,
                    .foregroundColor: NSColor(srgbRed: 0xF5 / 255, green: 0xF2 / 255, blue: 0xEA / 255, alpha: 1),
                ]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Aa", attributes: attrs))
                cg.saveGState()
                cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                cg.textPosition = CGPoint(x: 10, y: 74)
                CTLineDraw(line, cg)
                cg.restoreGState()
            }
        }
    }
}
