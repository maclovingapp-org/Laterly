import AppKit
import SwiftUI

/// Every interface icon, as an SF Symbol. One case per meaning, so the same action shows the same symbol
/// in the top bar, the sidebar, menus and the menu bar panel. Views use `GlyphView` or `Glyph.symbol`,
/// never a symbol name literal.
enum Glyph: String, CaseIterable {
    case search, plus, close, check, star, starFilled, archive, unarchive, tag, highlighter, note, trash, openOriginal
    case gear, chevronDown, chevronRight, chevronLeft, refresh, warning, link, clock, layoutCompact, layoutRoomy, sort
    case textSize, exportTray, importTray, inbox, stack, library, document, play, quote, bookmark, globe, keyboard
    case offline, dot, copy, filter, savedSearch, more, saveSearch, clear, reader

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .plus: "plus"
        case .close: "xmark"
        case .check: "checkmark"
        case .star: "star"
        case .starFilled: "star.fill"
        case .archive: "archivebox"
        case .unarchive: "tray.and.arrow.up"
        case .tag: "tag"
        case .highlighter: "highlighter"
        case .note: "note.text"
        case .trash: "trash"
        case .openOriginal: "safari"
        case .gear: "gearshape"
        case .chevronDown: "chevron.down"
        case .chevronRight: "chevron.right"
        case .chevronLeft: "chevron.left"
        case .refresh: "arrow.clockwise"
        case .warning: "exclamationmark.triangle"
        case .link: "link"
        case .clock: "clock"
        case .layoutCompact: "list.dash"
        case .layoutRoomy: "list.bullet.below.rectangle"
        case .sort: "arrow.up.arrow.down"
        case .textSize: "textformat.size"
        case .exportTray: "square.and.arrow.up"
        case .importTray: "square.and.arrow.down"
        case .inbox: "tray"
        case .stack: "tray.full"
        case .library: "books.vertical"
        case .document: "doc.richtext"
        case .play: "play.fill"
        case .quote: "quote.opening"
        case .bookmark: "bookmark"
        case .globe: "globe"
        case .keyboard: "keyboard"
        case .offline: "wifi.slash"
        case .dot: "circle.fill"
        case .copy: "doc.on.doc"
        case .filter: "line.3.horizontal.decrease"
        case .savedSearch: "text.magnifyingglass"
        case .more: "ellipsis"
        case .saveSearch: "plus.magnifyingglass"
        case .clear: "xmark.circle.fill"
        case .reader: "doc.plaintext"
        }
    }
}

/// Draws a glyph's symbol in the current foreground style. `size` is the symbol's point size.
struct GlyphView: View {
    let glyph: Glyph
    var size: CGFloat
    var weight: Font.Weight

    init(_ glyph: Glyph, size: CGFloat = 14, weight: Font.Weight = .regular) {
        self.glyph = glyph
        self.size = size
        self.weight = weight
    }

    var body: some View {
        Image(systemName: glyph.symbol)
            .font(.system(size: size, weight: weight))
            .accessibilityHidden(true)
    }
}

extension Glyph {
    /// A template image of the symbol for AppKit (the menu bar icon, the HUD).
    func templateImage(pointSize: CGFloat = 15, weight: NSFont.Weight = .regular, description: String? = nil) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?.withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// The menu bar icon: the bookmark symbol, as a template image so it follows the menu bar's appearance.
    static func menuBarImage() -> NSImage {
        Glyph.bookmark.templateImage(pointSize: 15, weight: .medium, description: "Laterly")
    }
}
