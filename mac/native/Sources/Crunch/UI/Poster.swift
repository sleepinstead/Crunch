import AppKit
import SwiftUI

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
