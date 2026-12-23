import AppKit
import LaterlyCore
import LaterlyStore

extension NSAttributedString.Key {
    /// Marks paragraphs inside quotes (value: depth) so the text view can draw the quote bars.
    static let laterlyQuote = NSAttributedString.Key("LaterlyQuoteDepth")
    /// Marks a highlight's range (value: highlight id).
    static let laterlyHighlight = NSAttributedString.Key("LaterlyHighlight")
}

/// Turns stored blocks into the reader's attributed text. The header (facts, title) comes first; the
/// article starts at `contentOffset`, and from there the string is exactly `ArticleContent.canonicalText`,
/// so highlight offsets map one to one.
struct ArticleRenderer {
    struct Style {
        var typeface: ReaderTypeface
        var size: CGFloat
        var theme: ReaderTheme
        var columnWidth: CGFloat
    }

    struct Output {
        let text: NSAttributedString
        let contentOffset: Int
        /// Attachments still waiting for their image file to load: (attachment, file URL, character index).
        let pendingImages: [(attachment: NSTextAttachment, url: URL, location: Int)]
    }

    let style: Style
    let imageURL: (String) -> URL?

    func render(title: String, facts: String, notice: String?, content: ArticleContent, highlights: [Highlight]) -> Output {
        let result = NSMutableAttributedString()
        let ink = style.theme.ink.nsColor
        let ink2 = style.theme.ink2.nsColor
        let base = style.size

        // Header
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineHeightMultiple = style.typeface == .system ? 0.98 : 1.06
        titleStyle.paragraphSpacing = base * (notice == nil ? 1.2 : 0.8)
        let factsStyle = NSMutableParagraphStyle()
        factsStyle.paragraphSpacing = base * 0.25
        result.append(NSAttributedString(string: facts + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: (base * 0.83).rounded(), weight: .medium), .foregroundColor: ink2, .paragraphStyle: factsStyle,
        ]))
        let titleSize = (base * 1.85).rounded()
        result.append(NSAttributedString(string: title + "\n", attributes: [
            .font: style.typeface.font(size: titleSize, weight: 700), .foregroundColor: ink, .paragraphStyle: titleStyle,
            .kern: style.typeface.titleTracking(size: titleSize),
        ]))
        if let notice {
            let noticeStyle = NSMutableParagraphStyle()
            noticeStyle.paragraphSpacing = base * 1.4
            let block = NSTextBlock()
            block.backgroundColor = ReaderInk.well
            block.setContentWidth(100, type: .percentageValueType)
            block.setWidth(10, type: .absoluteValueType, for: .padding)
            block.setBorderColor(ReaderInk.notice, for: .minX)
            block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
            noticeStyle.textBlocks = [block]
            result.append(NSAttributedString(string: notice + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: (base * 0.8).rounded(), weight: .medium), .foregroundColor: ink, .paragraphStyle: noticeStyle,
            ]))
        }
        let contentOffset = (result.string as NSString).length

        var pending: [(NSTextAttachment, URL, Int)] = []
        var tables: [Int: NSTextTable] = [:]
        for segment in content.segments() {
            let location = (result.string as NSString).length
            let paragraph = paragraphStyle(for: segment)
            switch segment.role {
            case let .image(image):
                let attachment = FittingAttachment()
                let width = style.columnWidth
                var size = CGSize(width: width, height: width * 0.56)
                if let w = image.width, let h = image.height, w > 0, h > 0 {
                    let scale = min(1, width / CGFloat(w))
                    size = CGSize(width: CGFloat(w) * scale, height: CGFloat(h) * scale)
                }
                attachment.attachmentCell = nil
                attachment.bounds = CGRect(origin: .zero, size: size)
                if let url = imageURL(image.source) {
                    attachment.image = ArticleRenderer.placeholder(size: size, text: nil)
                    pending.append((attachment, url, location))
                } else {
                    let label = image.alt.isEmpty ? "Image not stored" : "Image not stored: \(image.alt)"
                    let placeholderSize = CGSize(width: width, height: min(size.height, 90))
                    attachment.image = ArticleRenderer.placeholder(size: placeholderSize, text: label)
                    attachment.bounds = CGRect(origin: .zero, size: placeholderSize)
                }
                let string = NSMutableAttributedString(attachment: attachment)
                string.append(NSAttributedString(string: "\n"))
                string.addAttributes([.paragraphStyle: paragraph, .font: bodyFont(), .toolTip: image.alt], range: NSRange(location: 0, length: string.length))
                result.append(string)
            case .rule:
                let attachment = NSTextAttachment()
                let size = CGSize(width: style.columnWidth, height: base * 1.4)
                attachment.image = ArticleRenderer.ruleImage(size: size, color: ReaderInk.rule)
                attachment.bounds = CGRect(origin: .zero, size: size)
                let string = NSMutableAttributedString(attachment: attachment)
                string.append(NSAttributedString(string: "\n"))
                string.addAttributes([.paragraphStyle: paragraph, .font: bodyFont()], range: NSRange(location: 0, length: string.length))
                result.append(string)
            case let .tableCell(table, row, column, columns, header):
                let textTable = tables[table] ?? {
                    let made = NSTextTable()
                    made.numberOfColumns = columns
                    made.layoutAlgorithm = .automaticLayoutAlgorithm
                    made.collapsesBorders = true
                    made.setContentWidth(100, type: .percentageValueType)
                    tables[table] = made
                    return made
                }()
                let block = NSTextTableBlock(table: textTable, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setBorderColor(ReaderInk.rule)
                block.setWidth(6, type: .absoluteValueType, for: .padding)
                if header { block.backgroundColor = ReaderInk.well }
                let cellStyle = NSMutableParagraphStyle()
                cellStyle.textBlocks = [block]
                cellStyle.lineHeightMultiple = 1.2
                let font = header ? style.typeface.font(size: base * 0.85, weight: 650) : style.typeface.font(size: base * 0.85)
                append(segment, to: result, paragraph: cellStyle, font: font, color: ink)
            default:
                append(segment, to: result, paragraph: paragraph, font: font(for: segment), color: color(for: segment, ink: ink, ink2: ink2))
            }
            if segment.quoteDepth > 0 {
                let range = NSRange(location: location, length: (result.string as NSString).length - location)
                result.addAttribute(.laterlyQuote, value: segment.quoteDepth, range: range)
            }
        }

        // Highlights
        let full = result.string as NSString
        let canonical = full.substring(from: contentOffset)
        for highlight in highlights {
            guard let range = highlight.anchor.resolve(in: canonical) else { continue }
            let shifted = NSRange(location: range.location + contentOffset, length: range.length)
            guard NSMaxRange(shifted) <= full.length else { continue }
            result.addAttribute(.backgroundColor, value: highlight.color.tone.nsColor, range: shifted)
            result.addAttribute(.laterlyHighlight, value: highlight.id, range: shifted)
            if let note = highlight.note, !note.isEmpty {
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue, range: shifted)
                result.addAttribute(.underlineColor, value: ink2, range: shifted)
                result.addAttribute(.toolTip, value: "Note: \(note)", range: shifted)
            }
        }
        return Output(text: result, contentOffset: contentOffset, pendingImages: pending)
    }

    // MARK: Pieces

    private func bodyFont() -> NSFont { style.typeface.font(size: style.size) }

    private func font(for segment: TextSegment) -> NSFont {
        let base = style.size
        switch segment.role {
        case let .heading(level):
            let scale: CGFloat = level <= 2 ? 1.3 : (level == 3 ? 1.14 : 1.03)
            return style.typeface.font(size: (base * scale).rounded(), weight: 650)
        case .caption:
            return style.typeface.font(size: (base * 0.8).rounded(), italic: true)
        case .code:
            return NSFont(name: "Menlo", size: (base * 0.78).rounded()) ?? NSFont.userFixedPitchFont(ofSize: base * 0.78)!
        default:
            return style.typeface.font(size: base, italic: segment.quoteDepth > 0 && style.typeface == .assistant)
        }
    }

    private func color(for segment: TextSegment, ink: NSColor, ink2: NSColor) -> NSColor {
        switch segment.role {
        case .caption: ink2
        default: segment.quoteDepth > 0 ? ink2 : ink
        }
    }

    private func paragraphStyle(for segment: TextSegment) -> NSParagraphStyle {
        let base = style.size
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.42
        paragraph.paragraphSpacing = base * 0.85
        let quoteIndent = CGFloat(segment.quoteDepth) * base * 1.3
        paragraph.headIndent = quoteIndent
        paragraph.firstLineHeadIndent = quoteIndent
        switch segment.role {
        case .heading:
            paragraph.lineHeightMultiple = 1.15
            paragraph.paragraphSpacingBefore = base * 0.9
            paragraph.paragraphSpacing = base * 0.45
        case let .listItem(depth):
            let marker = (segment.marker as NSString).size(withAttributes: [.font: bodyFont()]).width
            let indent = quoteIndent + CGFloat(depth) * base * 1.5
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent - marker
            paragraph.paragraphSpacing = base * 0.35
        case let .listContinuation(depth):
            paragraph.headIndent = quoteIndent + CGFloat(depth) * base * 1.5
            paragraph.firstLineHeadIndent = paragraph.headIndent
        case .code:
            paragraph.lineHeightMultiple = 1.25
            let block = NSTextBlock()
            block.backgroundColor = ReaderInk.well
            block.setContentWidth(100, type: .percentageValueType)
            block.setWidth(12, type: .absoluteValueType, for: .padding)
            paragraph.textBlocks = [block]
            paragraph.paragraphSpacing = base * 0.9
        case .image, .rule:
            paragraph.alignment = .center
            paragraph.lineHeightMultiple = 1
            paragraph.paragraphSpacing = base * 0.5
            paragraph.paragraphSpacingBefore = base * 0.3
        case .caption:
            paragraph.alignment = .center
            paragraph.lineHeightMultiple = 1.2
            paragraph.paragraphSpacing = base * 1.1
        default:
            break
        }
        return paragraph
    }

    private func append(_ segment: TextSegment, to result: NSMutableAttributedString, paragraph: NSParagraphStyle, font: NSFont, color: NSColor) {
        let start = (result.string as NSString).length
        if !segment.marker.isEmpty {
            result.append(NSAttributedString(string: segment.marker, attributes: [.font: font, .foregroundColor: style.theme.ink2.nsColor]))
        }
        for run in segment.runs {
            var attributes: [NSAttributedString.Key: Any] = [.font: runFont(run.style, base: font), .foregroundColor: color]
            if run.style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if run.style.contains(.superscript) { attributes[.baselineOffset] = font.pointSize * 0.35 }
            if run.style.contains(.subscript) { attributes[.baselineOffset] = -font.pointSize * 0.2 }
            if run.style.contains(.code), !isCode(segment) {
                attributes[.backgroundColor] = ReaderInk.well
            }
            if let link = run.link, let url = URL(string: link) {
                attributes[.link] = url
                attributes[.foregroundColor] = ReaderInk.link
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.underlineColor] = ReaderInk.link.withAlphaComponent(0.45)
                attributes[.toolTip] = link
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        result.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: (result.string as NSString).length - start))
    }

    private func isCode(_ segment: TextSegment) -> Bool {
        if case .code = segment.role { return true }
        return false
    }

    private func runFont(_ inline: InlineStyle, base: NSFont) -> NSFont {
        var font = base
        if inline.contains(.code), !(base.fontName.hasPrefix("Menlo")) {
            font = NSFont(name: "Menlo", size: base.pointSize * 0.86) ?? base
        } else if inline.contains(.bold) || inline.contains(.italic) {
            let weight: CGFloat = inline.contains(.bold) ? 680 : 400
            font = style.typeface.font(size: base.pointSize, weight: weight, italic: inline.contains(.italic))
        }
        if inline.contains(.superscript) || inline.contains(.subscript) {
            font = NSFontManager.shared.convert(font, toSize: font.pointSize * 0.72)
        }
        return font
    }

    /// A picture with soft corners, like the other things on the page. Small ones (icons, formulas) stay square.
    static func rounded(_ image: NSImage, size: CGSize) -> NSImage {
        guard min(size.width, size.height) >= 80 else { return image }
        return NSImage(size: size, flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).addClip()
            image.draw(in: rect)
            return true
        }
    }

    static func placeholder(size: CGSize, text: String?) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            ReaderInk.well.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).fill()
            if let text {
                ReaderInk.tableBorder.setStroke()
                let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                border.setLineDash([4, 3], count: 2, phase: 0)
                border.stroke()
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: Typeface.nsFont(.assistant, size: 13, weight: 520), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
                ]
                let bounds = rect.insetBy(dx: 16, dy: 0)
                let height = (text as NSString).boundingRect(with: bounds.size, options: [.usesLineFragmentOrigin], attributes: attributes).height
                (text as NSString).draw(in: NSRect(x: bounds.minX, y: rect.midY - height / 2, width: bounds.width, height: height), withAttributes: attributes)
            }
            return true
        }
    }

    static func ruleImage(size: CGSize, color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSRect(x: rect.midX - rect.width * 0.15, y: rect.midY, width: rect.width * 0.3, height: 1).fill()
            return true
        }
    }
}

/// A picture that never grows wider than its line, so a narrow reader scales it instead of cutting it off.
final class FittingAttachment: NSTextAttachment {
    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: NSRect,
                                   glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        let room = lineFrag.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        guard bounds.width > room, room > 0 else { return bounds }
        return NSRect(x: bounds.minX, y: bounds.minY, width: room, height: bounds.height * room / bounds.width)
    }
}
