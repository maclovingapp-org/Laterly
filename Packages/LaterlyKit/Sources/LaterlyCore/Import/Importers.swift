import Foundation

/// One link read from another service's export file.
public struct ImportedLink: Sendable, Equatable {
    public var url: URL
    public var title: String?
    public var savedAt: Date?
    public var tags: [String]
    public var isArchived: Bool
    public var isStarred: Bool

    public init(url: URL, title: String? = nil, savedAt: Date? = nil, tags: [String] = [], isArchived: Bool = false, isStarred: Bool = false) {
        self.url = url
        self.title = title
        self.savedAt = savedAt
        self.tags = tags
        self.isArchived = isArchived
        self.isStarred = isStarred
    }
}

public enum ImportFormat: String, Sendable, CaseIterable {
    case pocketCSV, pocketHTML, instapaperCSV, raindropCSV, bookmarksHTML, laterlyCSV, plainText

    public var title: String {
        switch self {
        case .pocketCSV, .pocketHTML: "Pocket"
        case .instapaperCSV: "Instapaper"
        case .raindropCSV: "Raindrop"
        case .bookmarksHTML: "Browser bookmarks"
        case .laterlyCSV: "Laterly"
        case .plainText: "List of links"
        }
    }
}

public struct ImportResult: Sendable {
    public var format: ImportFormat
    public var links: [ImportedLink]
    /// Rows that had no usable web address.
    public var skipped: Int
}

public enum ImportError: Error, Equatable, LocalizedError {
    case unrecognized
    case empty
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .unrecognized: "Laterly doesn't recognise this file. Choose an export from Pocket, Instapaper or Raindrop, or a bookmarks file."
        case .empty: "This file has no links in it."
        case .unreadable: "This file couldn't be read. It may be damaged."
        }
    }
}

