import AppKit
import LaterlyCore
import SwiftUI

// Laterly's desk (docs/design-system.md): one flat grey-blue canvas with paper cards, a folder and sticky notes
// lying on it, black pill toolbars, and large tight system type in grey and near-black.

// MARK: - Colour roles

/// Every interface colour, by role. Views use these and never colour literals.
enum ColorRole {
    /// The window: one flat surface under everything.
    static let canvas = Tone(0xC3CACE, 0x1B2023).color
    static let paper = Tone(0xF0F4F7, 0x30383D).color
    /// Sheets under the top one in a stack.
    static let paperBehind = Tone(0xE3E9ED, 0x272E32).color
    static let folder = Tone(0xD2D9DC, 0x3A4348).color
    static let folderEdge = Tone(0xE6EBED, 0x525D63).color

    static let ink = Tone(0x0A1117, 0xF1F5F7, highLight: 0x000000, highDark: 0xFFFFFF).color
    static let secondaryLabel = Tone(0x444C51, 0xB0BAC0, highLight: 0x20262A, highDark: 0xDCE3E7).color
    static let tertiaryLabel = Tone(0x6F787D, 0x87929A, highLight: 0x3C4449, highDark: 0xB9C3C9).color
    /// The grey line above a title.
    static let kicker = Tone(0x60686D, 0xA3ADB3, highLight: 0x343B40, highDark: 0xCBD3D8).color
    static let separator = Tone(0xA9B1B5, 0x3D464B, highLight: 0x5B6368, highDark: 0x87929A).color
    /// Hover fills, tracks and quiet wells, on canvas and on paper.
    static let hover = Tone(system: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white.withAlphaComponent(0.1) : .black.withAlphaComponent(0.07) }).color

    /// The black toolbar pill and what sits in it.
    static let pill = Color(nsColor: .hex(0x070E14))
    static let pillEdge = Tone(0x070E14, 0x39434A).color
    static let pillInk = Color(nsColor: .hex(0xF1F5F7))
    static let pillIcon = Color(nsColor: .hex(0xB4BDC2))
    static let pillHover = Color.white.opacity(0.16)
    static let pillStar = Color(nsColor: .hex(0xFFD84A))

    /// Switches, sliders, progress and focus: ink on light, lime on dark.
    static let accent = Tone(0x0A1117, 0xC4EC4E).color
    static let success = Tone(0x1C5F31, 0x8ADF9B).color
    static let warning = Tone(0x7A4100, 0xFFBE69).color
    static let danger = Tone(0x9C1F17, 0xFF9A90).color
    static let star = Tone(0xA86B00, 0xFFD84A).color
    /// A flat panel on paper.
    static let panel = hover
}

extension TagColor {
    /// Tag colours, shown as small paper squares beside the tag's name.
    var nsColor: NSColor {
        switch self {
        case .vermilion: .hex(0xEE5B3F)
        case .cobalt: .hex(0x3D7DE0)
        case .sage: .hex(0x8CC63A)
        case .mustard: .hex(0xF5C12E)
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// The colour's name as the interface shows it (the stored value keeps its original name).
    var displayName: String {
        switch self {
        case .vermilion: "Red"
        case .cobalt: "Blue"
        case .sage: "Green"
        case .mustard: "Yellow"
        }
    }
}

// MARK: - Reader content colours

/// A content colour with Light, Dark and Increase Contrast variants, or a system colour.
struct Tone: Sendable {
    let nsColor: NSColor

    init(_ light: UInt32, _ dark: UInt32, highLight: UInt32? = nil, highDark: UInt32? = nil) {
        nsColor = NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let value: UInt32 = switch match {
            case .darkAqua?: dark
            case .accessibilityHighContrastAqua?: highLight ?? light
            case .accessibilityHighContrastDarkAqua?: highDark ?? dark
            default: light
            }
            return NSColor.hex(value)
        }
    }

    init(system: NSColor) { nsColor = system }

    var color: Color { Color(nsColor: nsColor) }
}

extension NSColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
}

extension HighlightColor {
    /// The wash behind highlighted text (content). Reader ink stays readable on all of them in both modes.
    var tone: Tone {
        switch self {
        case .yellow: Tone(0xFFE982, 0x6B5B1E, highLight: 0xF2D460, highDark: 0x80691A)
        case .green: Tone(0xD3FA5E, 0x4A5F14, highLight: 0xBDEB34, highDark: 0x2E6A3F)
        case .blue: Tone(0xC6E0F7, 0x2B4670, highLight: 0xA9C8F0, highDark: 0x2D5288)
        case .pink: Tone(0xF9D9CB, 0x6E3B2C, highLight: 0xF0B0C0, highDark: 0x7E3349)
        }
    }
}

