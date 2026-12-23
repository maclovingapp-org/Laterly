import Foundation

/// Where a saved link is in its life.
public enum FetchState: String, Codable, Sendable, CaseIterable {
    /// Saved, waiting for the fetch queue.
    case pending
    /// Being downloaded now.
    case fetching
    /// Stored. See `Completeness` for how much of it.
    case ready
    /// The last attempt failed (offline, server error, timeout). Retried later.
    case failed
    /// The page is gone (404, 410) after several tries. Still saved; no more automatic retries.
    case gone
}

public enum ListSort: String, Codable, Sendable, CaseIterable, Identifiable {
    case dateSaved, datePublished, length, site
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dateSaved: "Date Saved"
        case .datePublished: "Date Published"
        case .length: "Length"
        case .site: "Site"
        }
    }
}

public enum SaveSource: String, Codable, Sendable {
    case share, shortcut, browserTab, paste, drop, urlScheme, menuBar, importFile, services, window
}

/// What the list shows: a scope plus optional narrowing. Saved searches store one of these.
public struct LibraryFilter: Codable, Hashable, Sendable {
    public enum Scope: String, Codable, Sendable, CaseIterable {
        case unread, starred, all, archive, needsAttention
    }

    public var scope: Scope
    public var tag: String?
    public var untagged: Bool
    public var minMinutes: Int?
    public var maxMinutes: Int?
    public var site: String?
    public var kind: LinkKind?
    public var text: String

    public init(scope: Scope = .unread, tag: String? = nil, untagged: Bool = false, minMinutes: Int? = nil, maxMinutes: Int? = nil,
                site: String? = nil, kind: LinkKind? = nil, text: String = "") {
        self.scope = scope
        self.tag = tag
        self.untagged = untagged
        self.minMinutes = minMinutes
        self.maxMinutes = maxMinutes
        self.site = site
        self.kind = kind
        self.text = text
    }

    public static let unread = LibraryFilter(scope: .unread)

    public var hasNarrowing: Bool {
        tag != nil || untagged || minMinutes != nil || maxMinutes != nil || site != nil || kind != nil
    }
}

/// Saved searches that come with Laterly. People can add their own from any search.
public enum BuiltInSearch: CaseIterable, Sendable {
    case untagged, longReads, quickReads, videos

    public var name: String {
        switch self {
        case .untagged: "Untagged"
        case .longReads: "Long reads"
        case .quickReads: "Quick reads"
        case .videos: "Videos"
        }
    }

    public var filter: LibraryFilter {
        switch self {
        case .untagged: LibraryFilter(scope: .all, untagged: true)
        case .longReads: LibraryFilter(scope: .all, minMinutes: 15)
        case .quickReads: LibraryFilter(scope: .all, maxMinutes: 5)
        case .videos: LibraryFilter(scope: .all, kind: .video)
        }
    }
}

/// Four colours, the same four as the tag tabs, so the page and the catalogue speak one language.
public enum TagColor: Int, Codable, Sendable, CaseIterable {
    case vermilion = 0, cobalt, sage, mustard

    public var name: String {
        switch self {
        case .vermilion: "Vermilion"
        case .cobalt: "Cobalt"
        case .sage: "Sage"
        case .mustard: "Mustard"
        }
    }

    /// New tags take the colours in turn.
    public static func next(after count: Int) -> TagColor { TagColor(rawValue: count % 4) ?? .vermilion }
}

public enum HighlightColor: String, Codable, Sendable, CaseIterable {
    case yellow, green, blue, pink

    public var name: String {
        switch self {
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .pink: "Pink"
        }
    }
}

/// Where a highlight sits in an article's canonical text, with enough context to find it again if the
/// article is fetched anew and the text moves.
public struct HighlightAnchor: Codable, Hashable, Sendable {
    /// UTF-16 offsets into `ArticleContent.canonicalText`.
    public var start: Int
    public var end: Int
    public var quote: String
    public var prefix: String
    public var suffix: String

    public init(start: Int, end: Int, quote: String, prefix: String, suffix: String) {
        self.start = start
        self.end = end
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
    }

    /// Makes an anchor for `range` in `text`, with up to 32 characters of context on each side.
    public static func make(range: NSRange, in text: String) -> HighlightAnchor? {
        let string = text as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let quote = string.substring(with: range)
        let prefixStart = max(0, range.location - 32)
        let suffixEnd = min(string.length, NSMaxRange(range) + 32)
        let prefix = string.substring(with: NSRange(location: prefixStart, length: range.location - prefixStart))
        let suffix = string.substring(with: NSRange(location: NSMaxRange(range), length: suffixEnd - NSMaxRange(range)))
        return HighlightAnchor(start: range.location, end: NSMaxRange(range), quote: quote, prefix: prefix, suffix: suffix)
    }

    /// Finds the highlight in `text`: first where it was, then by its quote and context.
    public func resolve(in text: String) -> NSRange? {
        let string = text as NSString
        let original = NSRange(location: start, length: end - start)
        if original.length > 0, NSMaxRange(original) <= string.length, string.substring(with: original) == quote {
            return original
        }
        guard !quote.isEmpty else { return nil }
        let withContext = string.range(of: prefix + quote + suffix)
        if withContext.location != NSNotFound {
            return NSRange(location: withContext.location + (prefix as NSString).length, length: (quote as NSString).length)
        }
        let plain = string.range(of: quote)
        return plain.location != NSNotFound ? plain : nil
    }
}

/// One link waiting in the shared App Group queue (written by the Share extension).
public struct QueuedSave: Codable, Sendable, Equatable {
    public var url: String
    public var title: String?
    public var tags: [String]
    public var source: SaveSource
    public var createdAt: Date

    public init(url: String, title: String? = nil, tags: [String] = [], source: SaveSource, createdAt: Date = Date()) {
        self.url = url
        self.title = title
        self.tags = tags
        self.source = source
        self.createdAt = createdAt
    }
}

/// The App Group folder the Share extension drops saves into. Each save is its own small file, written
/// atomically, so the extension returns at once and nothing is half-written if it is killed.
public struct SaveQueue: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static let darwinNotification = "com.macloving.laterly.queue-changed"

    public func enqueue(_ save: QueuedSave) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(save)
        let name = String(format: "%.6f-%@.json", save.createdAt.timeIntervalSince1970, UUID().uuidString)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    /// Every waiting save, oldest first. Damaged files are moved aside, never silently dropped.
    public func pending() -> [(file: URL, save: QueuedSave)] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [(URL, QueuedSave)] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file) else { continue }
            if let save = try? decoder.decode(QueuedSave.self, from: data) {
                result.append((file, save))
            } else {
                let damaged = directory.appendingPathComponent("Damaged", isDirectory: true)
                try? FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
                try? FileManager.default.moveItem(at: file, to: damaged.appendingPathComponent(file.lastPathComponent))
            }
        }
        return result
    }

    public func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }
}
