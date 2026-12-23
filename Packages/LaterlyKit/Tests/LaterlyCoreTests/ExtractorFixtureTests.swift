import Foundation
import Testing
@testable import LaterlyCore

struct FixtureExpectation: Decodable, Sendable, CustomTestStringConvertible {
    var name: String
    var title: String
    var mustContain: [String]
    var mustNotContain: [String]
    var minImages: Int
    var author: String?
    var hasCode: Bool
    var hasTable: Bool
    var hasQuote: Bool
    var completeness: String
    var kind: String
    var siteName: String?
    var year: Int?

    var testDescription: String { name }

    static let all: [FixtureExpectation] = {
        guard let url = Bundle.module.url(forResource: "Fixtures/expectations", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([FixtureExpectation].self, from: data)) ?? []
    }()

    func load() throws -> (String, URL) {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/pages/\(name)", withExtension: "html"))
        let data = try Data(contentsOf: url)
        return (HTMLParser.decode(data), URL(string: "https://fixtures.example.com/\(name)/index.html")!)
    }
}

@Suite("Extractor on saved pages")
struct ExtractorFixtureTests {
    @Test("There are at least forty fixture pages")
    func fixtureCount() {
        #expect(FixtureExpectation.all.count >= 40)
    }

    @Test("Body kept, clutter gone, images present", arguments: FixtureExpectation.all)
    func extracts(_ fixture: FixtureExpectation) throws {
        let (html, url) = try fixture.load()
        let article = ArticleExtractor.extract(html: html, url: url)
        let text = article.content.plainText

        #expect(article.title == fixture.title, "title")
        for phrase in fixture.mustContain {
            #expect(text.contains(phrase), "kept: \(phrase)")
        }
        for phrase in fixture.mustNotContain {
            #expect(!text.contains(phrase), "removed: \(phrase)")
        }
        #expect(article.content.images.count >= fixture.minImages, "images: \(article.content.images.count)")
        #expect(article.completeness.rawValue == fixture.completeness, "completeness")
        #expect(article.kind.rawValue == fixture.kind, "kind")
        if let author = fixture.author { #expect(article.author == author, "author") }
        if let site = fixture.siteName { #expect(article.siteName == site, "site") }
        if let year = fixture.year {
            let published = try #require(article.publishedAt, "published date")
            #expect(Calendar(identifier: .gregorian).component(.year, from: published) == year)
        }
        let blocks = flatten(article.content.blocks)
        if fixture.hasCode { #expect(blocks.contains { if case .code = $0 { true } else { false } }, "code block") }
        if fixture.hasTable { #expect(blocks.contains { if case .table = $0 { true } else { false } }, "table") }
        if fixture.hasQuote { #expect(blocks.contains { if case .quote = $0 { true } else { false } }, "quote") }
        // The title is shown above the article, so it is not repeated as the first heading.
        if case let .heading(_, runs)? = article.content.blocks.first {
            #expect(runs.plainText != fixture.title)
        }
        // Every image and link is an absolute web address; nothing else survives.
        for image in article.content.images {
            #expect(image.source.hasPrefix("http://") || image.source.hasPrefix("https://"))
        }
    }

    func flatten(_ blocks: [Block]) -> [Block] {
        blocks.flatMap { block -> [Block] in
            switch block {
            case let .quote(inner): [block] + flatten(inner)
            case let .list(_, _, items): [block] + items.flatMap(flatten)
            default: [block]
            }
        }
    }

    @Test("Extraction is fast enough to never be noticed")
    func speed() throws {
        let fixtures = FixtureExpectation.all
        let pages = try fixtures.map { try $0.load() }
        let start = Date()
        for (html, url) in pages { _ = ArticleExtractor.extract(html: html, url: url) }
        let perPage = Date().timeIntervalSince(start) / Double(max(pages.count, 1))
        #expect(perPage < 0.1, "average \(perPage * 1000) ms per page")
    }
}

/// `LATERLY_DUMP=name swift test --filter dump` prints what the extractor keeps from one fixture.
@Test func dump() throws {
    guard let name = ProcessInfo.processInfo.environment["LATERLY_DUMP"] else { return }
    for fixture in FixtureExpectation.all where name.split(separator: ",").contains(Substring(fixture.name)) {
        let (html, url) = try fixture.load()
        let article = ArticleExtractor.extract(html: html, url: url)
        print("=== \(fixture.name): \(article.title) [\(article.completeness)] images=\(article.content.images.count)")
        print(article.content.canonicalText)
    }
}
