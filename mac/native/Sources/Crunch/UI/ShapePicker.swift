import SwiftUI

// The shapes picker (the dock's shape button, or S): Freeform's basic shapes in a grid. A click puts one in the
// middle of the view (or where the canvas was right-clicked), selected.

/// A shape's outline drawn small, for the picker, the Layers list and Recently deleted.
struct ShapeGlyph: View {
    let style: ShapeStyle
    /// The outline's width at this size.
    var line: CGFloat = 1.5
    @Environment(\.tone) private var t
    var body: some View {
        GeometryReader { g in
            let kind = style.kind
            // Drawn square (a line across the middle), whatever box it was given.
            let side = min(g.size.width, g.size.height)
            let box = kind.isLine ? CGSize(width: side, height: side * 0.2) : CGSize(width: side, height: side)
            let origin = CGPoint(x: (g.size.width - box.width) / 2, y: (g.size.height - box.height) / 2)
            let path = Path(kind.path(box)).offsetBy(dx: origin.x, dy: origin.y)
            let head = Path(ShapeKind.head(box, width: 1.2)).offsetBy(dx: origin.x, dy: origin.y)
            let lineStyle = StrokeStyle(lineWidth: max(line, 1.5), lineCap: .round, lineJoin: .round)
            // A colour that would vanish on this surface (black on dark, white on light) gets a grey edge.
            let edge = Color(white: 0.5, opacity: 0.6)
            ZStack {
                if kind.isLine {
                    if Colors.faint(style.stroke, onDark: t.dark) {
                        path.stroke(edge, style: StrokeStyle(lineWidth: max(line, 1.5) + 1.5, lineCap: .round, lineJoin: .round))
                        if kind.id == "arrow" { head.stroke(edge, style: StrokeStyle(lineWidth: max(line, 1.5) + 1.5, lineCap: .round, lineJoin: .round)) }
                    }
                    path.stroke(Color.hex(style.stroke), style: lineStyle)
                    if kind.id == "arrow" { head.stroke(Color.hex(style.stroke), style: lineStyle) }
                } else {
                    if let f = style.fill { path.fill(Color.hex(f)) }
                    if style.width > 0 && !Colors.faint(style.stroke, onDark: t.dark) {
                        path.stroke(Color.hex(style.stroke), style: StrokeStyle(lineWidth: line, lineJoin: .round))
                    } else if style.fill.map({ Colors.faint($0, onDark: t.dark) }) ?? true {
                        path.stroke(edge, style: StrokeStyle(lineWidth: line, lineJoin: .round))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct ShapePicker: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shapes").font(.jakarta(TypeSize.body, 600)).foregroundStyle(t.text).padding(.horizontal, 6).padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 2), count: 5), spacing: 2) {
                ForEach(ShapeKind.all, id: \.id) { k in Tile(kind: k) { add(k.id) } }
            }
        }
        .padding(8)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: Metric.Radius.popover, style: .circular).fill(t.surface).elevation(.popup, t, radius: Metric.Radius.popover))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shapes")
        .focusScope("shapes", onEscape: { close() }, initial: "shape-square", columns: 5)
        .onDisappear { model.shapeAt = nil }
    }

    private func close() { model.popover = nil; model.shapeAt = nil }

    private func add(_ type: String) {
        var args: [String: Any] = ["type": type]
        if let p = model.shapeAt { args["wx"] = Double(p.x); args["wy"] = Double(p.y) }
        close()
        model.cmd("addShape", args)
    }

    private struct Tile: View {
        let kind: ShapeKind
        let action: () -> Void
        @Environment(\.tone) private var t
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                ShapeGlyph(style: ShapeStyle(type: kind.id, fill: kind.isLine ? nil : ShapeStyle.nextFill, stroke: t.dark ? "#EDEDEC" : "#191919", width: 0))
                    .frame(width: 30, height: 30)
                    .frame(width: 52, height: 48)
                    .background(RoundedRectangle(cornerRadius: Metric.Radius.field).fill(hover ? t.surfaceHover : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.field, group: "shapes", label: kind.name, focusId: "shape-\(kind.id)"))
            .onHover { hover = $0 }
            .accessibilityLabel(kind.name)
        }
    }
}
