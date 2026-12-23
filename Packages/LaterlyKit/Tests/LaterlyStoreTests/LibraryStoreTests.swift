import Foundation
import Testing
import LaterlyCore
@testable import LaterlyStore

@Suite("Library store")
struct LibraryStoreTests {
    func page(_ title: String, body: String, words: Int? = nil) -> StoredPage {
        let content = ArticleContent(blocks: [.paragraph(runs: [InlineRun(body)])])
        return StoredPage(title: title, siteName: "Example", kind: .article, completeness: .full, content: content,
                          plainText: content.plainText, wordCount: words ?? body.split(separator: " ").count)
    }

    @Test func savingTheSamePageTwiceKeepsOne() throws {
        let store = try LibraryStore()
        let first = try store.save(url: URL(string: "https://www.example.com/a?utm_source=x")!, tags: ["one"], source: .paste)
        try store.setArchived([first.id], true)
        let second = try store.save(url: URL(string: "http://example.com/a/")!, tags: ["Two"], source: .share)
        #expect(first.isNew)
        #expect(!second.isNew)
        #expect(first.id == second.id)
        let summary = try #require(try store.summary(id: first.id))
        #expect(!summary.isArchived, "a duplicate save brings the link back to Unread")
        #expect(summary.tags.map(\.name) == ["one", "Two"])
        #expect(summary.url == "https://www.example.com/a")
        #expect(try store.counts().all == 1)
    }

    @Test func savingIsFast() throws {
        let store = try LibraryStore()
        let start = Date()
        for index in 0..<200 {
            try store.save(url: URL(string: "https://example.com/item/\(index)")!, source: .paste)
        }
        let perSave = Date().timeIntervalSince(start) / 200
        #expect(perSave < 0.1, "\(perSave * 1000) ms per save")
    }

    @Test func importMergesDuplicates() throws {
        let store = try LibraryStore()
        try store.save(url: URL(string: "https://example.com/existing")!, tags: ["mine"], source: .paste)
        let links = [
            ImportedLink(url: URL(string: "https://example.com/existing?utm_medium=x")!, title: "Existing", savedAt: Date(timeIntervalSince1970: 100), tags: ["imported"], isStarred: true),
            ImportedLink(url: URL(string: "https://example.com/new")!, title: "New", tags: ["imported"], isArchived: true),
            ImportedLink(url: URL(string: "https://www.example.com/new/")!, title: "New again", tags: ["again"]),
        ]
        let summary = try store.importLinks(links)
        #expect(summary.added == 1)
        #expect(summary.merged == 2)
        let all = try store.summaries(filter: LibraryFilter(scope: .all))
        #expect(all.count == 2)
        let existing = try #require(all.first { $0.url.hasSuffix("existing") })
        #expect(existing.isStarred)
        #expect(existing.savedAt == Date(timeIntervalSince1970: 100))
        #expect(Set(existing.tags.map(\.name)) == ["mine", "imported"])
        let new = try #require(all.first { $0.url.hasSuffix("new") })
        #expect(Set(new.tags.map(\.name)) == ["imported", "again"])
    }

    @Test func pocketExportImportsInBatches() throws {
        let store = try LibraryStore()
        var links: [ImportedLink] = []
        for index in 0..<1850 { links.append(ImportedLink(url: URL(string: "http://127.0.0.1:8765/p.html?item=\(index)")!, tags: ["t\(index % 5)"])) }
        for index in 0..<150 { links.append(ImportedLink(url: URL(string: "http://127.0.0.1:8765/p.html?item=\(index * 11)&utm_source=pocket")!, tags: ["dup"])) }
        let start = Date()
        let summary = try store.importLinks(links)
        let elapsed = Date().timeIntervalSince(start)
        #expect(summary.added == 1850)
        #expect(summary.merged == 150)
        #expect(elapsed < 10, "import took \(elapsed) s")
        #expect(try store.nextJobs(limit: 5).count == 5)
    }

    @Test func searchFindsTitlesSitesTagsHighlightsAndText() throws {
        let store = try LibraryStore()
        let a = try store.save(url: URL(string: "https://harbour.example.com/a")!, tags: ["maritime"], source: .paste)
        try store.storePage(page("Ferry timetables", body: "The crossing takes forty minutes in calm weather."), for: a.id)
        let b = try store.save(url: URL(string: "https://kitchen.example.org/b")!, source: .paste)
        try store.storePage(page("Onion soup", body: "Cook the onions slowly until golden."), for: b.id)
        let text = try store.detail(id: b.id)!.content!.canonicalText
        let range = (text as NSString).range(of: "onions slowly")
        try store.addHighlight(linkId: b.id, anchor: HighlightAnchor.make(range: range, in: text)!, color: .green, note: "caramel")

        func search(_ query: String) throws -> [Int64] { try store.summaries(filter: LibraryFilter(scope: .all, text: query)).map(\.id) }
        #expect(try search("ferry") == [a.id])
        #expect(try search("forty minutes") == [a.id])
        #expect(try search("maritime") == [a.id])
        #expect(try search("kitchen") == [b.id])
        #expect(try search("caramel") == [b.id])
        #expect(try search("gold") == [b.id], "prefix match")
        #expect(try search("\"calm weather\"") == [a.id])
        #expect(try search("cafe\"") == [])
        #expect(try search("  ") .count == 2)
    }

