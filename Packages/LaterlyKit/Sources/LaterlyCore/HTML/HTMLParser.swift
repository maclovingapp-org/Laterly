import Foundation

/// A forgiving HTML parser: a byte tokenizer and a small tree builder that handles what real pages do
/// (unclosed paragraphs and list items, stray end tags, void elements, raw-text scripts and styles).
/// It is not a full HTML5 implementation; it builds a tree that is good enough for reading.
public enum HTMLParser {
    public static func parse(_ html: String) -> HTMLNode {
        var builder = TreeBuilder()
        var tokenizer = Tokenizer(bytes: Array(html.utf8))
        while let token = tokenizer.next() {
            builder.consume(token)
        }
        return builder.document
    }

    /// Decodes page bytes using the HTTP charset, then a `<meta charset>`, then UTF-8, then Windows-1252.
    public static func decode(_ data: Data, httpCharset: String? = nil) -> String {
        if let charset = httpCharset, let encoding = encoding(named: charset), let string = String(data: data, encoding: encoding) {
            return string
        }
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        if let declared = declaredCharset(in: head), let encoding = encoding(named: declared),
           let string = String(data: data, encoding: encoding) {
            return string
        }
        if let string = String(data: data, encoding: .utf8) { return string }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    static func declaredCharset(in head: String) -> String? {
        guard let range = head.range(of: "charset=") else { return nil }
        var value = head[range.upperBound...].drop(while: { $0 == "\"" || $0 == "'" || $0 == " " })
        value = value.prefix(while: { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        return value.isEmpty ? nil : String(value)
    }

    static func encoding(named name: String) -> String.Encoding? {
        switch name.lowercased().trimmingCharacters(in: .whitespaces) {
        case "utf-8", "utf8": .utf8
        case "iso-8859-1", "latin1", "iso8859-1", "us-ascii", "ascii": .windowsCP1252 // as browsers do
        case "windows-1252", "cp1252": .windowsCP1252
        case "iso-8859-2", "windows-1250": .windowsCP1250
        case "windows-1251": .windowsCP1251
        case "shift_jis", "shift-jis", "sjis": .shiftJIS
        case "euc-jp": .japaneseEUC
        case "iso-2022-jp": .iso2022JP
        case "utf-16": .utf16
        case "utf-16le": .utf16LittleEndian
        case "utf-16be": .utf16BigEndian
        case "gb2312", "gbk", "gb18030":
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        case "big5":
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        case "euc-kr":
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        default: nil
        }
    }
}

// MARK: - Tokens

enum Token {
    case startTag(name: String, attributes: [String: String], selfClosing: Bool)
    case endTag(name: String)
    case text(String)
}

struct Tokenizer {
    let bytes: [UInt8]
    var position = 0
    /// After `<script>`, `<style>` and the like, everything up to the matching end tag is raw text.
    var rawTextEnd: [UInt8]?
    var rawTextTag = ""

    init(bytes: [UInt8]) { self.bytes = bytes }

    static let rawTextTags: Set<String> = ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes", "plaintext"]

    mutating func next() -> Token? {
        if let tag = pendingEnd {
            pendingEnd = nil
            return .endTag(name: tag)
        }
        guard position < bytes.count else { return nil }
        if let end = rawTextEnd {
            return readRawText(until: end)
        }
        if bytes[position] == UInt8(ascii: "<") {
            if let token = readMarkup() { return token }
            // Not markup after all: a literal "<".
            position += 1
            return .text("<")
        }
        return readText()
    }

    private mutating func readText() -> Token {
        let start = position
        while position < bytes.count, bytes[position] != UInt8(ascii: "<") { position += 1 }
        return .text(HTMLEntities.decode(String(decoding: bytes[start..<position], as: UTF8.self)))
    }

    private mutating func readRawText(until end: [UInt8]) -> Token {
        let start = position
        var index = position
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "<"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "/"),
               matchesCaseInsensitive(end, at: index + 2) {
                break
            }
            index += 1
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        position = index
        rawTextEnd = nil
        let tag = rawTextTag
        rawTextTag = ""
        // Titles and text areas hold real text; scripts and styles are dropped by the tree builder.
        if position < bytes.count {
            // Skip the end tag itself.
            while position < bytes.count, bytes[position] != UInt8(ascii: ">") { position += 1 }
            position += 1
        }
        let decoded = (tag == "title" || tag == "textarea") ? HTMLEntities.decode(text) : text
        // Emit the text and then the end tag on the next call.
        pendingEnd = tag
        return .text(decoded)
    }

    var pendingEnd: String?

    private func matchesCaseInsensitive(_ word: [UInt8], at index: Int) -> Bool {
        guard index + word.count <= bytes.count else { return false }
        for offset in 0..<word.count {
            var byte = bytes[index + offset]
            if byte >= 65 && byte <= 90 { byte += 32 }
            if byte != word[offset] { return false }
        }
        let after = index + word.count
        if after < bytes.count {
            let byte = bytes[after]
            return byte == UInt8(ascii: ">") || byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
                || byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "/")
        }
        return true
    }

    private mutating func readMarkup() -> Token? {
        let start = position
        guard start + 1 < bytes.count else { return nil }
        let next = bytes[start + 1]
        if next == UInt8(ascii: "!") {
            // Comment, doctype or CDATA: skip it.
            if start + 3 < bytes.count, bytes[start + 2] == UInt8(ascii: "-"), bytes[start + 3] == UInt8(ascii: "-") {
                position = start + 4
                while position + 2 < bytes.count {
                    if bytes[position] == UInt8(ascii: "-"), bytes[position + 1] == UInt8(ascii: "-"), bytes[position + 2] == UInt8(ascii: ">") {
                        position += 3
                        return .text("")
                    }
                    position += 1
                }
                position = bytes.count
                return .text("")
            }
            position = start + 2
            while position < bytes.count, bytes[position] != UInt8(ascii: ">") { position += 1 }
            position += 1
            return .text("")
        }
        if next == UInt8(ascii: "?") {
            position = start + 2
            while position < bytes.count, bytes[position] != UInt8(ascii: ">") { position += 1 }
            position += 1
            return .text("")
        }
        var isEnd = false
        var index = start + 1
        if next == UInt8(ascii: "/") { isEnd = true; index += 1 }
        guard index < bytes.count, isASCIILetter(bytes[index]) else { return nil }
        let nameStart = index
        while index < bytes.count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">"), bytes[index] != UInt8(ascii: "/") {
            index += 1
        }
        let name = String(decoding: bytes[nameStart..<index], as: UTF8.self).lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false
        // Attributes.
        while index < bytes.count {
            while index < bytes.count, isSpace(bytes[index]) { index += 1 }
            guard index < bytes.count else { break }
            let byte = bytes[index]
            if byte == UInt8(ascii: ">") { index += 1; break }
            if byte == UInt8(ascii: "/") {
                if index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: ">") { selfClosing = true; index += 2; break }
                index += 1
                continue
            }
            let attrStart = index
            while index < bytes.count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: "="),
                  bytes[index] != UInt8(ascii: ">"), !(bytes[index] == UInt8(ascii: "/") && index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: ">")) {
                index += 1
            }
            let attrName = String(decoding: bytes[attrStart..<index], as: UTF8.self).lowercased()
            while index < bytes.count, isSpace(bytes[index]) { index += 1 }
            var value = ""
            if index < bytes.count, bytes[index] == UInt8(ascii: "=") {
                index += 1
                while index < bytes.count, isSpace(bytes[index]) { index += 1 }
                if index < bytes.count, bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") {
                    let quote = bytes[index]
                    index += 1
                    let valueStart = index
                    while index < bytes.count, bytes[index] != quote { index += 1 }
                    value = String(decoding: bytes[valueStart..<min(index, bytes.count)], as: UTF8.self)
                    index += 1
                } else {
                    let valueStart = index
                    while index < bytes.count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">") { index += 1 }
                    value = String(decoding: bytes[valueStart..<index], as: UTF8.self)
                }
            }
            if !attrName.isEmpty, attributes[attrName] == nil {
                attributes[attrName] = HTMLEntities.decode(value)
            }
        }
        position = index
        if isEnd { return .endTag(name: name) }
        if Tokenizer.rawTextTags.contains(name), !selfClosing {
            rawTextEnd = Array(name.utf8)
            rawTextTag = name
        }
        return .startTag(name: name, attributes: attributes, selfClosing: selfClosing)
    }

    private func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    private func isASCIILetter(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
    }
}

