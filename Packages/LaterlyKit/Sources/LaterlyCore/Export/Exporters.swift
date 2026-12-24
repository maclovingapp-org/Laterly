import Foundation

/// Everything an exporter needs about one saved link.
public struct ExportItem: Sendable {
    public var id: Int64
    public var url: String
    public var title: String
    public var siteName: String?
    public var author: String?
    public var savedAt: Date
    public var publishedAt: Date?
    public var tags: [String]
    public var isArchived: Bool
    public var isStarred: Bool
    public var readingMinutes: Int?
    public var excerpt: String?
    public var content: ArticleContent?
    public var highlights: [ExportHighlight]

    public init(id: Int64, url: String, title: String, siteName: String? = nil, author: String? = nil, savedAt: Date,
                publishedAt: Date? = nil, tags: [String] = [], isArchived: Bool = false, isStarred: Bool = false,
                readingMinutes: Int? = nil, excerpt: String? = nil, content: ArticleContent? = nil, highlights: [ExportHighlight] = []) {
        self.id = id
        self.url = url
        self.title = title
        self.siteName = siteName
        self.author = author
        self.savedAt = savedAt
        self.publishedAt = publishedAt
        self.tags = tags
        self.isArchived = isArchived
        self.isStarred = isStarred
        self.readingMinutes = readingMinutes
        self.excerpt = excerpt
        self.content = content
        self.highlights = highlights
    }
}

public struct ExportHighlight: Sendable, Equatable {
    public var quote: String
    public var note: String?
    public var color: HighlightColor
    public var createdAt: Date

    public init(quote: String, note: String?, color: HighlightColor, createdAt: Date) {
        self.quote = quote
        self.note = note
        self.color = color
        self.createdAt = createdAt
    }
}

public enum ExportWriters {
    static func iso(_ date: Date) -> String { date.formatted(.iso8601) }

    // MARK: CSV

    public static let csvHeader = ["url", "title", "site", "author", "saved", "published", "tags", "status", "starred", "reading_minutes", "excerpt", "laterly_id"]