/// Colours inside the article (code wells, rules, links), as system roles. The reader view sets the page's
/// appearance for fixed themes, so these resolve against the page rather than the window.
enum ReaderInk {
    static let well = NSColor.quaternaryLabelColor
    static let rule = NSColor.separatorColor
    static let tableBorder = NSColor.separatorColor
    static let link = Tone(0x1F5FBF, 0x8DBBFF).nsColor
    static let notice = NSColor.systemOrange
    static let quoteBar = NSColor.tertiaryLabelColor
    static let selection = Tone(0xC4D6E8, 0x46586A).nsColor
}

// MARK: - Reader themes

enum ReaderTheme: String, CaseIterable, Identifiable, Codable {
    case automatic, paper, manila, night
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Match Appearance"
        case .paper: "Paper"
        case .manila: "Manila"
        case .night: "Night"
        }
    }

    /// The page. Automatic is Laterly's own paper; the others are fixed colours the person chose.
    var page: Tone {
        switch self {
        case .automatic: Tone(0xF0F4F7, 0x30383D)
        case .paper: Tone(0xFCF9F2, 0xFCF9F2)
        case .manila: Tone(0xF0E4C8, 0xF0E4C8)
        case .night: Tone(0x171D27, 0x171D27)
        }
    }

    var ink: Tone {
        switch self {
        case .automatic: Tone(0x0A1117, 0xF1F5F7, highLight: 0x000000, highDark: 0xFFFFFF)
        case .paper, .manila: Tone(0x26282E, 0x26282E)
        case .night: Tone(0xE4DED0, 0xE4DED0)
        }
    }

    var ink2: Tone {
        switch self {
        case .automatic: Tone(0x60686D, 0xA3ADB3, highLight: 0x343B40, highDark: 0xCBD3D8)
        case .paper: Tone(0x585F6B, 0x585F6B)
        case .manila: Tone(0x4F5560, 0x4F5560)
        case .night: Tone(0xA9B2C2, 0xA9B2C2)
        }
    }

    /// Forces the highlight washes and code wells to the right mode for fixed themes.
    var appearanceName: NSAppearance.Name? {
        switch self {
        case .automatic: nil
        case .paper, .manila: .aqua
        case .night: .darkAqua
        }
    }
}

enum ReaderTypeface: String, CaseIterable, Identifiable, Codable {
    case system, bitter, charter, georgia, assistant
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .bitter: "Bitter"
        case .charter: "Charter"
        case .georgia: "Georgia"
        case .assistant: "Assistant"
        }
    }

    /// Large system type is set tight; the book faces keep their own spacing.
    func titleTracking(size: CGFloat) -> CGFloat { self == .system ? -size * 0.024 : 0 }

    func font(size: CGFloat, weight: CGFloat = 400, italic: Bool = false) -> NSFont {
        switch self {
        case .system:
            let font = NSFont.systemFont(ofSize: size, weight: weight >= 700 ? .bold : (weight >= 560 ? .semibold : (weight >= 480 ? .medium : .regular)))
            guard italic else { return font }
            return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)), size: size) ?? font
        case .bitter: return Typeface.nsFont(.bitter, size: size, weight: weight, italic: italic)
        case .assistant: return Typeface.nsFont(.assistant, size: size, weight: weight, italic: italic)
        case .charter, .georgia:
            let family = self == .charter ? "Charter" : "Georgia"
            var traits: NSFontTraitMask = []
            if weight >= 600 { traits.insert(.boldFontMask) }
            if italic { traits.insert(.italicFontMask) }
            if let font = NSFontManager.shared.font(withFamily: family, traits: traits, weight: weight >= 600 ? 9 : 5, size: size) {
                return font
            }
            return Typeface.nsFont(.bitter, size: size, weight: weight, italic: italic)
        }
    }
}

enum ReaderWidth: String, CaseIterable, Identifiable, Codable {
    case narrow, medium, wide
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Column width in points at 18 pt text; scales with the text size.
    var points: CGFloat {
        switch self {
        case .narrow: 560
        case .medium: 680
        case .wide: 840
        }
    }
}

// MARK: - Reader typefaces (bundled, content only)

/// Bitter and Assistant ship with Laterly for the reader. They are never used for interface text.
enum Typeface {
    enum Family: String {
        case bitter = "Bitter-Variable"
        case bitterItalic = "Bitter-Italic-Variable"
        case assistant = "Assistant-Variable"
    }

