import Foundation
import GRDB
import LaterlyCore

/// The library on disk: one SQLite database (WAL, atomic transactions) with an FTS5 index over titles,
/// sites, tags, highlights and the full text of every article.
public final class LibraryStore: Sendable {
    public enum StoreError: Error, Equatable {
        /// The database was written by a newer Laterly. It is left untouched.
        case newerFormat
        /// The file is not a readable database.
        case damaged
    }

    let writer: any DatabaseWriter

    /// Opens (and migrates) the library at `url`.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        let pool: DatabasePool
        do {
            pool = try DatabasePool(path: url.path, configuration: configuration)
            _ = try pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM sqlite_master") }
        } catch let error as DatabaseError where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode) {
            throw StoreError.damaged
        }
        writer = pool
        try migrate()
    }

    /// An in-memory library for tests and the Debug fixture mode.
    public init(inMemory: Void = ()) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        writer = try DatabaseQueue(configuration: configuration)
        try migrate()
    }

    private func migrate() throws {
        let migrator = Self.migrator
        if try writer.read({ db in try migrator.hasBeenSuperseded(db) }) {
            throw StoreError.newerFormat
        }
        try migrator.migrate(writer)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE link (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                url TEXT NOT NULL,
                dedupeKey TEXT NOT NULL UNIQUE,
                title TEXT NOT NULL DEFAULT '',
                hasOwnTitle INTEGER NOT NULL DEFAULT 0,
                siteName TEXT,
                sortSite TEXT NOT NULL DEFAULT '',
                author TEXT,
                excerpt TEXT,
                leadImageURL TEXT,
                leadImageFile TEXT,
                publishedAt DATETIME,
                savedAt DATETIME NOT NULL,
                archivedAt DATETIME,
                isArchived INTEGER NOT NULL DEFAULT 0,
                isStarred INTEGER NOT NULL DEFAULT 0,
                isRead INTEGER NOT NULL DEFAULT 0,
                isDeleted INTEGER NOT NULL DEFAULT 0,
                kind TEXT NOT NULL DEFAULT 'article',
                state TEXT NOT NULL DEFAULT 'pending',
                completeness TEXT,
                wordCount INTEGER,
                readingMinutes INTEGER,
                failureReason TEXT,
                attempts INTEGER NOT NULL DEFAULT 0,
                nextAttemptAt DATETIME,
                fetchedAt DATETIME,
                readingProgress REAL NOT NULL DEFAULT 0,
                videoDuration INTEGER,
                source TEXT
            );
            CREATE INDEX link_savedAt ON link(savedAt);
            CREATE INDEX link_published ON link(publishedAt);
            CREATE INDEX link_state ON link(state, nextAttemptAt);
            CREATE INDEX link_archived ON link(isDeleted, isArchived, savedAt);
            CREATE TABLE article (
                linkId INTEGER PRIMARY KEY REFERENCES link(id) ON DELETE CASCADE,
                content BLOB,
                documentFile TEXT
            );
            CREATE TABLE tag (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                color INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE linkTag (
                linkId INTEGER NOT NULL REFERENCES link(id) ON DELETE CASCADE,
                tagId INTEGER NOT NULL REFERENCES tag(id) ON DELETE CASCADE,
                PRIMARY KEY (linkId, tagId)
            );
            CREATE INDEX linkTag_tag ON linkTag(tagId);
            CREATE TABLE highlight (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                linkId INTEGER NOT NULL REFERENCES link(id) ON DELETE CASCADE,
                startOffset INTEGER NOT NULL,
                endOffset INTEGER NOT NULL,
                quote TEXT NOT NULL,
                prefix TEXT NOT NULL DEFAULT '',
                suffix TEXT NOT NULL DEFAULT '',
                color TEXT NOT NULL DEFAULT 'yellow',
                note TEXT,
                createdAt DATETIME NOT NULL
            );
            CREATE INDEX highlight_link ON highlight(linkId);
            CREATE TABLE savedSearch (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                filter TEXT NOT NULL,
                position INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE image (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                linkId INTEGER NOT NULL REFERENCES link(id) ON DELETE CASCADE,
                source TEXT NOT NULL,
                file TEXT NOT NULL,
                bytes INTEGER NOT NULL DEFAULT 0,
                lastUsedAt DATETIME NOT NULL,
                UNIQUE (linkId, source)
            );
            CREATE VIRTUAL TABLE searchIndex USING fts5(
                title, site, tags, highlights, body,
                tokenize = 'unicode61 remove_diacritics 2',
                prefix = '2 3'
            );
            """)
            // The saved searches people expect on day one.
            for (position, search) in BuiltInSearch.allCases.enumerated() {
                let filter = String(decoding: try JSONEncoder().encode(search.filter), as: UTF8.self)
                try db.execute(sql: "INSERT INTO savedSearch (name, filter, position) VALUES (?, ?, ?)",
                               arguments: [search.name, filter, position])
            }
        }
        return migrator
    }

    // MARK: Observing

    /// Calls `onChange` after every committed change to the library (on a GRDB queue). Keep the returned token.
    public func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> LibraryObservation {
        let observation = DatabaseRegionObservation(tracking: Table("link"), Table("linkTag"), Table("tag"), Table("highlight"), Table("savedSearch"))
        return LibraryObservation(observation.start(in: writer, onError: { _ in }, onChange: { _ in onChange() }))
    }

    // MARK: Saving

    /// Saves a link, or returns the existing one if the page is already in the library (a duplicate save
    /// brings an archived link back to Unread and adds any new tags).
    @discardableResult
    public func save(url: URL, title: String? = nil, tags: [String] = [], source: SaveSource, savedAt: Date = Date()) throws -> SaveOutcome {
        let cleaned = LinkCleaner.clean(url) ?? url
        let key = LinkCleaner.dedupeKey(cleaned)
        return try writer.write { db in
            if let existing = try Row.fetchOne(db, sql: "SELECT id, isDeleted FROM link WHERE dedupeKey = ?", arguments: [key]) {
                let id: Int64 = existing["id"]
                try db.execute(sql: "UPDATE link SET isArchived = 0, archivedAt = NULL, isDeleted = 0 WHERE id = ?", arguments: [id])
                try Self.addTags(Importer.normalizedTags(tags), to: id, db: db)
                if !tags.isEmpty { try Self.reindex(id, db: db) }
                return SaveOutcome(id: id, isNew: (existing["isDeleted"] as Int) == 1)
            }
            let site = LinkCleaner.displayHost(cleaned)
            let trimmedTitle = title?.collapsingWhitespace().nilIfEmpty
            try db.execute(sql: """
                INSERT INTO link (url, dedupeKey, title, hasOwnTitle, sortSite, savedAt, source)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [cleaned.absoluteString, key, trimmedTitle ?? cleaned.absoluteString, trimmedTitle != nil, site, savedAt, source.rawValue])
            let id = db.lastInsertedRowID
            try Self.addTags(Importer.normalizedTags(tags), to: id, db: db)
            try Self.reindex(id, db: db, body: "")
            return SaveOutcome(id: id, isNew: true)
        }
    }

    /// Imports links from another service. Pages already in the library are merged: tags are added,
    /// a star is kept, and the earlier save date wins.
    public func importLinks(_ links: [ImportedLink], skipped: Int = 0) throws -> ImportSummary {
        var added = 0
        var merged = 0
        // Batches keep each transaction short so the app stays responsive during a large import.
        for batch in stride(from: 0, to: links.count, by: 250).map({ Array(links[$0..<min($0 + 250, links.count)]) }) {
            try writer.write { db in
                for link in batch {
                    let key = LinkCleaner.dedupeKey(link.url)
                    let tags = Importer.normalizedTags(link.tags)
                    if let existing = try Row.fetchOne(db, sql: "SELECT id, savedAt FROM link WHERE dedupeKey = ?", arguments: [key]) {
                        let id: Int64 = existing["id"]
                        if link.isStarred { try db.execute(sql: "UPDATE link SET isStarred = 1 WHERE id = ?", arguments: [id]) }
                        if let savedAt = link.savedAt, savedAt < (existing["savedAt"] as Date) {
                            try db.execute(sql: "UPDATE link SET savedAt = ? WHERE id = ?", arguments: [savedAt, id])
                        }
                        try db.execute(sql: "UPDATE link SET isDeleted = 0 WHERE id = ?", arguments: [id])
                        try Self.addTags(tags, to: id, db: db)
                        try Self.reindex(id, db: db)
                        merged += 1
                        continue
                    }
                    let title = link.title?.collapsingWhitespace().nilIfEmpty
                    let savedAt = link.savedAt ?? Date()
                    try db.execute(sql: """
                        INSERT INTO link (url, dedupeKey, title, hasOwnTitle, sortSite, savedAt, isArchived, archivedAt, isStarred, source)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: [link.url.absoluteString, key, title ?? link.url.absoluteString, title != nil, LinkCleaner.displayHost(link.url),
                                         savedAt, link.isArchived, link.isArchived ? savedAt : nil, link.isStarred, SaveSource.importFile.rawValue])
                    let id = db.lastInsertedRowID
                    try Self.addTags(tags, to: id, db: db)
                    try Self.reindex(id, db: db, body: "")
                    added += 1
                }
            }
        }
        return ImportSummary(added: added, merged: merged, skipped: skipped)
    }

    // MARK: Fetch queue

    /// Links waiting to be fetched: new ones first, then failed ones whose retry time has come.
    public func nextJobs(limit: Int, now: Date = Date(), excluding: Set<Int64> = []) throws -> [FetchJob] {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT id, url, attempts FROM link
                WHERE isDeleted = 0 AND (state = 'pending' OR (state = 'failed' AND nextAttemptAt IS NOT NULL AND nextAttemptAt <= ?))
                ORDER BY CASE state WHEN 'pending' THEN 0 ELSE 1 END, savedAt DESC
                LIMIT ?
                """, arguments: [now, limit + excluding.count])
            return rows.map { FetchJob(id: $0["id"], url: $0["url"], attempts: $0["attempts"]) }
                .filter { !excluding.contains($0.id) }
                .prefix(limit).map { $0 }
        }
    }

    /// The soonest time a failed link is due for another try.
    public func nextRetryDate() throws -> Date? {
        try writer.read { db in
            try Date.fetchOne(db, sql: "SELECT min(nextAttemptAt) FROM link WHERE isDeleted = 0 AND state = 'failed' AND nextAttemptAt IS NOT NULL")
        }
    }

    public func markFetching(_ id: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE link SET state = 'fetching' WHERE id = ?", arguments: [id])
        }
    }

    /// After a crash or force quit, links left "fetching" go back to the queue.
    public func resetInterruptedFetches() throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE link SET state = 'pending' WHERE state = 'fetching'")
        }
    }

    public func storePage(_ page: StoredPage, for id: Int64, now: Date = Date()) throws {
        try writer.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT hasOwnTitle, title, url, completeness FROM link WHERE id = ?", arguments: [id]) else { return }
            // Fetching an article again can find only a sign-in page or an empty shell. The copy stays.
            if page.completeness == .titleOnly, let stored = row["completeness"] as String?, stored != Completeness.titleOnly.rawValue,
               try Self.keepStoredCopy(id, reason: nil, db: db) { return }
            let hasOwnTitle: Bool = row["hasOwnTitle"]
            var title: String = row["title"]
            if let fetched = page.title?.collapsingWhitespace().nilIfEmpty, !hasOwnTitle || title == (row["url"] as String) {
                title = fetched
            }
            let minutes = page.wordCount.flatMap { $0 > 0 ? ReadingTime.minutes(forWords: $0) : nil }
            var finalURL: String = row["url"]
            if let candidate = page.finalURL, let url = URL(string: candidate), let cleaned = LinkCleaner.clean(url) {
                // Keep the address people saved unless a redirect gives a real page (not a sign-in wall).
                let lower = cleaned.absoluteString.lowercased()
                if !lower.contains("login") && !lower.contains("signin") && !lower.contains("consent") { finalURL = cleaned.absoluteString }
            }
            let key = URL(string: finalURL).map(LinkCleaner.dedupeKey)
            let keyIsFree = try key.map { try Int.fetchOne(db, sql: "SELECT count(*) FROM link WHERE dedupeKey = ? AND id != ?", arguments: [$0, id]) == 0 } ?? false
            try db.execute(sql: """
                UPDATE link SET title = ?, author = ?, siteName = ?, publishedAt = ?, excerpt = ?, leadImageURL = ?, kind = ?,
                    completeness = ?, wordCount = ?, readingMinutes = ?, state = 'ready', failureReason = NULL, nextAttemptAt = NULL,
                    fetchedAt = ?, videoDuration = ?, url = ?, sortSite = ?
                WHERE id = ?
                """, arguments: [title, page.author, page.siteName, page.publishedAt, page.excerpt, page.leadImageURL, page.kind.rawValue,
                                 page.completeness.rawValue, page.wordCount, minutes, now, page.videoDuration, finalURL,
                                 (page.siteName ?? URL(string: finalURL).map(LinkCleaner.displayHost) ?? "").lowercased(), id])
            if keyIsFree, let key {
                try db.execute(sql: "UPDATE link SET dedupeKey = ? WHERE id = ?", arguments: [key, id])
            }
            let blob = try page.content.map { try $0.encoded() }
            try db.execute(sql: "INSERT OR REPLACE INTO article (linkId, content, documentFile) VALUES (?, ?, ?)",
                           arguments: [id, blob, page.documentFile])
            try Self.reindex(id, db: db, body: page.plainText ?? page.content?.plainText ?? page.excerpt ?? "")
        }
    }

    /// Records a failed fetch. `gone` (404, 410) stops automatic retries after a few attempts.
    public func markFailed(_ id: Int64, reason: String, gone: Bool, now: Date = Date()) throws {
        try writer.write { db in
            // A page that was fetched before keeps its stored copy, which matters most once the page is gone.
            if try Self.keepStoredCopy(id, reason: reason, db: db) { return }
            let attempts = (try Int.fetchOne(db, sql: "SELECT attempts FROM link WHERE id = ?", arguments: [id]) ?? 0) + 1
            let delays: [TimeInterval] = [15 * 60, 60 * 60, 6 * 3600, 24 * 3600, 3 * 86400]
            let giveUp = gone ? attempts >= 3 : attempts > delays.count
            let next: Date? = giveUp ? nil : now.addingTimeInterval(delays[min(attempts - 1, delays.count - 1)])
            try db.execute(sql: "UPDATE link SET state = ?, failureReason = ?, attempts = ?, nextAttemptAt = ? WHERE id = ?",
                           arguments: [giveUp && gone ? "gone" : "failed", reason, attempts, next, id])
        }
    }

    /// Puts a link that was being fetched again back to "ready" if it still has its article or document.
    private static func keepStoredCopy(_ id: Int64, reason: String?, db: Database) throws -> Bool {
        guard try Int.fetchOne(db, sql: "SELECT 1 FROM article WHERE linkId = ? AND (content IS NOT NULL OR documentFile IS NOT NULL)",
                               arguments: [id]) != nil,
              let completeness = try String.fetchOne(db, sql: "SELECT completeness FROM link WHERE id = ?", arguments: [id]),
              completeness != Completeness.titleOnly.rawValue else { return false }
        try db.execute(sql: "UPDATE link SET state = 'ready', failureReason = ?, nextAttemptAt = NULL WHERE id = ?", arguments: [reason, id])
        return true
    }

    /// "Try Again": back to the front of the queue.
    public func retry(_ ids: [Int64]) throws {
        try writer.write { db in
            for id in ids {
                try db.execute(sql: "UPDATE link SET state = 'pending', nextAttemptAt = NULL, attempts = 0 WHERE id = ?", arguments: [id])
            }
        }
    }

    // MARK: Listing

    public func summaries(filter: LibraryFilter, sort: ListSort = .dateSaved, ascending: Bool = false, limit: Int? = nil) throws -> [LinkSummary] {
        try writer.read { db in
            let tags = try Self.allTags(db)
            var clauses = ["link.isDeleted = 0"]
            var arguments: [any DatabaseValueConvertible] = []
            Self.appendFilter(filter, clauses: &clauses, arguments: &arguments)
            var from = "link"
            var order: String
            let query = SearchQuery.fts(filter.text)
            if let query {
                from = "searchIndex JOIN link ON link.id = searchIndex.rowid"
                clauses.append("searchIndex MATCH ?")
                arguments.append(query)
                order = "bm25(searchIndex, 10.0, 4.0, 6.0, 3.0, 1.0)"
            } else {
                let direction = ascending ? "ASC" : "DESC"
                switch sort {
                case .dateSaved: order = "link.savedAt \(direction)"
                case .datePublished: order = "coalesce(link.publishedAt, link.savedAt) \(direction)"
                case .length: order = "coalesce(link.readingMinutes, \(ascending ? 100000 : -1)) \(direction), link.savedAt DESC"
                case .site: order = "link.sortSite \(ascending ? "DESC" : "ASC"), link.savedAt DESC"
                }
            }
            var sql = """
                SELECT link.id, link.url, link.title, link.siteName, link.author, link.excerpt, link.savedAt, link.publishedAt,
                       link.isArchived, link.isStarred, link.isRead, link.kind, link.state, link.completeness, link.readingMinutes,
                       link.leadImageFile, link.failureReason, link.readingProgress,
                       (SELECT group_concat(tagId) FROM linkTag WHERE linkId = link.id) AS tagIds,
                       (SELECT count(*) FROM highlight WHERE linkId = link.id) AS highlightCount
                FROM \(from)
                WHERE \(clauses.joined(separator: " AND "))
                ORDER BY \(order)
                """
            if let limit { sql += " LIMIT \(limit)" }
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
            return rows.map { Self.summary(from: $0, tags: tags) }
        }
    }

    static func appendFilter(_ filter: LibraryFilter, clauses: inout [String], arguments: inout [any DatabaseValueConvertible]) {
        switch filter.scope {
        case .unread: clauses.append("link.isArchived = 0")
        case .starred: clauses.append("link.isStarred = 1")
        case .all: break
        case .archive: clauses.append("link.isArchived = 1")
        case .needsAttention: clauses.append("(link.state IN ('failed', 'gone') OR (link.state = 'ready' AND link.completeness = 'titleOnly'))")
        }
        if let tag = filter.tag {
            clauses.append("EXISTS (SELECT 1 FROM linkTag JOIN tag ON tag.id = linkTag.tagId WHERE linkTag.linkId = link.id AND tag.name = ? COLLATE NOCASE)")
            arguments.append(tag)
        }
        if filter.untagged { clauses.append("NOT EXISTS (SELECT 1 FROM linkTag WHERE linkTag.linkId = link.id)") }
        if let minimum = filter.minMinutes {
            clauses.append("link.readingMinutes >= ?")
            arguments.append(minimum)
        }
        if let maximum = filter.maxMinutes {
            clauses.append("link.readingMinutes IS NOT NULL AND link.readingMinutes <= ?")
            arguments.append(maximum)
        }
        if let site = filter.site {
            clauses.append("link.sortSite = ?")
            arguments.append(site.lowercased())
        }
        if let kind = filter.kind {
            clauses.append("link.kind = ?")
            arguments.append(kind.rawValue)
        }
    }

    static func summary(from row: Row, tags: [Int64: TagRef]) -> LinkSummary {
        let tagIds = (row["tagIds"] as String?)?.split(separator: ",").compactMap { Int64($0) } ?? []
        return LinkSummary(
            id: row["id"], url: row["url"], title: row["title"], siteName: row["siteName"], author: row["author"], excerpt: row["excerpt"],
            savedAt: row["savedAt"], publishedAt: row["publishedAt"], isArchived: row["isArchived"], isStarred: row["isStarred"],
            isRead: row["isRead"], kind: LinkKind(rawValue: row["kind"]) ?? .article, state: FetchState(rawValue: row["state"]) ?? .pending,
            completeness: (row["completeness"] as String?).flatMap(Completeness.init(rawValue:)), readingMinutes: row["readingMinutes"],
            tags: tagIds.compactMap { tags[$0] }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            leadImageFile: row["leadImageFile"], highlightCount: row["highlightCount"], failureReason: row["failureReason"],
            readingProgress: row["readingProgress"])
    }

    public func summary(id: Int64) throws -> LinkSummary? {
        try writer.read { db in
            let tags = try Self.allTags(db)
            let row = try Row.fetchOne(db, sql: """
                SELECT link.*, (SELECT group_concat(tagId) FROM linkTag WHERE linkId = link.id) AS tagIds,
                       (SELECT count(*) FROM highlight WHERE linkId = link.id) AS highlightCount
                FROM link WHERE id = ?
                """, arguments: [id])
            return row.map { Self.summary(from: $0, tags: tags) }
        }
    }

    public func counts() throws -> LibraryCounts {
        try writer.read { db in
            var counts = LibraryCounts()
            if let row = try Row.fetchOne(db, sql: """
                SELECT count(*) AS total,
                       sum(isArchived = 0) AS unread,
                       sum(isStarred = 1) AS starred,
                       sum(isArchived = 1) AS archive,
                       sum(state IN ('failed', 'gone') OR (state = 'ready' AND completeness = 'titleOnly')) AS attention,
                       sum(state IN ('pending', 'fetching')) AS waiting
                FROM link WHERE isDeleted = 0
                """) {
                counts.all = row["total"] ?? 0
                counts.unread = row["unread"] ?? 0
                counts.starred = row["starred"] ?? 0
                counts.archive = row["archive"] ?? 0
                counts.needsAttention = row["attention"] ?? 0
                counts.waiting = row["waiting"] ?? 0
            }
            counts.highlights = try Int.fetchOne(db, sql: "SELECT count(*) FROM highlight JOIN link ON link.id = highlight.linkId WHERE link.isDeleted = 0") ?? 0
            return counts
        }
    }

    public func detail(id: Int64) throws -> LinkDetail? {
        try writer.read { db in
            let tags = try Self.allTags(db)
            guard let row = try Row.fetchOne(db, sql: """
                SELECT link.*, (SELECT group_concat(tagId) FROM linkTag WHERE linkId = link.id) AS tagIds,
                       (SELECT count(*) FROM highlight WHERE linkId = link.id) AS highlightCount
                FROM link WHERE id = ?
                """, arguments: [id]) else { return nil }
            let summary = Self.summary(from: row, tags: tags)
            var content: ArticleContent?
            var problem: ArticleContent.DecodingError?
            var documentFile: String?
            if let article = try Row.fetchOne(db, sql: "SELECT content, documentFile FROM article WHERE linkId = ?", arguments: [id]) {
                documentFile = article["documentFile"]
                if let blob = article["content"] as Data? {
                    do { content = try ArticleContent.decode(blob) } catch let error as ArticleContent.DecodingError { problem = error }
                }
            }
            let highlights = try Self.highlights(db, sql: "SELECT * FROM highlight WHERE linkId = ? ORDER BY startOffset", arguments: [id])
            var images: [String: String] = [:]
            for image in try Row.fetchAll(db, sql: "SELECT source, file FROM image WHERE linkId = ?", arguments: [id]) {
                images[image["source"]] = image["file"]
            }
            return LinkDetail(summary: summary, content: content, contentProblem: problem, highlights: highlights, images: images,
                              documentFile: documentFile, videoDuration: row["videoDuration"])
        }
    }

    // MARK: Editing

    public func setArchived(_ ids: [Int64], _ archived: Bool, now: Date = Date()) throws {
        try update(ids, sql: "UPDATE link SET isArchived = ?, archivedAt = ? WHERE id = ?") { [archived, archived ? now : nil] }
    }

    public func setStarred(_ ids: [Int64], _ starred: Bool) throws {
        try update(ids, sql: "UPDATE link SET isStarred = ? WHERE id = ?") { [starred] }
    }

    public func setRead(_ ids: [Int64], _ read: Bool) throws {
        try update(ids, sql: "UPDATE link SET isRead = ? WHERE id = ?") { [read] }
    }

    public func setProgress(_ id: Int64, _ progress: Double) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE link SET readingProgress = ? WHERE id = ?", arguments: [min(max(progress, 0), 1), id])
        }
    }

    public func setTitle(_ id: Int64, _ title: String) throws {
        try writer.write { db in
            let clean = title.collapsingWhitespace()
            guard !clean.isEmpty else { return }
            try db.execute(sql: "UPDATE link SET title = ?, hasOwnTitle = 1 WHERE id = ?", arguments: [clean, id])
            try Self.reindex(id, db: db)
        }
    }

    /// Moves links to the bin (undoable). `purgeDeleted` removes them for good.
    public func setDeleted(_ ids: [Int64], _ deleted: Bool) throws {
        try update(ids, sql: "UPDATE link SET isDeleted = ? WHERE id = ?") { [deleted] }
    }

    /// Removes deleted links for good and returns their stored files so the caller can delete them.
    public func purgeDeleted() throws -> (images: [String], documents: [String], leadImages: [String]) {
        try writer.write { db in
            let ids = try Int64.fetchAll(db, sql: "SELECT id FROM link WHERE isDeleted = 1")
            guard !ids.isEmpty else { return ([], [], []) }
            let list = ids.map(String.init).joined(separator: ",")
            let images = try String.fetchAll(db, sql: "SELECT file FROM image WHERE linkId IN (\(list))")
            let documents = try String.fetchAll(db, sql: "SELECT documentFile FROM article WHERE documentFile IS NOT NULL AND linkId IN (\(list))")
            let leads = try String.fetchAll(db, sql: "SELECT leadImageFile FROM link WHERE leadImageFile IS NOT NULL AND id IN (\(list))")
            try db.execute(sql: "DELETE FROM searchIndex WHERE rowid IN (\(list))")
            try db.execute(sql: "DELETE FROM link WHERE id IN (\(list))")
            return (images, documents, leads)
        }
    }

    private func update(_ ids: [Int64], sql: String, values: () -> [(any DatabaseValueConvertible)?]) throws {
        let base = values()
        try writer.write { db in
            for id in ids {
                try db.execute(sql: sql, arguments: StatementArguments(base + [id]))
            }
        }
    }

    // MARK: Tags

    public func tags() throws -> [TagInfo] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT tag.id, tag.name, tag.color, count(link.id) AS uses
                FROM tag LEFT JOIN linkTag ON linkTag.tagId = tag.id LEFT JOIN link ON link.id = linkTag.linkId AND link.isDeleted = 0
                GROUP BY tag.id ORDER BY tag.name COLLATE NOCASE
                """).map { TagInfo(tag: TagRef(id: $0["id"], name: $0["name"], color: TagColor(rawValue: $0["color"]) ?? .vermilion), count: $0["uses"]) }
        }
    }

    public func addTag(_ name: String, to ids: [Int64]) throws {
        try writer.write { db in
            for id in ids {
                try Self.addTags([name], to: id, db: db)
                try Self.reindex(id, db: db)
            }
        }
    }

    public func removeTag(_ name: String, from ids: [Int64]) throws {
        try writer.write { db in
            for id in ids {
                try db.execute(sql: "DELETE FROM linkTag WHERE linkId = ? AND tagId = (SELECT id FROM tag WHERE name = ? COLLATE NOCASE)", arguments: [id, name])
                try Self.reindex(id, db: db)
            }
        }
    }

    /// Replaces a link's tags.
    public func setTags(_ names: [String], for id: Int64) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM linkTag WHERE linkId = ?", arguments: [id])
            try Self.addTags(Importer.normalizedTags(names), to: id, db: db)
            try Self.reindex(id, db: db)
        }
    }

    public func renameTag(_ id: Int64, to name: String) throws {
        let clean = name.collapsingWhitespace()
        guard !clean.isEmpty else { return }
        try writer.write { db in
            if let other = try Int64.fetchOne(db, sql: "SELECT id FROM tag WHERE name = ? COLLATE NOCASE AND id != ?", arguments: [clean, id]) {
                // Renaming onto an existing tag merges them.
                try db.execute(sql: "INSERT OR IGNORE INTO linkTag (linkId, tagId) SELECT linkId, ? FROM linkTag WHERE tagId = ?", arguments: [other, id])
                try db.execute(sql: "DELETE FROM tag WHERE id = ?", arguments: [id])
                try Self.reindexAll(withTag: other, db: db)
            } else {
                try db.execute(sql: "UPDATE tag SET name = ? WHERE id = ?", arguments: [clean, id])
                try Self.reindexAll(withTag: id, db: db)
            }
        }
    }

    public func setTagColor(_ id: Int64, _ color: TagColor) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE tag SET color = ? WHERE id = ?", arguments: [color.rawValue, id])
        }
    }

    public func deleteTag(_ id: Int64) throws {
        try writer.write { db in
            let links = try Int64.fetchAll(db, sql: "SELECT linkId FROM linkTag WHERE tagId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM tag WHERE id = ?", arguments: [id])
            for link in links { try Self.reindex(link, db: db) }
        }
    }

    static func addTags(_ names: [String], to id: Int64, db: Database) throws {
        for name in names {
            let clean = name.collapsingWhitespace()
            guard !clean.isEmpty else { continue }
            var tagId = try Int64.fetchOne(db, sql: "SELECT id FROM tag WHERE name = ? COLLATE NOCASE", arguments: [clean])
            if tagId == nil {
                let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM tag") ?? 0
                try db.execute(sql: "INSERT INTO tag (name, color) VALUES (?, ?)", arguments: [clean, TagColor.next(after: count).rawValue])
                tagId = db.lastInsertedRowID
            }
            try db.execute(sql: "INSERT OR IGNORE INTO linkTag (linkId, tagId) VALUES (?, ?)", arguments: [id, tagId])
        }
    }

    static func allTags(_ db: Database) throws -> [Int64: TagRef] {
        var result: [Int64: TagRef] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, name, color FROM tag") {
            let tag = TagRef(id: row["id"], name: row["name"], color: TagColor(rawValue: row["color"]) ?? .vermilion)
            result[tag.id] = tag
        }
        return result
    }

    // MARK: Highlights

    @discardableResult
    public func addHighlight(linkId: Int64, anchor: HighlightAnchor, color: HighlightColor, note: String? = nil, now: Date = Date()) throws -> Highlight {
        try writer.write { db in
            try db.execute(sql: """
                INSERT INTO highlight (linkId, startOffset, endOffset, quote, prefix, suffix, color, note, createdAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [linkId, anchor.start, anchor.end, anchor.quote, anchor.prefix, anchor.suffix, color.rawValue, note?.nilIfEmpty, now])
            let id = db.lastInsertedRowID
            try Self.reindex(linkId, db: db)
            return Highlight(id: id, linkId: linkId, anchor: anchor, color: color, note: note?.nilIfEmpty, createdAt: now)
        }
    }

    /// Restores a highlight exactly (for undo).
    public func restoreHighlight(_ highlight: Highlight) throws {
        try writer.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO highlight (id, linkId, startOffset, endOffset, quote, prefix, suffix, color, note, createdAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [highlight.id, highlight.linkId, highlight.anchor.start, highlight.anchor.end, highlight.anchor.quote,
                                 highlight.anchor.prefix, highlight.anchor.suffix, highlight.color.rawValue, highlight.note, highlight.createdAt])
            try Self.reindex(highlight.linkId, db: db)
        }
    }

    public func updateHighlight(_ id: Int64, color: HighlightColor? = nil, note: String?? = nil) throws {
        try writer.write { db in
            if let color { try db.execute(sql: "UPDATE highlight SET color = ? WHERE id = ?", arguments: [color.rawValue, id]) }
            if let note { try db.execute(sql: "UPDATE highlight SET note = ? WHERE id = ?", arguments: [note?.nilIfEmpty, id]) }
            if let linkId = try Int64.fetchOne(db, sql: "SELECT linkId FROM highlight WHERE id = ?", arguments: [id]) {
                try Self.reindex(linkId, db: db)
            }
        }
    }

    public func deleteHighlight(_ id: Int64) throws {
        try writer.write { db in
            let linkId = try Int64.fetchOne(db, sql: "SELECT linkId FROM highlight WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM highlight WHERE id = ?", arguments: [id])
            if let linkId { try Self.reindex(linkId, db: db) }
        }
    }

    /// Every highlight in the library, newest first, optionally only those matching `text`.
    public func allHighlights(matching text: String = "", color: HighlightColor? = nil) throws -> [HighlightEntry] {
        try writer.read { db in
            var clauses = ["link.isDeleted = 0"]
            var arguments: [any DatabaseValueConvertible] = []
            let needle = text.trimmingCharacters(in: .whitespaces)
            if !needle.isEmpty {
                clauses.append("(highlight.quote LIKE ? OR highlight.note LIKE ? OR link.title LIKE ?)")
                let pattern = "%" + needle.replacingOccurrences(of: "%", with: "") + "%"
                arguments += [pattern, pattern, pattern]
            }
            if let color {
                clauses.append("highlight.color = ?")
                arguments.append(color.rawValue)
            }
            let rows = try Row.fetchAll(db, sql: """
                SELECT highlight.*, link.title AS linkTitle, link.url AS linkURL, link.siteName AS siteName
                FROM highlight JOIN link ON link.id = highlight.linkId
                WHERE \(clauses.joined(separator: " AND "))
                ORDER BY highlight.createdAt DESC
                """, arguments: StatementArguments(arguments))
            return rows.map { HighlightEntry(highlight: Self.highlight(from: $0), linkTitle: $0["linkTitle"], linkURL: $0["linkURL"], siteName: $0["siteName"]) }
        }
    }

    static func highlights(_ db: Database, sql: String, arguments: StatementArguments) throws -> [Highlight] {
        try Row.fetchAll(db, sql: sql, arguments: arguments).map(highlight(from:))
    }

    static func highlight(from row: Row) -> Highlight {
        Highlight(
            id: row["id"], linkId: row["linkId"],
            anchor: HighlightAnchor(start: row["startOffset"], end: row["endOffset"], quote: row["quote"], prefix: row["prefix"], suffix: row["suffix"]),
            color: HighlightColor(rawValue: row["color"]) ?? .yellow, note: row["note"], createdAt: row["createdAt"])
    }

    // MARK: Saved searches

    public func savedSearches() throws -> [SavedSearch] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM savedSearch ORDER BY position, id").compactMap { row in
                guard let data = (row["filter"] as String).data(using: .utf8),
                      let filter = try? JSONDecoder().decode(LibraryFilter.self, from: data) else { return nil }
                return SavedSearch(id: row["id"], name: row["name"], filter: filter)
            }
        }
    }

    @discardableResult
    public func addSavedSearch(name: String, filter: LibraryFilter) throws -> Int64 {
        let json = String(decoding: try JSONEncoder().encode(filter), as: UTF8.self)
        return try writer.write { db in
            let position = (try Int.fetchOne(db, sql: "SELECT max(position) FROM savedSearch") ?? 0) + 1
            try db.execute(sql: "INSERT INTO savedSearch (name, filter, position) VALUES (?, ?, ?)", arguments: [name, json, position])
            return db.lastInsertedRowID
        }
    }

    public func renameSavedSearch(_ id: Int64, to name: String) throws {
        let clean = name.collapsingWhitespace()
        guard !clean.isEmpty else { return }
        try writer.write { db in try db.execute(sql: "UPDATE savedSearch SET name = ? WHERE id = ?", arguments: [clean, id]) }
    }

    public func deleteSavedSearch(_ id: Int64) throws {
        try writer.write { db in try db.execute(sql: "DELETE FROM savedSearch WHERE id = ?", arguments: [id]) }
    }

    // MARK: Images

    public func recordImage(linkId: Int64, source: String, file: String, bytes: Int, now: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO image (linkId, source, file, bytes, lastUsedAt) VALUES (?, ?, ?, ?, ?)",
                           arguments: [linkId, source, file, bytes, now])
        }
    }

    public func setLeadImageFile(_ id: Int64, file: String?) throws {
        try writer.write { db in try db.execute(sql: "UPDATE link SET leadImageFile = ? WHERE id = ?", arguments: [file, id]) }
    }

    public func touchImages(linkId: Int64, now: Date = Date()) throws {
        try writer.write { db in try db.execute(sql: "UPDATE image SET lastUsedAt = ? WHERE linkId = ?", arguments: [now, linkId]) }
    }

    public func totalImageBytes() throws -> Int {
        try writer.read { db in try Int.fetchOne(db, sql: "SELECT coalesce(sum(bytes), 0) FROM image") ?? 0 }
    }

    /// Images to remove to get under the cache limit: archived articles first, then the least recently read.
    public func imagesToEvict(toFree bytes: Int) throws -> [StoredImage] {
        try writer.read { db in
            var freed = 0
            var result: [StoredImage] = []
            let rows = try Row.fetchCursor(db, sql: """
                SELECT image.id, image.linkId, image.file, image.bytes FROM image JOIN link ON link.id = image.linkId
                ORDER BY link.isArchived DESC, image.lastUsedAt ASC
                """)
            while freed < bytes, let row = try rows.next() {
                let image = StoredImage(id: row["id"], linkId: row["linkId"], file: row["file"], bytes: row["bytes"])
                result.append(image)
                freed += image.bytes
            }
            return result
        }
    }

    public func forgetImages(_ ids: [Int64]) throws {
        try writer.write { db in
            for id in ids { try db.execute(sql: "DELETE FROM image WHERE id = ?", arguments: [id]) }
        }
    }

    // MARK: Export

    public func exportItems(filter: LibraryFilter = LibraryFilter(scope: .all), includeContent: Bool = true, onlyHighlighted: Bool = false) throws -> [ExportItem] {
        let summaries = try summaries(filter: filter, sort: .dateSaved)
        return try writer.read { db in
            var items: [ExportItem] = []
            for summary in summaries {
                let highlights = try Self.highlights(db, sql: "SELECT * FROM highlight WHERE linkId = ? ORDER BY startOffset", arguments: [summary.id])
                if onlyHighlighted, highlights.isEmpty { continue }
                var content: ArticleContent?
                if includeContent, let blob = try Data.fetchOne(db, sql: "SELECT content FROM article WHERE linkId = ?", arguments: [summary.id]) {
                    content = try? ArticleContent.decode(blob)
                }
                items.append(ExportItem(
                    id: summary.id, url: summary.url, title: summary.title, siteName: summary.siteName, author: summary.author,
                    savedAt: summary.savedAt, publishedAt: summary.publishedAt, tags: summary.tags.map(\.name), isArchived: summary.isArchived,
                    isStarred: summary.isStarred, readingMinutes: summary.readingMinutes, excerpt: summary.excerpt, content: content,
                    highlights: highlights.map { ExportHighlight(quote: $0.anchor.quote, note: $0.note, color: $0.color, createdAt: $0.createdAt) }))
            }
            return items
        }
    }

    public func imageFiles(for id: Int64) throws -> [String: String] {
        try writer.read { db in
            var images: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT source, file FROM image WHERE linkId = ?", arguments: [id]) { images[row["source"]] = row["file"] }
            return images
        }
    }

    // MARK: Search index

    static func reindex(_ id: Int64, db: Database, body: String? = nil) throws {
        guard let row = try Row.fetchOne(db, sql: "SELECT title, siteName, sortSite, author, url FROM link WHERE id = ?", arguments: [id]) else { return }
        let tags = try String.fetchAll(db, sql: "SELECT tag.name FROM linkTag JOIN tag ON tag.id = linkTag.tagId WHERE linkTag.linkId = ?", arguments: [id])
        let highlights = try Row.fetchAll(db, sql: "SELECT quote, note FROM highlight WHERE linkId = ?", arguments: [id])
            .map { [($0["quote"] as String), ($0["note"] as String?) ?? ""].joined(separator: " ") }
        let text: String
        if let body {
            text = body
        } else {
            text = try String.fetchOne(db, sql: "SELECT body FROM searchIndex WHERE rowid = ?", arguments: [id]) ?? ""
        }
        let host = URL(string: row["url"] as String).map(LinkCleaner.displayHost) ?? ""
        let site = [(row["siteName"] as String?) ?? "", host, (row["author"] as String?) ?? ""].joined(separator: " ")
        try db.execute(sql: "DELETE FROM searchIndex WHERE rowid = ?", arguments: [id])
        try db.execute(sql: "INSERT INTO searchIndex (rowid, title, site, tags, highlights, body) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [id, row["title"] as String, site, tags.joined(separator: " "), highlights.joined(separator: "\n"), text])
    }

    static func reindexAll(withTag tagId: Int64, db: Database) throws {
        for id in try Int64.fetchAll(db, sql: "SELECT linkId FROM linkTag WHERE tagId = ?", arguments: [tagId]) {
            try reindex(id, db: db)
        }
    }
}