    public static func csv(_ items: [ExportItem]) -> String {
        var lines = [CSV.row(csvHeader)]
        for item in items {
            lines.append(CSV.row([
                item.url, CSV.guarded(item.title), CSV.guarded(item.siteName ?? ""), CSV.guarded(item.author ?? ""), iso(item.savedAt), item.publishedAt.map(iso) ?? "",
                CSV.guarded(item.tags.joined(separator: "|")), item.isArchived ? "archive" : "unread", item.isStarred ? "true" : "false",
                item.readingMinutes.map(String.init) ?? "", CSV.guarded(item.excerpt ?? ""), String(item.id),
            ]))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Bookmarks HTML (Netscape format: opens in any browser and imports into most apps)

    public static func bookmarksHTML(_ items: [ExportItem], title: String = "Laterly") -> String {
        var html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- Exported from Laterly. -->
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>\(escape(title))</TITLE>
        <H1>\(escape(title))</H1>
        <DL><p>

        """
        for item in items {
            let added = Int(item.savedAt.timeIntervalSince1970)
            let tags = item.tags.map(escape).joined(separator: ",")
            html += "    <DT><A HREF=\"\(escape(item.url))\" ADD_DATE=\"\(added)\" TAGS=\"\(tags)\"\(item.isArchived ? "" : " TOREAD=\"1\"")\(item.isStarred ? " DATA-STARRED=\"1\"" : "")>\(escape(item.title))</A>\n"
            if let excerpt = item.excerpt, !excerpt.isEmpty { html += "    <DD>\(escape(excerpt))\n" }
        }
        html += "</DL><p>\n"
        return html
    }

    // MARK: Markdown

    public static func markdown(_ item: ExportItem, imagePath: (String) -> String? = { _ in nil }) -> String {
        var lines: [String] = ["---"]
        lines.append("title: \(yaml(item.title))")
        lines.append("url: \(yaml(item.url))")
        if let site = item.siteName { lines.append("site: \(yaml(site))") }
        if let author = item.author { lines.append("author: \(yaml(author))") }
        lines.append("saved: \(iso(item.savedAt))")
        if let published = item.publishedAt { lines.append("published: \(iso(published))") }
        if !item.tags.isEmpty { lines.append("tags: [\(item.tags.map(yaml).joined(separator: ", "))]") }
        lines.append("status: \(item.isArchived ? "archive" : "unread")")
        if item.isStarred { lines.append("starred: true") }
        lines.append("---")
        lines.append("")
        lines.append("# \(item.title)")
        lines.append("")
        if let content = item.content, !content.isEmpty {
            lines.append(MarkdownWriter.render(content.blocks, imagePath: imagePath))
        } else if let excerpt = item.excerpt {
            lines.append(excerpt)
            lines.append("")
        }
        if !item.highlights.isEmpty {
            lines.append("## Highlights")
            lines.append("")
            for highlight in item.highlights {
                lines.append("> " + highlight.quote.replacingOccurrences(of: "\n", with: "\n> "))
                if let note = highlight.note, !note.isEmpty { lines.append(""); lines.append(note) }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func highlightsMarkdown(_ items: [ExportItem]) -> String {
        var lines = ["# Highlights", ""]
        for item in items where !item.highlights.isEmpty {
            lines.append("## [\(markdownEscape(item.title))](\(item.url))")
            var facts: [String] = []
            if let site = item.siteName { facts.append(site) }
            if let author = item.author { facts.append(author) }
            if !facts.isEmpty { lines.append(""); lines.append(facts.joined(separator: " · ")) }
            lines.append("")
            for highlight in item.highlights {
                lines.append("> " + highlight.quote.replacingOccurrences(of: "\n", with: "\n> "))
                if let note = highlight.note, !note.isEmpty {
                    lines.append("")
                    lines.append("Note: " + note)
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func highlightsCSV(_ items: [ExportItem]) -> String {
        var lines = [CSV.row(["quote", "note", "colour", "created", "title", "url", "site", "tags"])]
        for item in items {
            for highlight in item.highlights {
                lines.append(CSV.row([
                    CSV.guarded(highlight.quote), CSV.guarded(highlight.note ?? ""), highlight.color.rawValue, iso(highlight.createdAt),
                    CSV.guarded(item.title), item.url, CSV.guarded(item.siteName ?? ""), CSV.guarded(item.tags.joined(separator: "|")),
                ]))
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Article HTML (a clean standalone page)

    public static func articleHTML(_ item: ExportItem, imagePath: (String) -> String? = { _ in nil }) -> String {
        var html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(item.title))</title>
        <style>
        body { font: 18px/1.6 Georgia, serif; max-width: 40em; margin: 3em auto; padding: 0 1em; color: #222; background: #fdfbf6; }
        h1 { line-height: 1.2; } img { max-width: 100%; height: auto; } pre { overflow: auto; background: #f3efe4; padding: 1em; }
        blockquote { border-left: 3px solid #c9b98f; margin-left: 0; padding-left: 1em; color: #444; }
        table { border-collapse: collapse; } td, th { border: 1px solid #ccc; padding: 0.3em 0.6em; }
        .meta { color: #666; font-size: 0.9em; } mark { background: #fbe9a6; }
        </style>
        </head>
        <body>
        <article>
        <h1>\(escape(item.title))</h1>

        """
        var facts: [String] = []
        if let site = item.siteName { facts.append(escape(site)) }
        if let author = item.author { facts.append(escape(author)) }
        facts.append("<a href=\"\(escape(item.url))\">Original</a>")
        html += "<p class=\"meta\">\(facts.joined(separator: " · "))</p>\n"
        if let content = item.content, !content.isEmpty {
            html += HTMLWriter.render(content.blocks, imagePath: imagePath)
        } else if let excerpt = item.excerpt {
            html += "<p>\(escape(excerpt))</p>\n"
        }
        if !item.highlights.isEmpty {
            html += "<h2>Highlights</h2>\n"
            for highlight in item.highlights {
                html += "<blockquote><mark>\(escape(highlight.quote))</mark>"
                if let note = highlight.note, !note.isEmpty { html += "<p>\(escape(note))</p>" }
                html += "</blockquote>\n"
            }
        }
        html += "</article>\n</body>\n</html>\n"
        return html
    }

    /// A file name for an exported article: "2026-11-13 Title of the article".
    public static func fileName(for item: ExportItem) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var title = item.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: " ")
        title = title.filter { !"\\?%*|\"<>\n\r\t".contains($0) }.collapsingWhitespace()
        if title.count > 80 { title = String(title.prefix(80)).trimmingCharacters(in: .whitespaces) }
        if title.isEmpty { title = "Untitled" }
        return "\(formatter.string(from: item.savedAt)) \(title) (\(item.id))"
    }

    public static func escape(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default: result.append(character)
            }
        }
        return result
    }

    static func yaml(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ") + "\""
    }

    static func markdownEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }
}

