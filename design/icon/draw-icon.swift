// Draws Laterly's app icon: five stacked leather pockets in blues and teal, two reading-list cards tucked behind
// the front pocket, and a white bookmark on it. The leather grain is generated here too.
// Run: swiftc -O design/icon/draw-icon.swift -o /tmp/draw-icon && /tmp/draw-icon
// (writes the Icon Composer layers and the previews; an optional argument is the repo root)
import AppKit

let size: CGFloat = 1024

func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
}

struct Palette {
    /// Back to front: the colour at the lower left and at the upper right of each pocket.
    var pockets: [(NSColor, NSColor)]
    var card: NSColor
    var backCard: NSColor
    var text: NSColor
    var mark: NSColor
    var bookmark: NSColor
    var grain: CGFloat
    var rim: CGFloat
    var shadow: CGFloat
}

let light = Palette(
    pockets: [(hex(0x3A22A8), hex(0x5A35D6)), (hex(0x3F45DE), hex(0x5F6BFA)), (hex(0x2470EE), hex(0x4F9BFF)),
              (hex(0x0E93DE), hex(0x3CBDF5)), (hex(0x009C9F), hex(0x1CC9BC))],
    card: hex(0xFFFFFF), backCard: hex(0xF1F5F9), text: hex(0x0B1220), mark: hex(0x12B3AE), bookmark: hex(0xFFFFFF),
    grain: 1, rim: 0.34, shadow: 0.26)
let dark = Palette(
    pockets: [(hex(0x1F1266), hex(0x34208A)), (hex(0x24288F), hex(0x383FB0)), (hex(0x15469E), hex(0x2B66BE)),
              (hex(0x0A5E94), hex(0x1F82B4)), (hex(0x00666B), hex(0x108F88))],
    card: hex(0xE9EEF3), backCard: hex(0xC9D2DB), text: hex(0x0B1220), mark: hex(0x0B8A87), bookmark: hex(0xF4F8FA),
    grain: 0.85, rim: 0.28, shadow: 0.42)
let tinted = Palette(
    pockets: [(hex(0x2A2A2A), hex(0x363636)), (hex(0x3E3E3E), hex(0x4C4C4C)), (hex(0x545454), hex(0x646464)),
              (hex(0x6C6C6C), hex(0x7E7E7E)), (hex(0x848484), hex(0x9A9A9A))],
    card: hex(0xF4F4F4), backCard: hex(0xD2D2D2), text: hex(0x1C1C1C), mark: hex(0x6A6A6A), bookmark: hex(0xFFFFFF),
    grain: 0.85, rim: 0.3, shadow: 0.36)

// MARK: Leather grain

func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Double {
    var h = UInt32(truncatingIfNeeded: x) &* 374_761_393 &+ UInt32(truncatingIfNeeded: y) &* 668_265_263 &+ seed &* 2_246_822_519
    h = (h ^ (h >> 13)) &* 1_274_126_177
    return Double((h ^ (h >> 16)) & 0xFFFFFF) / Double(0xFFFFFF)
}

func noise(_ x: Double, _ y: Double, _ seed: UInt32) -> Double {
    let xi = Int(x.rounded(.down)), yi = Int(y.rounded(.down))
    let fx = x - Double(xi), fy = y - Double(yi)
    let u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy)
    let top = hash(xi, yi, seed) * (1 - u) + hash(xi + 1, yi, seed) * u
    let bottom = hash(xi, yi + 1, seed) * (1 - u) + hash(xi + 1, yi + 1, seed) * u
    return top * (1 - v) + bottom * v
}

/// Distance to the border between the two nearest cells: small in the creases, large on the pebbles.
func crease(_ x: Double, _ y: Double, _ seed: UInt32) -> Double {
    let xi = Int(x.rounded(.down)), yi = Int(y.rounded(.down))
    var first = 9.0, second = 9.0
    for j in -1...1 {
        for i in -1...1 {
            let dx = Double(xi + i) + hash(xi + i, yi + j, seed) - x
            let dy = Double(yi + j) + hash(xi + i, yi + j, seed &+ 7) - y
            let d = (dx * dx + dy * dy).squareRoot()
            if d < first { second = first; first = d } else if d < second { second = d }
        }
    }
    return min(1, (second - first) * 2.2)
}