    /// Registers the bundled fonts for this process only.
    static func registerBundledFonts() {
        for name in ["Bitter-Variable", "Bitter-Italic-Variable", "Assistant-Variable"] {
            guard let url = fontURL(name) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// The app's bundle, or the test bundle when these files are compiled into the tests.
    static func fontURL(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "ttf") ?? Bundle(for: FontBundleToken.self).url(forResource: name, withExtension: "ttf")
    }

    nonisolated(unsafe) private static var descriptors: [Family: CTFontDescriptor] = [:]
    nonisolated(unsafe) private static var cache: [String: NSFont] = [:]
    private static let lock = NSLock()

    private static func descriptor(_ family: Family) -> CTFontDescriptor? {
        if let found = descriptors[family] { return found }
        guard let url = fontURL(family.rawValue),
              let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = list.first else { return nil }
        descriptors[family] = first
        return first
    }

    /// A bundled variable font at an exact weight (100–900). Cached: views ask for fonts on every redraw.
    static func nsFont(_ family: Family, size: CGFloat, weight: CGFloat, italic: Bool = false) -> NSFont {
        lock.lock()
        defer { lock.unlock() }
        let actual: Family = italic && family == .bitter ? .bitterItalic : family
        let key = "\(actual.rawValue)-\(size)-\(weight)"
        if let font = cache[key] { return font }
        var result: NSFont
        if let base = descriptor(actual) {
            let tag: UInt32 = 0x7767_6874 // 'wght'
            let variation = [tag as NSNumber: weight as NSNumber] as CFDictionary
            let withVariation = CTFontDescriptorCreateCopyWithAttributes(base, [kCTFontVariationAttribute: variation] as CFDictionary)
            result = CTFontCreateWithFontDescriptor(withVariation, size, nil) as NSFont
            if italic, actual == .assistant {
                result = NSFontManager.shared.convert(result, toHaveTrait: .italicFontMask)
            }
        } else {
            result = NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: (weight - 400) / 500))
        }
        cache[key] = result
        return result
    }
}

// MARK: - Interface type

/// The interface sizes, in the system font: 11 and 13 for detail, 15 for card titles, 21 for the large
/// grey-and-black pairs. Larger roles are set tight. `.lfont(_:)` applies them with the person's interface
/// text size (Settings › General).
enum TypeRole {
    case caption, captionStrong
    case body, headline
    case title3
    case display

    var size: CGFloat {
        switch self {
        case .caption, .captionStrong: 11
        case .body, .headline: 13
        case .title3: 15
        case .display: 21
        }
    }

    var weight: Font.Weight {
        switch self {
        case .caption, .body: .regular
        case .captionStrong, .headline: .medium
        case .title3, .display: .semibold
        }
    }

    var tracking: CGFloat {
        switch self {
        case .caption, .captionStrong, .body, .headline: 0
        case .title3: -0.25
        case .display: -0.55
        }
    }
}

extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = pow(10, CGFloat(places))
        return (self * factor).rounded() / factor
    }
}

/// The person's interface text size (Settings › General › Text size). 1 is the system default.
struct TextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

struct RoleFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let role: TypeRole
    var weight: Font.Weight?

    func body(content: Content) -> some View {
        content.font(.system(size: (role.size * scale).rounded(toPlaces: 1), weight: weight ?? role.weight)).tracking(role.tracking * scale)
    }
}

extension View {
    func lfont(_ role: TypeRole, weight: Font.Weight? = nil) -> some View { modifier(RoleFont(role: role, weight: weight)) }
}

// MARK: - Space, shape, metrics, motion

enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
}

enum Radius {
    static let row: CGFloat = 10
    static let card: CGFloat = 14
    static let sheet: CGFloat = 20
    static let panel: CGFloat = 14
    static let well: CGFloat = 12
    static let field: CGFloat = 10
}

enum Metrics {
    static let sidebarWidth: CGFloat = 204
    static let sidebarTopInset: CGFloat = 52
    static let sidebarSideInset: CGFloat = 12
    static let sidebarRowHeight: CGFloat = 30
    static let sidebarIconColumn: CGFloat = 18
    static let sidebarIconSize: CGFloat = 13
    static let canvasMargin: CGFloat = 22
    static let barControlHeight: CGFloat = 36
    static let barSpacing: CGFloat = 10
    static let listWidth: CGFloat = 340
    static let listWidthCompact: CGFloat = 310
    /// Room at the list's sides for shadows and turned sheets.
    static let listInset: CGFloat = 10
    static let readerMinWidth: CGFloat = 360
    static let minimumWindow = CGSize(width: 980, height: 600)
}

enum Motion {
    static let quick = Animation.easeOut(duration: 0.14)
    static let standard = Animation.spring(response: 0.28, dampingFraction: 0.86)

    /// Reduce Motion turns movement into plain changes.
    static func animation(_ base: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : base
    }
}

private final class FontBundleToken {}