enum MarkdownWriter {
    static func render(_ blocks: [Block], imagePath: (String) -> String?, indent: String = "") -> String {
        var output = ""
        for block in blocks {
            switch block {
            case let .heading(level, runs):
                output += indent + String(repeating: "#", count: min(level, 6)) + " " + inline(runs) + "\n\n"
            case let .paragraph(runs):
                output += indent + inline(runs).replacingOccurrences(of: "\u{2028}", with: "  \n" + indent) + "\n\n"
            case let .quote(inner):
                let text = render(inner, imagePath: imagePath).trimmingCharacters(in: .newlines)
                output += text.split(separator: "\n", omittingEmptySubsequences: false).map { indent + "> " + $0 }.joined(separator: "\n") + "\n\n"
            case let .list(ordered, start, items):
                for (index, item) in items.enumerated() {
                    let marker = ordered ? "\(start + index). " : "- "
                    let body = render(item, imagePath: imagePath, indent: indent + "   ").trimmingCharacters(in: .whitespacesAndNewlines)
                    output += indent + marker + body + "\n"
                }
                output += "\n"
            case let .code(text, language):
                let fence = text.contains("```") ? "~~~" : "```"
                output += indent + fence + (language ?? "") + "\n" + text + "\n" + indent + fence + "\n\n"
            case let .image(image):
                let path = imagePath(image.source) ?? image.source
                output += indent + "![\(image.alt.replacingOccurrences(of: "]", with: ""))](\(path.replacingOccurrences(of: " ", with: "%20")))\n"
                if !image.caption.isEmpty { output += indent + "*" + inline(image.caption) + "*\n" }
                output += "\n"
            case let .table(rows):
                guard let first = rows.first else { continue }
                let columns = rows.map(\.count).max() ?? first.count
                func row(_ cells: [TableCell]) -> String {
                    "| " + (0..<columns).map { $0 < cells.count ? inline(cells[$0].runs).replacingOccurrences(of: "|", with: "\\|") : "" }.joined(separator: " | ") + " |"
                }
                output += indent + row(first) + "\n"
                output += indent + "|" + String(repeating: " --- |", count: columns) + "\n"
                for cells in rows.dropFirst() { output += indent + row(cells) + "\n" }
                output += "\n"
            case .rule:
                output += indent + "---\n\n"
            }
        }
        return output
    }

    static func inline(_ runs: [InlineRun]) -> String {
        runs.map { run -> String in
            var text = run.text
            if run.style.contains(.code) {
                text = "`" + text.replacingOccurrences(of: "`", with: "'") + "`"
            } else {
                text = text.replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "_", with: "\\_")
                if run.style.contains(.bold) { text = "**" + text + "**" }
                if run.style.contains(.italic) { text = "*" + text + "*" }
                if run.style.contains(.strikethrough) { text = "~~" + text + "~~" }
            }
            if let link = run.link { text = "[" + text + "](" + link.replacingOccurrences(of: ")", with: "%29") + ")" }
            return text
        }.joined()
    }
}

enum HTMLWriter {
    static func render(_ blocks: [Block], imagePath: (String) -> String?) -> String {
        var output = ""
        for block in blocks {
            switch block {
            case let .heading(level, runs):
                output += "<h\(level)>\(inline(runs))</h\(level)>\n"
            case let .paragraph(runs):
                output += "<p>\(inline(runs))</p>\n"
            case let .quote(inner):
                output += "<blockquote>\n\(render(inner, imagePath: imagePath))</blockquote>\n"
            case let .list(ordered, start, items):
                output += ordered ? (start == 1 ? "<ol>\n" : "<ol start=\"\(start)\">\n") : "<ul>\n"
                for item in items { output += "<li>\(render(item, imagePath: imagePath))</li>\n" }
                output += ordered ? "</ol>\n" : "</ul>\n"
            case let .code(text, language):
                let attribute = language.map { " class=\"language-\(ExportWriters.escape($0))\"" } ?? ""
                output += "<pre><code\(attribute)>\(ExportWriters.escape(text))</code></pre>\n"
            case let .image(image):
                let path = imagePath(image.source) ?? image.source
                output += "<figure><img src=\"\(ExportWriters.escape(path))\" alt=\"\(ExportWriters.escape(image.alt))\">"
                if !image.caption.isEmpty { output += "<figcaption>\(inline(image.caption))</figcaption>" }
                output += "</figure>\n"
            case let .table(rows):
                output += "<table>\n"
                for row in rows {
                    output += "<tr>" + row.map { cell in
                        let tag = cell.isHeader ? "th" : "td"
                        return "<\(tag)>\(inline(cell.runs))</\(tag)>"
                    }.joined() + "</tr>\n"
                }
                output += "</table>\n"
            case .rule:
                output += "<hr>\n"
            }
        }
        return output
    }

    static func inline(_ runs: [InlineRun]) -> String {
        runs.map { run -> String in
            var text = ExportWriters.escape(run.text).replacingOccurrences(of: "\u{2028}", with: "<br>")
            if run.style.contains(.code) { text = "<code>\(text)</code>" }
            if run.style.contains(.bold) { text = "<strong>\(text)</strong>" }
            if run.style.contains(.italic) { text = "<em>\(text)</em>" }
            if run.style.contains(.strikethrough) { text = "<s>\(text)</s>" }
            if run.style.contains(.superscript) { text = "<sup>\(text)</sup>" }
            if run.style.contains(.subscript) { text = "<sub>\(text)</sub>" }
            if let link = run.link { text = "<a href=\"\(ExportWriters.escape(link))\">\(text)</a>" }
            return text
        }.joined()
    }
}