/// Reads exports from Pocket (CSV, the older HTML, or the ZIP Pocket sent when it closed), Instapaper (CSV),
/// Raindrop (CSV or HTML), browser bookmark files (Netscape HTML from Safari, Chrome, Firefox, Arc, Edge),
/// Laterly's own CSV, and plain lists of links.
public enum Importer {
    public static func read(fileAt url: URL) throws -> ImportResult {
        let data: Data
        do { data = try Data(contentsOf: url, options: [.mappedIfSafe]) } catch { throw ImportError.unreadable }
        if data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]) {
            return try readZip(data)
        }
        return try read(data: data, filename: url.lastPathComponent)
    }

    public static func read(data: Data, filename: String = "") throws -> ImportResult {
        let text = HTMLParser.decode(data)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.empty }
        guard let format = detect(text, filename: filename) else { throw ImportError.unrecognized }
        let result = try parse(text, format: format)
        guard !result.links.isEmpty else { throw ImportError.empty }
        return result
    }

    static func readZip(_ data: Data) throws -> ImportResult {
        let zip: ZipReader
        do { zip = try ZipReader(data: data) } catch { throw ImportError.unreadable }
        var links: [ImportedLink] = []
        var skipped = 0
        var format: ImportFormat?
        // Small files can unpack to a great deal; a real export is a few megabytes.
        var budget = 256 * 1024 * 1024
        for entry in zip.entries where !entry.name.hasPrefix("__MACOSX") {
            let lower = entry.name.lowercased()
            guard lower.hasSuffix(".csv") || lower.hasSuffix(".html") || lower.hasSuffix(".htm") else { continue }
            guard let bytes = try? zip.extract(entry) else { continue }
            budget -= bytes.count
            guard budget >= 0 else { throw ImportError.unreadable }
            if let part = try? read(data: bytes, filename: entry.name) {
                links += part.links
                skipped += part.skipped
                format = format ?? part.format
            }
        }
        guard let format, !links.isEmpty else { throw ImportError.empty }
        return ImportResult(format: format, links: links, skipped: skipped)
    }

    public static func detect(_ text: String, filename: String = "") -> ImportFormat? {
        let head = String(text.prefix(4000)).lowercased()
        if head.contains("netscape-bookmark-file") || head.contains("<dl><p>") || head.contains("<dt><a ") {
            return .bookmarksHTML
        }
        if head.contains("<!doctype html") || head.contains("<html") || head.contains("<ul>") {
            if head.contains("time_added") || head.contains("pocket") { return .pocketHTML }
            if head.contains("<a ") { return .bookmarksHTML }
        }
        let firstLine = head.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let headers = CSV.parse(firstLine).first?.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? []
        if headers.contains("url") {
            if headers.contains("laterly_id") || (headers.contains("saved") && headers.contains("reading_minutes")) { return .laterlyCSV }
            if headers.contains("time_added") || headers.contains("status") && headers.contains("tags") && headers.contains("title") && !headers.contains("folder") {
                return .pocketCSV
            }
            if headers.contains("folder"), headers.contains("timestamp") || headers.contains("selection") { return .instapaperCSV }
            if headers.contains("folder"), headers.contains("created") || headers.contains("excerpt") || headers.contains("cover") { return .raindropCSV }
            return .pocketCSV
        }
        if !LinkCleaner.links(in: String(text.prefix(20000))).isEmpty { return .plainText }
        return nil
    }

    public static func parse(_ text: String, format: ImportFormat) throws -> ImportResult {
        switch format {
        case .pocketCSV, .instapaperCSV, .raindropCSV, .laterlyCSV:
            return parseCSV(text, format: format)
        case .pocketHTML:
            return parsePocketHTML(text)
        case .bookmarksHTML:
            return parseBookmarks(text)
        case .plainText:
            let links = LinkCleaner.links(in: text).map { ImportedLink(url: $0) }
            return ImportResult(format: .plainText, links: links, skipped: 0)
        }
    }

    // MARK: CSV services

    static func parseCSV(_ text: String, format: ImportFormat) -> ImportResult {
        var rows = CSV.parse(text)
        guard !rows.isEmpty else { return ImportResult(format: format, links: [], skipped: 0) }
        let header = rows.removeFirst().map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ names: String...) -> Int? { names.lazy.compactMap { header.firstIndex(of: $0) }.first }
        let urlColumn = column("url", "link")
        let titleColumn = column("title", "name")
        let tagsColumn = column("tags", "tag")
        let dateColumn = column("time_added", "timestamp", "created", "saved", "date_added")
        let statusColumn = column("status")
        let folderColumn = column("folder")
        let favoriteColumn = column("favorite", "starred", "favorited")
        var links: [ImportedLink] = []
        var skipped = 0
        for row in rows {
            func value(_ index: Int?) -> String? {
                guard let index, index < row.count else { return nil }
                let trimmed = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard let raw = value(urlColumn), let parsed = LinkCleaner.parse(raw), let url = LinkCleaner.clean(parsed) else {
                if !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { skipped += 1 }
                continue
            }
            var link = ImportedLink(url: url, title: value(titleColumn).map { format == .laterlyCSV ? CSV.unguarded($0) : $0 })
            if link.title == link.url.absoluteString { link.title = nil }
            link.savedAt = value(dateColumn).flatMap(parseImportDate)
            link.tags = splitTags(value(tagsColumn).map { format == .laterlyCSV ? CSV.unguarded($0) : $0 }, format: format)
            switch format {
            case .pocketCSV:
                link.isArchived = value(statusColumn)?.lowercased() == "archive"
                link.isStarred = value(favoriteColumn).map(isTrue) ?? false
            case .instapaperCSV:
                let folder = value(folderColumn) ?? "Unread"
                switch folder.lowercased() {
                case "unread": break
                case "archive": link.isArchived = true
                case "starred": link.isStarred = true
                default: link.tags.append(folder)
                }
            case .raindropCSV:
                link.isStarred = value(favoriteColumn).map(isTrue) ?? false
                if let folder = value(folderColumn), !["unsorted", "unsorted bookmarks"].contains(folder.lowercased()) {
                    link.tags.append(folder.split(separator: "/").last.map(String.init) ?? folder)
                }
                link.isArchived = true
            case .laterlyCSV:
                link.isArchived = value(statusColumn)?.lowercased() == "archive"
                link.isStarred = value(favoriteColumn).map(isTrue) ?? false
            default:
                break
            }
            link.tags = normalizedTags(link.tags)
            links.append(link)
        }
        return ImportResult(format: format, links: links, skipped: skipped)
    }

    static func isTrue(_ value: String) -> Bool {
        ["true", "1", "yes", "y", "starred"].contains(value.lowercased())
    }

    static func splitTags(_ value: String?, format: ImportFormat) -> [String] {
        guard var value, !value.isEmpty else { return [] }
        // Instapaper writes tags as a JSON array.
        if value.hasPrefix("["), let data = value.data(using: .utf8), let array = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            return array.compactMap { item in
                if let name = item as? String { return name }
                if let object = item as? [String: Any] { return object["name"] as? String }
                return nil
            }
        }
        value = value.replacingOccurrences(of: "|", with: ",")
        return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let clean = tag.collapsingWhitespace().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard !clean.isEmpty, clean.count <= 60 else { continue }
            if seen.insert(clean.lowercased()).inserted { result.append(clean) }
        }
        return result
    }

    static func parseImportDate(_ value: String) -> Date? {
        if let seconds = Double(value), seconds > 100_000_000 {
            return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
        }
        return DateParsing.parse(value)
    }

    // MARK: HTML exports

    static func parsePocketHTML(_ text: String) -> ImportResult {
        let document = HTMLParser.parse(text)
        var links: [ImportedLink] = []
        var skipped = 0
        var archived = false
        // Pocket's file: <h1>Unread</h1><ul>…</ul><h1>Read Archive</h1><ul>…</ul>.
        func walk(_ node: HTMLNode) {
            for child in node.children where child.isElement {
                if child.tag == "h1" {
                    archived = child.normalizedText.lowercased().contains("archive")
                } else if child.tag == "a" {
                    guard let href = child.attribute("href"), let parsed = LinkCleaner.parse(href), let url = LinkCleaner.clean(parsed) else {
                        skipped += 1
                        continue
                    }
                    var link = ImportedLink(url: url, title: child.normalizedText.isEmpty ? nil : child.normalizedText)
                    if link.title == href { link.title = nil }
                    link.savedAt = child.attribute("time_added").flatMap(parseImportDate)
                    link.tags = normalizedTags(splitTags(child.attribute("tags"), format: .pocketHTML))
                    link.isArchived = archived
                    links.append(link)
                } else {
                    walk(child)
                }
            }
        }
        walk(document)
        return ImportResult(format: .pocketHTML, links: links, skipped: skipped)
    }

    static let rootFolders: Set<String> = [
        "bookmarks", "bookmarks bar", "bookmarks menu", "bookmarks toolbar", "other bookmarks", "favorites", "favourites",
        "mobile bookmarks", "favorites bar", "reading list", "imported", "toolbar", "menu", "unsorted",
    ]

    static func parseBookmarks(_ text: String) -> ImportResult {
        let document = HTMLParser.parse(text)
        var links: [ImportedLink] = []
        var skipped = 0
        // Folders are <dt><h3>Name</h3><dl>…</dl>. The parser nests the <dl> inside the <dt> or after it,
        // so track the folder by walking with the last heading seen at each level.
        func walk(_ node: HTMLNode, folders: [String]) {
            var currentFolder: String?
            for child in node.children where child.isElement {
                switch child.tag {
                case "h3":
                    currentFolder = child.normalizedText
                case "dl":
                    walk(child, folders: folders + [currentFolder].compactMap { $0 })
                    currentFolder = nil
                case "a":
                    guard let href = child.attribute("href"), let parsed = LinkCleaner.parse(href), let url = LinkCleaner.clean(parsed) else {
                        if child.attribute("href")?.hasPrefix("place:") == false { skipped += 1 }
                        continue
                    }
                    var link = ImportedLink(url: url, title: child.normalizedText.isEmpty ? nil : child.normalizedText)
                    link.savedAt = child.attribute("add_date").flatMap(parseImportDate)
                    var tags = splitTags(child.attribute("tags"), format: .bookmarksHTML)
                    if let folder = folders.last(where: { !rootFolders.contains($0.lowercased()) }) { tags.append(folder) }
                    link.tags = normalizedTags(tags)
                    link.isArchived = true
                    link.isStarred = child.attribute("data-starred") == "1"
                    if child.attribute("toread") == "1" { link.isArchived = false }
                    links.append(link)
                case "dt", "p", "dd", "div", "body", "html":
                    // Pass the folder down: <dt><h3>…</h3><dl>…</dl></dt>.
                    var inner: [String] = folders
                    if let folder = currentFolder { inner.append(folder) }
                    walk(child, folders: child.tag == "dt" ? folders : inner)
                default:
                    walk(child, folders: folders)
                }
            }
        }
        walk(document, folders: [])
        return ImportResult(format: .bookmarksHTML, links: links, skipped: skipped)
    }
}