// MARK: - Tree builder

struct TreeBuilder {
    let document = HTMLNode.document()
    var stack: [HTMLNode] = []
    /// Elements open at once. Deeper ones become siblings, as in browsers (which stop at 512): reading and even
    /// releasing the tree is recursive, and a page can nest without limit.
    static let maximumDepth = 200

    static let voidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
        "keygen", "basefont", "frame", "image",
    ]
    /// Elements that close an open `<p>`.
    static let closesParagraph: Set<String> = [
        "address", "article", "aside", "blockquote", "details", "dialog", "div", "dl", "fieldset", "figcaption", "figure",
        "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "main", "menu", "nav", "ol", "p",
        "pre", "section", "table", "ul", "summary",
    ]
    static let scopeBoundaries: Set<String> = ["table", "td", "th", "caption", "html", "body", "template", "button", "object"]
    /// Text inside these never reaches the tree.
    static let droppedContent: Set<String> = ["script", "style", "noembed", "noframes", "xmp", "iframe", "plaintext"]

    init() {}

    var current: HTMLNode { stack.last ?? document }

    mutating func consume(_ token: Token) {
        switch token {
        case let .text(text):
            guard !text.isEmpty else { return }
            if TreeBuilder.droppedContent.contains(current.tag) {
                // Structured data (JSON-LD) is the one kind of script content worth keeping: it is read, never run.
                guard current.tag == "script", (current.attribute("type") ?? "").lowercased().contains("json") else { return }
            }
            if let last = current.children.last, last.isText {
                last.text += text
            } else {
                current.append(.textNode(text))
            }
        case let .startTag(name, attributes, selfClosing):
            open(name, attributes: attributes, selfClosing: selfClosing)
        case let .endTag(name):
            close(name)
        }
    }

    private mutating func open(_ name: String, attributes: [String: String], selfClosing: Bool) {
        switch name {
        case "html":
            // Merge attributes like lang onto the root element.
            if let html = stack.first(where: { $0.tag == "html" }) {
                for (key, value) in attributes where html.attributes[key] == nil { html.attributes[key] = value }
                return
            }
        case "body", "head":
            if stack.contains(where: { $0.tag == name }) { return }
        default:
            break
        }
        if TreeBuilder.closesParagraph.contains(name) { closeIfInScope("p") }
        switch name {
        case "li":
            closeUntilList("li", lists: ["ul", "ol", "menu"])
        case "dt", "dd":
            closeUntilList(["dt", "dd"], lists: ["dl"])
        case "tr":
            closeWithin(["tr", "td", "th"], boundary: ["table", "thead", "tbody", "tfoot"])
        case "td", "th":
            closeWithin(["td", "th"], boundary: ["tr", "table"])
        case "thead", "tbody", "tfoot":
            closeWithin(["thead", "tbody", "tfoot", "tr", "td", "th"], boundary: ["table"])
        case "option":
            if current.tag == "option" { stack.removeLast() }
        case "a":
            // Nested links are not allowed; close an open one.
            if let index = stack.lastIndex(where: { $0.tag == "a" }), !stack[index...].contains(where: { TreeBuilder.scopeBoundaries.contains($0.tag) }) {
                stack.removeSubrange(index...)
            }
        default:
            break
        }
        let node = HTMLNode.element(name, attributes)
        let staysOpen = !(selfClosing || TreeBuilder.voidElements.contains(name))
        if staysOpen, stack.count >= TreeBuilder.maximumDepth { stack.removeLast() }
        current.append(node)
        if staysOpen { stack.append(node) }
    }

    private mutating func close(_ name: String) {
        if name == "br" {
            // `</br>` is treated as `<br>` by browsers.
            current.append(.element("br"))
            return
        }
        if name == "p", !stack.contains(where: { $0.tag == "p" }) {
            // `</p>` without an open paragraph makes an empty one.
            return
        }
        guard let index = stack.lastIndex(where: { $0.tag == name }) else { return }
        // Don't let a stray end tag close elements across a table boundary.
        if stack[(index + 1)...].contains(where: { $0.tag == "table" }) && name != "table" { return }
        stack.removeSubrange(index...)
    }

    private mutating func closeIfInScope(_ tag: String) {
        guard let index = stack.lastIndex(where: { $0.tag == tag }) else { return }
        if stack[(index + 1)...].contains(where: { TreeBuilder.scopeBoundaries.contains($0.tag) }) { return }
        stack.removeSubrange(index...)
    }

    private mutating func closeUntilList(_ tag: String, lists: Set<String>) {
        closeUntilList([tag], lists: lists)
    }

    private mutating func closeUntilList(_ tags: Set<String>, lists: Set<String>) {
        for index in stack.indices.reversed() {
            let tag = stack[index].tag
            if lists.contains(tag) || TreeBuilder.scopeBoundaries.contains(tag) { return }
            if tags.contains(tag) {
                stack.removeSubrange(index...)
                return
            }
        }
    }

    private mutating func closeWithin(_ tags: Set<String>, boundary: Set<String>) {
        for index in stack.indices.reversed() {
            let tag = stack[index].tag
            if boundary.contains(tag) { return }
            if tags.contains(tag) {
                stack.removeSubrange(index...)
                return
            }
        }
    }
}