/// Keeps a change observation alive; it stops when released or cancelled.
public final class LibraryObservation {
    private let cancellable: AnyDatabaseCancellable
    init(_ cancellable: AnyDatabaseCancellable) { self.cancellable = cancellable }
    public func cancel() { cancellable.cancel() }
}

/// Turns what a person types into an FTS5 query: every word must match, as a prefix, in any column.
public enum SearchQuery {
    public static func fts(_ text: String) -> String? {
        var terms: [String] = []
        var current = ""
        var inQuotes = false
        func flush() {
            let term = current.trimmingCharacters(in: .whitespaces)
            current = ""
            guard !term.isEmpty else { return }
            terms.append(term)
        }
        var phrases: [String] = []
        for character in text {
            if character == "\"" {
                if inQuotes {
                    let phrase = current.trimmingCharacters(in: .whitespaces)
                    if !phrase.isEmpty { phrases.append(phrase) }
                    current = ""
                } else {
                    flush()
                }
                inQuotes.toggle()
            } else if character.isWhitespace && !inQuotes {
                flush()
            } else {
                current.append(character)
            }
        }
        if inQuotes { phrases.append(current.trimmingCharacters(in: .whitespaces)) ; current = "" } else { flush() }
        var parts: [String] = []
        for term in terms {
            // Keep letters, numbers and inner punctuation the tokenizer splits on anyway.
            let cleaned = term.replacingOccurrences(of: "\"", with: "")
            guard cleaned.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            parts.append("\"" + cleaned + "\"*")
        }
        for phrase in phrases where phrase.contains(where: { $0.isLetter || $0.isNumber }) {
            parts.append("\"" + phrase.replacingOccurrences(of: "\"", with: "") + "\"")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " AND ")
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
