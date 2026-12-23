import Foundation

/// A node in a parsed page. Laterly never renders these: they are read by the extractor and turned into
/// `ArticleContent`, so no script or style from a page can run.
public final class HTMLNode {
    public enum Kind: Sendable { case document, element, text }

    public let kind: Kind
    /// Lowercased tag name for elements; empty for text and the document.
    public let tag: String
    public var attributes: [String: String]
    /// The decoded text of a text node.
    public var text: String
    public private(set) var children: [HTMLNode] = []
    public private(set) weak var parent: HTMLNode?

    init(kind: Kind, tag: String = "", attributes: [String: String] = [:], text: String = "") {
        self.kind = kind
        self.tag = tag
        self.attributes = attributes
        self.text = text
    }

    public static func document() -> HTMLNode { HTMLNode(kind: .document) }
    public static func element(_ tag: String, _ attributes: [String: String] = [:]) -> HTMLNode {
        HTMLNode(kind: .element, tag: tag, attributes: attributes)
    }
    public static func textNode(_ text: String) -> HTMLNode { HTMLNode(kind: .text, text: text) }

    public var isElement: Bool { kind == .element }
    public var isText: Bool { kind == .text }

    public func attribute(_ name: String) -> String? { attributes[name] }

    public var id: String { attributes["id"] ?? "" }
    public var className: String { attributes["class"] ?? "" }

    // MARK: Tree editing

    public func append(_ child: HTMLNode) {
        child.parent?.removeChild(child)
        child.parent = self
        children.append(child)
    }

    public func insert(_ child: HTMLNode, at index: Int) {
        child.parent?.removeChild(child)
        child.parent = self
        children.insert(child, at: min(max(index, 0), children.count))
    }

    public func removeChild(_ child: HTMLNode) {
        if let index = children.firstIndex(where: { $0 === child }) {
            children.remove(at: index)
            child.parent = nil
        }
    }

    public func remove() { parent?.removeChild(self) }

    /// Replaces this node with its children (keeps the content, drops the wrapper).
    public func unwrap() {
        guard let parent, let index = parent.children.firstIndex(where: { $0 === self }) else { return }
        let moving = children
        parent.children.remove(at: index)
        self.parent = nil
        for (offset, child) in moving.enumerated() {
            child.parent = parent
            parent.children.insert(child, at: index + offset)
        }
        children.removeAll()
    }

    /// Replaces this node with `other` in its parent.
    public func replace(with other: HTMLNode) {
        guard let parent, let index = parent.children.firstIndex(where: { $0 === self }) else { return }
        other.parent?.removeChild(other)
        parent.children[index] = other
        other.parent = parent
        self.parent = nil
    }

    /// Makes a new element with this node's children moved into it.
    public func renamed(to tag: String) -> HTMLNode {
        let node = HTMLNode.element(tag, attributes)
        for child in children { child.parent = node }
        node.children = children
        children.removeAll()
        replace(with: node)
        return node
    }

    public func removeAllChildren() {
        for child in children { child.parent = nil }
        children.removeAll()
    }

    // MARK: Queries

    public var elementChildren: [HTMLNode] { children.filter(\.isElement) }

    public var previousElementSibling: HTMLNode? {
        guard let siblings = parent?.children, let index = siblings.firstIndex(where: { $0 === self }) else { return nil }
        return siblings[..<index].last(where: \.isElement)
    }

    public var nextElementSibling: HTMLNode? {
        guard let siblings = parent?.children, let index = siblings.firstIndex(where: { $0 === self }) else { return nil }
        return siblings[(index + 1)...].first(where: \.isElement)
    }

    /// Every descendant element, depth first, in document order.
    public func descendants(where predicate: (HTMLNode) -> Bool = { _ in true }) -> [HTMLNode] {
        var result: [HTMLNode] = []
        var stack: [HTMLNode] = children.reversed()
        while let node = stack.popLast() {
            guard node.isElement else { continue }
            if predicate(node) { result.append(node) }
            stack.append(contentsOf: node.children.reversed())
        }
        return result
    }

    public func elements(_ tags: Set<String>) -> [HTMLNode] { descendants { tags.contains($0.tag) } }
    public func elements(_ tag: String) -> [HTMLNode] { descendants { $0.tag == tag } }
    public func firstElement(_ tag: String) -> HTMLNode? {
        var stack: [HTMLNode] = children.reversed()
        while let node = stack.popLast() {
            guard node.isElement else { continue }
            if node.tag == tag { return node }
            stack.append(contentsOf: node.children.reversed())
        }
        return nil
    }

    public func hasAncestor(_ tag: String, maxDepth: Int = .max) -> Bool {
        var node = parent
        var depth = 0
        while let current = node, depth < maxDepth {
            if current.tag == tag { return true }
            node = current.parent
            depth += 1
        }
        return false
    }

    public var ancestors: [HTMLNode] {
        var result: [HTMLNode] = []
        var node = parent
        while let current = node {
            result.append(current)
            node = current.parent
        }
        return result
    }

    /// All text inside, with whitespace as written (entities already decoded).
    public var textContent: String {
        if kind == .text { return text }
        var output = ""
        appendText(to: &output)
        return output
    }

    private func appendText(to output: inout String) {
        for child in children {
            if child.kind == .text { output += child.text } else { child.appendText(to: &output) }
        }
    }

    /// Text with runs of whitespace collapsed to one space and the ends trimmed.
    public var normalizedText: String { textContent.collapsingWhitespace() }
}

extension String {
    /// Collapses runs of whitespace (including no-break spaces) into one space and trims the ends.
    public func collapsingWhitespace() -> String {
        var result = ""
        result.reserveCapacity(utf8.count)
        var pendingSpace = false
        for scalar in unicodeScalars {
            if scalar.properties.isWhitespace || scalar == "\u{00A0}" || scalar == "\u{200B}" || scalar == "\u{FEFF}" {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.unicodeScalars.append(" ") }
                pendingSpace = false
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    var wordCount: Int {
        var count = 0
        var inWord = false
        for scalar in unicodeScalars {
            // CJK text has no spaces: count each ideograph as a word, roughly how readers measure it.
            if scalar.properties.isIdeographic { count += 1; inWord = false; continue }
            let isSpace = scalar.properties.isWhitespace
            if !isSpace && !inWord { count += 1 }
            inWord = !isSpace
        }
        return count
    }
}
