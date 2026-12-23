import Foundation

/// A stored article: structured blocks extracted from the page, never the page's own HTML.
/// The reader renders these natively, exporters write them out, and search indexes their text.
public struct ArticleContent: Codable, Hashable, Sendable {
    /// Bumped when the shape of blocks changes. A newer version than the app understands is refused.
    public static let currentVersion = 1

    public var version: Int
    public var blocks: [Block]

    public init(blocks: [Block], version: Int = ArticleContent.currentVersion) {
        self.version = version
        self.blocks = blocks
    }

    public static let empty = ArticleContent(blocks: [])

    public var isEmpty: Bool { blocks.isEmpty }
}

public struct InlineStyle: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let bold = InlineStyle(rawValue: 1 << 0)
    public static let italic = InlineStyle(rawValue: 1 << 1)
    public static let code = InlineStyle(rawValue: 1 << 2)
    public static let strikethrough = InlineStyle(rawValue: 1 << 3)
    public static let superscript = InlineStyle(rawValue: 1 << 4)
    public static let `subscript` = InlineStyle(rawValue: 1 << 5)
}

/// A run of text with one style and, optionally, a link (http, https or mailto only).
public struct InlineRun: Codable, Hashable, Sendable {
    public var text: String
    public var style: InlineStyle
    public var link: String?

    public init(_ text: String, style: InlineStyle = [], link: String? = nil) {
        self.text = text
        self.style = style
        self.link = link
    }

    enum CodingKeys: String, CodingKey { case text = "t", style = "s", link = "l" }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        style = try container.decodeIfPresent(InlineStyle.self, forKey: .style) ?? []
        link = try container.decodeIfPresent(String.self, forKey: .link)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        if !style.isEmpty { try container.encode(style, forKey: .style) }
        try container.encodeIfPresent(link, forKey: .link)
    }
}

public struct ArticleImage: Codable, Hashable, Sendable {
    /// Absolute http(s) address of the image on the web.
    public var source: String
    public var alt: String
    public var caption: [InlineRun]
    public var width: Int?
    public var height: Int?

    public init(source: String, alt: String = "", caption: [InlineRun] = [], width: Int? = nil, height: Int? = nil) {
        self.source = source
        self.alt = alt
        self.caption = caption
        self.width = width
        self.height = height
    }
}

public struct TableCell: Codable, Hashable, Sendable {
    public var runs: [InlineRun]
    public var isHeader: Bool
    public init(runs: [InlineRun], isHeader: Bool = false) {
        self.runs = runs
        self.isHeader = isHeader
    }
}

public indirect enum Block: Codable, Hashable, Sendable {
    case heading(level: Int, runs: [InlineRun])
    case paragraph(runs: [InlineRun])
    case quote(blocks: [Block])
    case list(ordered: Bool, start: Int, items: [[Block]])
    case code(text: String, language: String?)
    case image(ArticleImage)
    case table(rows: [[TableCell]])
    case rule
}

extension Array where Element == InlineRun {
    public var plainText: String { map(\.text).joined() }
}

// MARK: - Canonical text

/// One paragraph of the rendered article. The reader draws exactly these, in order, each ending with a
/// newline, so highlight offsets (UTF-16) in `ArticleContent.canonicalText` match the reader's text.
public struct TextSegment: Hashable, Sendable {
    public enum Role: Hashable, Sendable {
        case heading(level: Int)
        case paragraph
        case listItem(depth: Int)
        /// A further paragraph inside a list item (no marker).
        case listContinuation(depth: Int)
        case code(language: String?)
        case image(ArticleImage)
        case caption
        case tableCell(table: Int, row: Int, column: Int, columns: Int, header: Bool)
        case rule
    }

    public var role: Role
    /// The marker in front of a list item ("• ", "3. "), part of the text.
    public var marker: String
    public var runs: [InlineRun]
    /// How many quotes this paragraph sits in.
    public var quoteDepth: Int

    public static let attachmentCharacter = "\u{FFFC}"

    public var text: String {
        switch role {
        case .image, .rule: TextSegment.attachmentCharacter
        default: marker + runs.plainText
        }
    }
}

