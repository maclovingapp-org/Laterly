import AppKit
import Testing
import LaterlyCore
import LaterlyStore
import SwiftUI

@MainActor
@Suite("Reader")
struct ReaderTests {
    let content = ArticleContent(blocks: [
        .heading(level: 2, runs: [InlineRun("Start")]),
        .paragraph(runs: [InlineRun("Hello "), InlineRun("world", style: .bold, link: "https://example.com"), InlineRun(" with "), InlineRun("code", style: .code)]),
        .quote(blocks: [.paragraph(runs: [InlineRun("A quoted line.")])]),
        .list(ordered: true, start: 3, items: [[.paragraph(runs: [InlineRun("three")]), .list(ordered: false, start: 1, items: [[.paragraph(runs: [InlineRun("nested")])]])], [.paragraph(runs: [InlineRun("four")])]]),
        .image(ArticleImage(source: "https://example.com/a.jpg", alt: "A", caption: [InlineRun("Caption")], width: 1200, height: 800)),
        .table(rows: [[TableCell(runs: [InlineRun("h")], isHeader: true), TableCell(runs: [InlineRun("i")], isHeader: true)], [TableCell(runs: [InlineRun("1")]), TableCell(runs: [InlineRun("2")])]]),
        .code(text: "let x = 1\nprint(x)", language: "swift"),
        .rule,
        .paragraph(runs: [InlineRun("Line one\u{2028}line two")]),
    ])

    func render(highlights: [Highlight] = [], theme: ReaderTheme = .paper) -> ArticleRenderer.Output {
        Typeface.registerBundledFonts()
        let renderer = ArticleRenderer(style: .init(typeface: .bitter, size: 18, theme: theme, columnWidth: 600)) { _ in nil }
        return renderer.render(title: "Title", facts: "Site", notice: "Only the opening.", content: content, highlights: highlights)
    }

    @Test("The rendered article is exactly the canonical text, so highlight offsets line up")
    func renderedTextMatchesCanonical() {
        let output = render()
        let rendered = (output.text.string as NSString).substring(from: output.contentOffset)
        #expect(rendered == content.canonicalText)
    }

    @Test("Highlights land on their words and carry their notes")
    func highlightsRender() throws {
        let canonical = content.canonicalText
        let range = (canonical as NSString).range(of: "quoted line")
        let anchor = try #require(HighlightAnchor.make(range: range, in: canonical))
        let highlight = Highlight(id: 9, linkId: 1, anchor: anchor, color: .green, note: "a note", createdAt: Date())
        let output = render(highlights: [highlight])
        var effective = NSRange()
        let value = output.text.attribute(.laterlyHighlight, at: output.contentOffset + range.location, effectiveRange: &effective)
        #expect(value as? Int64 == 9)
        #expect((output.text.string as NSString).substring(with: effective) == "quoted line")
        #expect(output.text.attribute(.toolTip, at: effective.location, effectiveRange: nil) as? String == "Note: a note")
    }

    @Test("Links are kept and point at the web")
    func links() {
        let output = render()
        let index = (output.text.string as NSString).range(of: "world").location
        #expect((output.text.attribute(.link, at: index, effectiveRange: nil) as? URL)?.absoluteString == "https://example.com")
    }

    @Test("Bundled fonts load")
    func fonts() {
        Typeface.registerBundledFonts()
        #expect(Typeface.nsFont(.bitter, size: 14, weight: 400).familyName == "Bitter")
        #expect(Typeface.nsFont(.assistant, size: 14, weight: 400).familyName == "Assistant")
    }
}

/// The interface's icons are SF Symbols: every one must exist on macOS 26, or a button would show nothing.
@MainActor
@Suite("Symbols")
struct SymbolTests {
    @Test("Every glyph maps to an SF Symbol that exists")
    func symbolsExist() {
        let missing = Glyph.allCases.filter { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) == nil }
        #expect(missing.isEmpty, "Missing symbols: \(missing.map(\.symbol))")
    }

    @Test("The menu bar icon is a template image, so it follows the menu bar's appearance")
    func menuBarIcon() {
        let image = Glyph.menuBarImage()
        #expect(image.isTemplate)
        #expect(image.size.width > 0)
    }
}

/// Reader content colours: the automatic page follows the system, and reader ink stays readable on every
/// highlight wash.
@MainActor
@Suite("Reader colours")
struct ReaderColourTests {
    func luminance(_ color: NSColor) -> Double {
        let rgb = color.usingColorSpace(.sRGB)!
        func channel(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
    }

    func ratio(_ a: NSColor, _ b: NSColor) -> Double {
        let (l1, l2) = (luminance(a), luminance(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    func resolve(_ color: NSColor, _ appearance: NSAppearance.Name) -> NSColor {
        var resolved = NSColor.black
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)!
        }
        return resolved
    }

    @Test("Match Appearance uses Laterly's paper and ink")
    func automaticIsSystem() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            #expect(resolve(ReaderTheme.automatic.page.nsColor, appearance) == resolve(NSColor(ColorRole.paper), appearance))
            #expect(resolve(ReaderTheme.automatic.ink.nsColor, appearance) == resolve(NSColor(ColorRole.ink), appearance))
        }
    }

    @Test("Interface text reaches 4.5:1 on the canvas, paper, folder and pill, and writing on every sticky note")
    func interfaceContrast() {
        var failures: [String] = []
        for appearance in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            func check(_ name: String, _ text: Color, on surfaces: [(String, Color)], atLeast minimum: Double = 4.5) {
                for (surface, color) in surfaces {
                    let value = ratio(resolve(NSColor(text), appearance), resolve(NSColor(color), appearance))
                    if value < minimum { failures.append("\(name) on \(surface) in \(appearance.rawValue): \(value)") }
                }
            }
            let canvas = ("canvas", ColorRole.canvas), paper = ("paper", ColorRole.paper), folder = ("folder", ColorRole.folder)
            check("ink", ColorRole.ink, on: [canvas, paper, folder])
            check("secondary", ColorRole.secondaryLabel, on: [canvas, paper, folder])
            check("kicker", ColorRole.kicker, on: [paper])
            check("kicker (21 pt)", ColorRole.kicker, on: [folder], atLeast: 3)
            check("warning", ColorRole.warning, on: [canvas, paper])
            check("danger", ColorRole.danger, on: [canvas, paper])
            check("success", ColorRole.success, on: [canvas, paper])
            check("star", ColorRole.star, on: [paper], atLeast: 3)
            check("pill icon", ColorRole.pillIcon, on: [("pill", ColorRole.pill)])
        }
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test("Reader text reaches 4.5:1 on every page and every highlight wash")
    func readerContrast() {
        var failures: [String] = []
        for appearance in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            for theme in ReaderTheme.allCases {
                let page = resolve(theme.page.nsColor, theme.appearanceName ?? appearance)
                let ink = resolve(theme.ink.nsColor, theme.appearanceName ?? appearance)
                if ratio(ink, page) < 4.5 { failures.append("\(theme.title) text in \(appearance.rawValue)") }
            }
            let ink = resolve(ReaderTheme.automatic.ink.nsColor, appearance)
            for color in HighlightColor.allCases {
                let wash = resolve(color.tone.nsColor, appearance)
                if ratio(ink, wash) < 4.5 { failures.append("ink on \(color.name) in \(appearance.rawValue)") }
            }
        }
        #expect(failures.isEmpty, "\(failures)")
    }
}