    @Test func filtersAndSorts() throws {
        let store = try LibraryStore()
        let short = try store.save(url: URL(string: "https://a.example.com/short")!, tags: ["x"], source: .paste, savedAt: Date(timeIntervalSince1970: 1000))
        try store.storePage(page("Short", body: "few words", words: 200), for: short.id)
        let long = try store.save(url: URL(string: "https://b.example.com/long")!, source: .paste, savedAt: Date(timeIntervalSince1970: 2000))
        try store.storePage(page("Long", body: "many words", words: 6000), for: long.id)
        try store.setStarred([short.id], true)
        try store.setArchived([long.id], true)

        #expect(try store.summaries(filter: LibraryFilter(scope: .unread)).map(\.id) == [short.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .archive)).map(\.id) == [long.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .starred)).map(\.id) == [short.id])
        #expect(try store.summaries(filter: BuiltInSearch.untagged.filter).map(\.id) == [long.id])
        #expect(try store.summaries(filter: BuiltInSearch.longReads.filter).map(\.id) == [long.id])
        #expect(try store.summaries(filter: BuiltInSearch.quickReads.filter).map(\.id) == [short.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .all, tag: "X")).map(\.id) == [short.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .all), sort: .length).map(\.id) == [long.id, short.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .all), sort: .length, ascending: true).map(\.id) == [short.id, long.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .all), sort: .dateSaved).map(\.id) == [long.id, short.id])
        #expect(try store.summaries(filter: LibraryFilter(scope: .all), sort: .site).map(\.id) == [long.id, short.id], "Example sorts the same; then newest")
        let counts = try store.counts()
        #expect(counts.unread == 1 && counts.archive == 1 && counts.starred == 1 && counts.all == 2)
    }

    @Test func failuresRetryThenGiveUpOnGonePages() throws {
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://example.com/dead")!, source: .paste)
        let now = Date()
        try store.markFailed(link.id, reason: "The page is gone (error 404).", gone: true, now: now)
        #expect(try store.summary(id: link.id)?.state == .failed)
        #expect(try store.nextJobs(limit: 5, now: now).isEmpty, "not before its retry time")
        #expect(try store.nextJobs(limit: 5, now: now.addingTimeInterval(3600)).map(\.id) == [link.id])
        try store.markFailed(link.id, reason: "gone", gone: true, now: now)
        try store.markFailed(link.id, reason: "gone", gone: true, now: now)
        #expect(try store.summary(id: link.id)?.state == .gone)
        #expect(try store.nextJobs(limit: 5, now: now.addingTimeInterval(86400 * 30)).isEmpty)
        #expect(try store.counts().needsAttention == 1)
        try store.retry([link.id])
        #expect(try store.nextJobs(limit: 5).map(\.id) == [link.id])
    }

    @Test func interruptedFetchesGoBackToTheQueue() throws {
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://example.com/x")!, source: .paste)
        try store.markFetching(link.id)
        #expect(try store.nextJobs(limit: 1).isEmpty)
        try store.resetInterruptedFetches()
        #expect(try store.nextJobs(limit: 1).map(\.id) == [link.id])
    }

    @Test func highlightsAndTags() throws {
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://example.com/h")!, source: .paste)
        try store.storePage(page("Highlights", body: "One two three four five."), for: link.id)
        let text = try store.detail(id: link.id)!.content!.canonicalText
        let anchor = try #require(HighlightAnchor.make(range: NSRange(location: 4, length: 3), in: text))
        let highlight = try store.addHighlight(linkId: link.id, anchor: anchor, color: .blue, note: "a note")
        try store.updateHighlight(highlight.id, color: .pink, note: .some("edited"))
        let all = try store.allHighlights()
        #expect(all.count == 1)
        #expect(all[0].highlight.color == .pink)
        #expect(all[0].highlight.note == "edited")
        #expect(all[0].highlight.anchor.quote == "two")
        #expect(try store.allHighlights(matching: "edit").count == 1)
        #expect(try store.allHighlights(matching: "zebra").isEmpty)
        try store.deleteHighlight(highlight.id)
        #expect(try store.allHighlights().isEmpty)
        try store.restoreHighlight(highlight)
        #expect(try store.allHighlights().count == 1)

        try store.addTag("reading", to: [link.id])
        let tag = try #require(try store.tags().first)
        try store.renameTag(tag.id, to: "Later")
        #expect(try store.summaries(filter: LibraryFilter(scope: .all, text: "later")).count == 1)
        try store.setTagColor(tag.id, .sage)
        #expect(try store.tags().first?.tag.color == .sage)
        try store.deleteTag(tag.id)
        #expect(try store.summary(id: link.id)?.tags.isEmpty == true)
    }

