import LaterlyCore
import SwiftUI

// The objects that lie on Laterly's canvas: paper cards with loose sheets behind them, the notched folder,
// and sticky notes. Everything here is drawn, not an image, so it scales and follows light and dark mode.

/// A folder's front: square right corners and a finger notch cut into the right edge.
struct FolderShape: InsettableShape {
    var radius: CGFloat = 16
    var inset: CGFloat = 0

    func path(in frame: CGRect) -> Path {
        let rect = frame.insetBy(dx: inset, dy: inset)
        let depth = min(16, rect.width * 0.1)
        let top = rect.minY + rect.height * 0.24, bottom = rect.minY + rect.height * 0.76
        let slope = min(depth * 1.1, (bottom - top) * 0.34)
        let points = [
            CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: top),
            CGPoint(x: rect.maxX - depth, y: top + slope), CGPoint(x: rect.maxX - depth, y: bottom - slope),
            CGPoint(x: rect.maxX, y: bottom), CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY),
        ]
        let radii: [CGFloat] = [3, 5, 5, 5, 5, 3, radius, radius]
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for index in points.indices {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: radii[index])
        }
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> FolderShape { FolderShape(radius: radius, inset: inset + amount) }
}

/// A sheet of paper, optionally the top one of a loose stack.
struct PaperBackground: View {
    var radius: CGFloat = Radius.card
    var fill: Color = ColorRole.paper
    /// How far the sheets behind are turned, in degrees. 0 draws a single sheet.
    var spread: Double = 0
    var lifted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if spread > 0 {
                shape.fill(ColorRole.paperBehind)
                    .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                    .rotationEffect(.degrees(spread))
                shape.fill(ColorRole.paperBehind)
                    .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                    .rotationEffect(.degrees(-spread * 0.6))
            }
            shape.fill(fill)
                .shadow(color: .black.opacity(0.08), radius: 1, y: 0.5)
                .shadow(color: .black.opacity(lifted ? 0.16 : 0.07), radius: lifted ? 12 : 6, y: lifted ? 6 : 3)
        }
        .accessibilityHidden(true)
    }
}

/// The current place, as a folder with its papers showing at the side: a grey line, then the name.
struct FolderHeader: View {
    let kicker: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text(kicker).lfont(.display, weight: .regular).foregroundStyle(ColorRole.kicker).monospacedDigit().lineLimit(1)
            Text(title).lfont(.display).foregroundStyle(ColorRole.ink).lineLimit(1).truncationMode(.tail)
        }
        .padding(.leading, Space.l)
        .padding(.trailing, 30)
        .padding(.bottom, Space.m + 2)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .bottomLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            FolderShape()
                .fill(ColorRole.folder)
                .overlay { FolderShape().strokeBorder(ColorRole.folderEdge, lineWidth: 1) }
                .shadow(color: .black.opacity(0.12), radius: 3, x: 1, y: 1)
        }
        .background { papers }
        .padding(.trailing, 14)
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(kicker)")
        .accessibilityAddTraits(.isHeader)
    }

    private var papers: some View {
        ZStack(alignment: .trailing) {
            sheet(Sticky.lime).rotationEffect(.degrees(1.6)).padding(.top, 46).padding(.bottom, 7).offset(x: 12)
            sheet(ColorRole.paperBehind).rotationEffect(.degrees(1.1)).padding(.vertical, 3).offset(x: 11)
            sheet(ColorRole.paper).overlay(alignment: .trailing) {
                // Lines of writing, seen through the notch.
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach([13, 9, 12, 7, 11], id: \.self) { width in
                        Capsule().fill(ColorRole.kicker.opacity(0.55)).frame(width: CGFloat(width), height: 1.5)
                    }
                }
                .padding(.trailing, 9)
            }
            .padding(.vertical, 4)
            .offset(x: 6)
        }
        .accessibilityHidden(true)
    }

    private func sheet(_ fill: Color) -> some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(fill).shadow(color: .black.opacity(0.14), radius: 2, y: 1)
    }
}

/// Sticky-note colours. Notes are objects, so they keep their colours (and dark writing) in dark mode.
enum Sticky {
    static let lime = Color(nsColor: .hex(0xD3FA5E))
    static let writing = Color(nsColor: .hex(0x0A1117))

    static func color(_ color: HighlightColor) -> Color {
        switch color {
        case .yellow: Color(nsColor: .hex(0xFFE982))
        case .green: lime
        case .blue: Color(nsColor: .hex(0xC6E0F7))
        case .pink: Color(nsColor: .hex(0xF9E4DA))
        }
    }

    /// A small, steady tilt for one note: the same note always leans the same way.
    static func tilt(_ id: Int64) -> Double { [-1.4, 0.9, -0.6, 1.5, -1.0, 0.5][Int(abs(id) % 6)] }
}

extension View {
    /// A sheet of canvas-coloured surface with Laterly's text colours and tint: windows, sheets and panels.
    func canvasSurface() -> some View {
        foregroundStyle(ColorRole.ink, ColorRole.secondaryLabel, ColorRole.tertiaryLabel)
            .tint(ColorRole.accent)
            .background(ColorRole.canvas)
    }
}