extension ArticleContent {
    public func segments() -> [TextSegment] {
        var output: [TextSegment] = []
        var tableCounter = 0
        func emit(_ blocks: [Block], quoteDepth: Int, listDepth: Int) {
            for block in blocks {
                switch block {
                case let .heading(level, runs):
                    output.append(TextSegment(role: .heading(level: level), marker: "", runs: runs, quoteDepth: quoteDepth))
                case let .paragraph(runs):
                    let role: TextSegment.Role = listDepth > 0 ? .listContinuation(depth: listDepth) : .paragraph
                    output.append(TextSegment(role: role, marker: "", runs: runs, quoteDepth: quoteDepth))
                case let .quote(inner):
                    emit(inner, quoteDepth: quoteDepth + 1, listDepth: listDepth)
                case let .list(ordered, start, items):
                    for (offset, item) in items.enumerated() {
                        let marker = ordered ? "\(start + offset). " : (listDepth % 2 == 0 ? "\u{2022} " : "\u{25E6} ")
                        var rest = item[...]
                        if case let .paragraph(runs)? = rest.first {
                            output.append(TextSegment(role: .listItem(depth: listDepth + 1), marker: marker, runs: runs, quoteDepth: quoteDepth))
                            rest = rest.dropFirst()
                        } else {
                            output.append(TextSegment(role: .listItem(depth: listDepth + 1), marker: marker, runs: [], quoteDepth: quoteDepth))
                        }
                        emit(Array(rest), quoteDepth: quoteDepth, listDepth: listDepth + 1)
                    }
                case let .code(text, language):
                    output.append(TextSegment(role: .code(language: language), marker: "", runs: [InlineRun(text, style: .code)], quoteDepth: quoteDepth))
                case let .image(image):
                    output.append(TextSegment(role: .image(image), marker: "", runs: [], quoteDepth: quoteDepth))
                    if !image.caption.plainText.isEmpty {
                        output.append(TextSegment(role: .caption, marker: "", runs: image.caption, quoteDepth: quoteDepth))
                    }
                case let .table(rows):
                    let columns = rows.map(\.count).max() ?? 0
                    guard columns > 0 else { continue }
                    for (rowIndex, row) in rows.enumerated() {
                        for column in 0..<columns {
                            let cell = column < row.count ? row[column] : TableCell(runs: [])
                            output.append(TextSegment(
                                role: .tableCell(table: tableCounter, row: rowIndex, column: column, columns: columns, header: cell.isHeader),
                                marker: "", runs: cell.runs, quoteDepth: quoteDepth))
                        }
                    }
                    tableCounter += 1
                case .rule:
                    output.append(TextSegment(role: .rule, marker: "", runs: [], quoteDepth: quoteDepth))
                }
            }
        }
        emit(blocks, quoteDepth: 0, listDepth: 0)
        return output
    }

    /// The exact text the reader shows: every segment followed by a newline. Highlights are ranges in it.
    public var canonicalText: String {
        segments().map { $0.text + "\n" }.joined()
    }

    /// Text for search and word counts: no attachment characters, paragraphs on their own lines.
    public var plainText: String {
        segments().compactMap { segment -> String? in
            switch segment.role {
            case .image, .rule: nil
            default: segment.text
            }
        }.joined(separator: "\n")
    }

    public var wordCount: Int { plainText.wordCount }

    public var images: [ArticleImage] {
        segments().compactMap { if case let .image(image) = $0.role { image } else { nil } }
    }

    /// The first paragraph with real text, for excerpts.
    public var firstParagraph: String? {
        for segment in segments() {
            if case .paragraph = segment.role {
                let text = segment.text.collapsingWhitespace()
                if text.count >= 40 { return text }
            }
        }
        return nil
    }

    // MARK: Storage

    /// Compact storage: JSON compressed with LZFSE.
    public func encoded() throws -> Data {
        let json = try JSONEncoder().encode(self)
        return try (json as NSData).compressed(using: .lzfse) as Data
    }

    public enum DecodingError: Error, Equatable {
        case newerFormat(Int)
        case damaged
    }

    public static func decode(_ data: Data) throws -> ArticleContent {
        let json: Data
        do {
            json = try (data as NSData).decompressed(using: .lzfse) as Data
        } catch {
            throw DecodingError.damaged
        }
        struct Header: Decodable { var version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: json) else { throw DecodingError.damaged }
        if header.version > ArticleContent.currentVersion { throw DecodingError.newerFormat(header.version) }
        do {
            return try JSONDecoder().decode(ArticleContent.self, from: json)
        } catch {
            throw DecodingError.damaged
        }
    }
}

public enum ReadingTime {
    /// Minutes at 230 words a minute, at least one.
    public static func minutes(forWords words: Int) -> Int {
        max(1, Int((Double(words) / 230).rounded(.up)))
    }
}