/// A transparent image of highlights (white) and creases (black), lit from the upper left.
func leather(seed: UInt32) -> CGImage {
    let n = Int(size)
    var height = [Double](repeating: 0, count: n * n)
    for y in 0..<n {
        for x in 0..<n {
            let px = Double(x), py = Double(y)
            // Warp, then stretch sideways, so the creases wander like hide instead of tiling like scales.
            let wx = px + 30 * (noise(px / 70, py / 46, seed) - 0.5) + 7 * (noise(px / 17, py / 13, seed &+ 1) - 0.5)
            let wy = py + 22 * (noise(px / 64, py / 50, seed &+ 2) - 0.5) + 6 * (noise(px / 15, py / 12, seed &+ 3) - 0.5)
            let large = crease(wx / 21, wy / 11.5, seed &+ 4)
            let small = crease(wx / 9, wy / 6, seed &+ 5)
            let depth = 0.35 + 0.65 * noise(px / 120, py / 80, seed &+ 6)
            height[y * n + x] = depth * (1.5 * large + 0.75 * small) + 0.35 * noise(px / 2.6, py / 2.2, seed &+ 8)
        }
    }
    var pixels = [UInt8](repeating: 0, count: n * n * 4)
    for y in 0..<n {
        for x in 0..<n {
            let left = height[y * n + max(0, x - 1)], right = height[y * n + min(n - 1, x + 1)]
            let up = height[max(0, y - 1) * n + x], down = height[min(n - 1, y + 1) * n + x]
            let slope = (right - left) * 0.5 + (down - up) * 0.9
            let alpha = min(0.13, abs(slope) * 0.085)
            let value = slope > 0 ? alpha * 255 : 0
            let i = (y * n + x) * 4
            pixels[i] = UInt8(value); pixels[i + 1] = UInt8(value); pixels[i + 2] = UInt8(value)
            pixels[i + 3] = UInt8(alpha * 255)
        }
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

let grains = (0..<5).map { leather(seed: UInt32(11 + $0 * 31)) }

// MARK: Shapes. Everything below is in a flipped space: (0, 0) is the top left.

/// A pocket: full width, superellipse shoulders, running off the bottom of the icon.
func pocketPath(top: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let a: CGFloat = 225, b: CGFloat = 165, n: CGFloat = 2.5
    path.move(to: CGPoint(x: 0, y: size + 40))
    for step in 0...60 {
        let t = CGFloat(step) / 60 * .pi / 2
        path.addLine(to: CGPoint(x: a - a * pow(cos(t), 2 / n), y: top + b - b * pow(sin(t), 2 / n)))
    }
    for step in 0...60 {
        let t = CGFloat(60 - step) / 60 * .pi / 2
        path.addLine(to: CGPoint(x: size - a + a * pow(cos(t), 2 / n), y: top + b - b * pow(sin(t), 2 / n)))
    }
    path.addLine(to: CGPoint(x: size, y: size + 40))
    path.closeSubpath()
    return path
}

/// A bookmark ribbon with rounded corners and a notch.
func bookmarkPath(in rect: CGRect, radius: CGFloat, notch: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let points = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                  CGPoint(x: rect.midX, y: rect.maxY - notch), CGPoint(x: rect.minX, y: rect.maxY)]
    let radii = [radius, radius, radius * 0.62, radius * 0.5, radius * 0.62]
    path.move(to: CGPoint(x: rect.midX, y: rect.minY))
    for index in [1, 2, 3, 4, 0] {
        path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % 5], radius: radii[index])
    }
    path.closeSubpath()
    return path
}