/// RFC 4180 CSV: quoted fields, doubled quotes, commas and line breaks inside quotes.
public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar?
        func nextScalar() -> Unicode.Scalar? {
            if let value = pending { pending = nil; return value }
            return iterator.next()
        }
        while let scalar = nextScalar() {
            if inQuotes {
                if scalar == "\"" {
                    if let following = iterator.next() {
                        if following == "\"" { field.unicodeScalars.append("\"") } else { inQuotes = false; pending = following }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"" where field.isEmpty:
                inQuotes = true
            case ",":
                row.append(field)
                field = ""
            case "\r":
                break
            case "\n":
                row.append(field)
                field = ""
                rows.append(row)
                row = []
            case "\u{FEFF}":
                break
            default:
                field.unicodeScalars.append(scalar)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    /// Titles and texts come from web pages. A spreadsheet runs a cell that starts like a formula, so those get
    /// a leading apostrophe, which `unguarded` takes off again when Laterly reads its own file.
    static func guarded(_ value: String) -> String {
        guard let first = value.unicodeScalars.first else { return value }
        return "=+-@\t\r".unicodeScalars.contains(first) ? "'" + value : value
    }

    static func unguarded(_ value: String) -> String {
        guard value.hasPrefix("'"), let second = value.unicodeScalars.dropFirst().first,
              "=+-@\t\r".unicodeScalars.contains(second) else { return value }
        return String(value.dropFirst())
    }

    public static func escape(_ value: String) -> String {
        // Unicode scalars, because Swift reads "\r\n" as one character that equals neither of its halves.
        if value.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    public static func row(_ values: [String]) -> String {
        values.map(escape).joined(separator: ",")
    }
}