    @Test func deleteIsUndoableThenPurged() throws {
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://example.com/d")!, source: .paste)
        try store.recordImage(linkId: link.id, source: "https://example.com/i.jpg", file: "\(link.id)/i.jpg", bytes: 10)
        try store.setDeleted([link.id], true)
        #expect(try store.counts().all == 0)
        try store.setDeleted([link.id], false)
        #expect(try store.counts().all == 1)
        try store.setDeleted([link.id], true)
        let files = try store.purgeDeleted()
        #expect(files.images == ["\(link.id)/i.jpg"])
        #expect(try store.summary(id: link.id) == nil)
        #expect(try store.summaries(filter: LibraryFilter(scope: .all, text: "example")).isEmpty)
    }

    @Test func savedSearches() throws {
        let store = try LibraryStore()
        #expect(try store.savedSearches().map(\.name) == ["Untagged", "Long reads", "Quick reads", "Videos"])
        let id = try store.addSavedSearch(name: "Soup", filter: LibraryFilter(scope: .all, text: "soup"))
        try store.renameSavedSearch(id, to: "Soups")
        #expect(try store.savedSearches().last?.name == "Soups")
        #expect(try store.savedSearches().last?.filter.text == "soup")
        try store.deleteSavedSearch(id)
        #expect(try store.savedSearches().count == 4)
    }

    @Test func imageEvictionStartsWithArchivedArticles() throws {
        let store = try LibraryStore()
        let reading = try store.save(url: URL(string: "https://example.com/reading")!, source: .paste)
        let archived = try store.save(url: URL(string: "https://example.com/archived")!, source: .paste)
        try store.recordImage(linkId: reading.id, source: "r", file: "r.jpg", bytes: 100, now: Date(timeIntervalSince1970: 1))
        try store.recordImage(linkId: archived.id, source: "a", file: "a.jpg", bytes: 100, now: Date(timeIntervalSince1970: 2))
        try store.setArchived([archived.id], true)
        #expect(try store.totalImageBytes() == 200)
        #expect(try store.imagesToEvict(toFree: 50).map(\.file) == ["a.jpg"])
        #expect(try store.imagesToEvict(toFree: 150).map(\.file) == ["a.jpg", "r.jpg"])
    }

    @Test func refusesANewerLibraryAndReportsDamage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Library.sqlite")
        do {
            let store = try LibraryStore(url: url)
            try store.writer.write { db in try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99-from-the-future')") }
        }
        #expect(throws: LibraryStore.StoreError.newerFormat) { try LibraryStore(url: url) }

        let damaged = folder.appendingPathComponent("Damaged.sqlite")
        try Data(repeating: 0x41, count: 8192).write(to: damaged)
        #expect(throws: LibraryStore.StoreError.damaged) { try LibraryStore(url: damaged) }
    }

    @Test("Search across 20,000 articles takes under 100 ms")
    func searchPerformance() throws {
        let store = try LibraryStore()
        let words = ["harbour", "ferry", "soup", "onion", "timetable", "bicycle", "wheel", "archive", "museum", "garden", "mountain",
                     "orchestra", "language", "bees", "tram", "map", "storm", "market", "quay", "workshop", "lighthouse", "barley"]
        var generator = SystemRandomNumberGenerator()
        try store.writer.write { db in
            for index in 0..<20_000 {
                let body = (0..<400).map { _ in words.randomElement(using: &generator)! }.joined(separator: " ")
                try db.execute(sql: "INSERT INTO link (url, dedupeKey, title, sortSite, savedAt, state, readingMinutes) VALUES (?, ?, ?, ?, ?, 'ready', 2)",
                               arguments: ["https://site\(index % 300).example.com/\(index)", "k\(index)", "Article \(index) about \(words[index % words.count])",
                                           "site\(index % 300).example.com", Date(timeIntervalSince1970: Double(index))])
                try LibraryStore.reindex(db.lastInsertedRowID, db: db, body: body + (index == 12345 ? " zeppelin" : ""))
            }
        }
        _ = try store.summaries(filter: LibraryFilter(scope: .all, text: "warm"))
        var timings: [TimeInterval] = []
        for query in ["zeppelin", "harb", "ferry timetable", "Article 1999", "site42"] {
            let start = Date()
            let results = try store.summaries(filter: LibraryFilter(scope: .all, text: query), limit: 500)
            timings.append(Date().timeIntervalSince(start))
            #expect(!results.isEmpty, "\(query)")
        }
        #expect(try store.summaries(filter: LibraryFilter(scope: .all, text: "zeppelin")).count == 1)
        let worst = timings.max() ?? 0
        print("Search over 20,000 articles: worst \(Int(worst * 1000)) ms, timings \(timings.map { Int($0 * 1000) })")
        #expect(worst < 0.1, "worst \(worst * 1000) ms")
        let listStart = Date()
        let all = try store.summaries(filter: LibraryFilter(scope: .all))
        let listTime = Date().timeIntervalSince(listStart)
        print("Listing 20,000 articles: \(Int(listTime * 1000)) ms")
        #expect(all.count == 20_000)
        #expect(listTime < 1.0)
    }
}
