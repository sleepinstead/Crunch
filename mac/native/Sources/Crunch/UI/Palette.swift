import AppKit
import SwiftUI

/// The main colours of some images: small copies are counted by colour, close colours are
/// merged, and the most common distinct ones are kept.
enum Palette {
    static func colors(of images: [CGImage], count: Int = 6) -> [String] {
        let side = 40
        var bins: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        for img in images {
            var px = [UInt8](repeating: 0, count: side * side * 4)
            guard let ctx = CGContext(data: &px, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side))
            for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 200 {
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                let key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
                let c = bins[key] ?? (0, 0, 0, 0)
                bins[key] = (c.n + 1, c.r + r, c.g + g, c.b + b)
            }
        }
        var picked: [(r: Double, g: Double, b: Double)] = []
        for bin in bins.values.sorted(by: { $0.n > $1.n }) {
            let c = (r: Double(bin.r) / Double(bin.n), g: Double(bin.g) / Double(bin.n), b: Double(bin.b) / Double(bin.n))
            // Far enough from every colour already kept.
            if picked.allSatisfy({ pow($0.r - c.r, 2) + pow($0.g - c.g, 2) + pow($0.b - c.b, 2) > 48 * 48 }) { picked.append(c) }
            if picked.count == count { break }
        }
        return picked.map { String(format: "#%02X%02X%02X", Int($0.r.rounded()), Int($0.g.rounded()), Int($0.b.rounded())) }
    }
}

/// The selected images' colours in the sidebar; a click copies one.
struct PaletteRow: View {
    let sources: [String]
    @EnvironmentObject var model: AppModel
    @Environment(\.tone) private var t
    @State private var colors: [String] = []

    var body: some View {
        HStack(spacing: 6) {
            ForEach(colors, id: \.self) { hex in Chip(hex: hex) { copy(hex) } }
            if colors.isEmpty { Text("…").font(.jakarta(TypeSize.caption, 500)).foregroundStyle(t.text3).frame(height: 28) }
        }
        .task(id: sources) {
            let srcs = sources
            let found = await Task.detached(priority: .utility) {
                Palette.colors(of: srcs.prefix(12).compactMap { ImageStore.shared.still($0, size: 128) })
            }.value
            withAnimation(.easeOut(duration: 0.15)) { colors = found }
        }
    }

    private func copy(_ hex: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        model.toast("Copied \(hex)")
    }

    private struct Chip: View {
        let hex: String, action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                RoundedRectangle(cornerRadius: Metric.Radius.sm).fill(Color.hex(hex))
                    .overlay(RoundedRectangle(cornerRadius: Metric.Radius.sm).strokeBorder(Color(white: 0.5, opacity: hover ? 0.5 : 0.25), lineWidth: 1))
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .scaleEffect(hover ? 1.06 : 1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Plain(radius: Metric.Radius.sm))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .accessibilityLabel("Copy \(hex)")
        }
    }
}