func card(_ context: CGContext, origin: CGPoint, width: CGFloat, angle: CGFloat, fill: NSColor, palette: Palette, rows: [String]) {
    context.saveGState()
    context.translateBy(x: origin.x, y: origin.y)
    context.rotate(by: angle * .pi / 180)
    let path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: 520), cornerWidth: 44, cornerHeight: 44, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6), blur: 22, color: NSColor(white: 0, alpha: palette.shadow * 0.9).cgColor)
    context.addPath(path)
    context.setFillColor(fill.cgColor)
    context.fillPath()
    context.restoreGState()
    let font = NSFont.systemFont(ofSize: 42, weight: .semibold)
    for (index, row) in rows.enumerated() {
        let y = 38 + CGFloat(index) * 74
        (row as NSString).draw(at: CGPoint(x: 42, y: y), withAttributes: [.font: font, .foregroundColor: palette.text, .kern: -0.6])
        context.addPath(bookmarkPath(in: CGRect(x: width - 78, y: y + 6, width: 30, height: 42), radius: 7, notch: 11))
        context.setFillColor(palette.mark.cgColor)
        context.fillPath()
    }
    context.restoreGState()
}

func pocket(_ context: CGContext, index: Int, top: CGFloat, palette: Palette) {
    // The back pocket fills the icon; the system's own mask gives it its shoulders.
    let path = index == 0 ? CGPath(rect: CGRect(x: 0, y: 0, width: size, height: size), transform: nil) : pocketPath(top: top)
    let (low, high) = palette.pockets[index]
    if index > 0 {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 5), blur: 26, color: NSColor(white: 0, alpha: palette.shadow).cgColor)
        context.addPath(path)
        context.setFillColor(low.cgColor)
        context.fillPath()
        context.restoreGState()
    }
    context.saveGState()
    context.addPath(path)
    context.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let bottom = index == 4 ? size : top + 300
    context.drawLinearGradient(CGGradient(colorsSpace: space, colors: [high.cgColor, low.cgColor] as CFArray, locations: [0, 1])!,
                               start: CGPoint(x: size * 0.86, y: top), end: CGPoint(x: size * 0.2, y: bottom),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.saveGState()
    context.setAlpha(palette.grain)
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: 1, y: -1)
    context.draw(grains[index], in: CGRect(x: 0, y: 0, width: size, height: size))
    context.restoreGState()
    // Rolled edge: a soft band of light below the lip, then a fine bright line on it.
    if index > 0 {
        for (width, alpha) in [(CGFloat(26), palette.rim * 0.16), (14, palette.rim * 0.2), (5, palette.rim)] {
            context.addPath(path)
            context.setLineWidth(width)
            context.setStrokeColor(NSColor(white: 1, alpha: alpha).cgColor)
            context.strokePath()
        }
    }
    context.restoreGState()
}

// MARK: Composition

func render(_ palette: Palette) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    let tops: [CGFloat] = [0, 143, 287, 431, 575]
    for index in 0..<4 { pocket(context, index: index, top: tops[index], palette: palette) }
    card(context, origin: CGPoint(x: 300, y: 374), width: 254, angle: 3, fill: palette.backCard, palette: palette, rows: [])
    card(context, origin: CGPoint(x: 62, y: 346), width: 392, angle: -8, fill: palette.card, palette: palette,
         rows: ["Articles", "Recipes", "Essays"])
    pocket(context, index: 4, top: tops[4], palette: palette)
    context.setShadow(offset: CGSize(width: 0, height: -5), blur: 12, color: NSColor(white: 0, alpha: palette.shadow * 0.6).cgColor)
    context.addPath(bookmarkPath(in: CGRect(x: 734, y: 668, width: 158, height: 250), radius: 30, notch: 70))
    context.setFillColor(palette.bookmark.cgColor)
    context.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let assets = root.appendingPathComponent("App/Resources/AppIcon.icon/Assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
for (name, palette) in [("light", light), ("dark", dark), ("tinted", tinted)] {
    let data = render(palette).representation(using: .png, properties: [:])!
    try data.write(to: assets.appendingPathComponent("\(name).png"))
    if name != "tinted" { try data.write(to: root.appendingPathComponent("design/icon/preview-\(name).png")) }
}
print("Icon written")
