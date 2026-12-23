import Foundation
import LaterlyCore

public struct TagRef: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var name: String
    public var color: TagColor

    public init(id: Int64, name: String, color: TagColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct TagInfo: Hashable, Sendable, Identifiable {
    public var tag: TagRef
    public var count: Int
    public var id: Int64 { tag.id }
}

/// One row in the catalogue: everything the list shows, nothing heavy.
public struct LinkSummary: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var url: String
    public var title: String
    public var siteName: String?
    public var author: String?
    public var excerpt: String?
    public var savedAt: Date
    public var publishedAt: Date?
    public var isArchived: Bool
    public var isStarred: Bool
    public var isRead: Bool
    public var kind: LinkKind
    public var state: FetchState
    public var completeness: Completeness?
    public var readingMinutes: Int?
    public var tags: [TagRef]
    public var leadImageFile: String?
    public var highlightCount: Int
    public var failureReason: String?
    public var readingProgress: Double

    public var displaySite: String {
        if let siteName, !siteName.isEmpty { return siteName }
        return URL(string: url).map(LinkCleaner.displayHost) ?? url
    }

    /// The link needs the person's attention: it failed, the page is gone, or only the title was kept.
    public var needsAttention: Bool {
        state == .failed || state == .gone || (state == .ready && completeness == .titleOnly)
    }
}

public struct Highlight: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var linkId: Int64
    public var anchor: HighlightAnchor
    public var color: HighlightColor
    public var note: String?
    public var createdAt: Date

    public init(id: Int64, linkId: Int64, anchor: HighlightAnchor, color: HighlightColor, note: String?, createdAt: Date) {
        self.id = id
        self.linkId = linkId
        self.anchor = anchor
        self.color = color
        self.note = note
        self.createdAt = createdAt
    }
}

/// A highlight with the article it belongs to, for the gathered Highlights view.
public struct HighlightEntry: Hashable, Sendable, Identifiable {
    public var highlight: Highlight
    public var linkTitle: String
    public var linkURL: String
    public var siteName: String?
    public var id: Int64 { highlight.id }
}

public struct SavedSearch: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var name: String
    public var filter: LibraryFilter
}

public struct LinkDetail: Sendable {
    public var summary: LinkSummary
    public var content: ArticleContent?
    /// Set when the stored article was written by a newer Laterly or is damaged.
    public var contentProblem: ArticleContent.DecodingError?
    public var highlights: [Highlight]
    /// Image addresses mapped to local files (relative to the images folder).
    public var images: [String: String]
    /// A stored PDF (relative to the documents folder).
    public var documentFile: String?
    public var videoDuration: Int?
}

public struct LibraryCounts: Hashable, Sendable {
    public var unread = 0
    public var starred = 0
    public var all = 0
    public var archive = 0
    public var needsAttention = 0
    public var highlights = 0
    public var waiting = 0

    public init() {}

    public func count(for scope: LibraryFilter.Scope) -> Int {
        switch scope {
        case .unread: unread
        case .starred: starred
        case .all: all
        case .archive: archive
        case .needsAttention: needsAttention
        }
    }
}

public struct SaveOutcome: Sendable, Equatable {
    public var id: Int64
    public var isNew: Bool
}

public struct ImportSummary: Sendable, Equatable {
    public var added: Int
    public var merged: Int
    public var skipped: Int
}

/// A link the fetch queue should download.
public struct FetchJob: Sendable, Equatable {
    public var id: Int64
    public var url: String
    public var attempts: Int
}

/// What the fetcher learned about a page, ready to store.
public struct StoredPage: Sendable {
    public var finalURL: String?
    public var title: String?
    public var author: String?
    public var siteName: String?
    public var publishedAt: Date?
    public var excerpt: String?
    public var leadImageURL: String?
    public var kind: LinkKind
    public var completeness: Completeness
    public var content: ArticleContent?
    public var plainText: String?
    public var wordCount: Int?
    public var documentFile: String?
    public var videoDuration: Int?

    public init(finalURL: String? = nil, title: String? = nil, author: String? = nil, siteName: String? = nil, publishedAt: Date? = nil,
                excerpt: String? = nil, leadImageURL: String? = nil, kind: LinkKind, completeness: Completeness,
                content: ArticleContent? = nil, plainText: String? = nil, wordCount: Int? = nil, documentFile: String? = nil,
                videoDuration: Int? = nil) {
        self.finalURL = finalURL
        self.title = title
        self.author = author
        self.siteName = siteName
        self.publishedAt = publishedAt
        self.excerpt = excerpt
        self.leadImageURL = leadImageURL
        self.kind = kind
        self.completeness = completeness
        self.content = content
        self.plainText = plainText
        self.wordCount = wordCount
        self.documentFile = documentFile
        self.videoDuration = videoDuration
    }
}

public struct StoredImage: Sendable, Hashable {
    public var id: Int64
    public var linkId: Int64
    public var file: String
    public var bytes: Int
}
