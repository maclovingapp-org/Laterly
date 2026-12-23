import Foundation
import Testing
@testable import LaterlyCore

@Suite("HTML parser")
struct HTMLParserTests {
    @Test func unclosedParagraphsAndListItems() {
        let document = HTMLParser.parse("<body><p>One<p>Two<ul><li>A<li>B</ul><p>Three</body>")
        #expect(document.elements("p").map(\.normalizedText) == ["One", "Two", "Three"])
        #expect(document.elements("li").map(\.normalizedText) == ["A", "B"])
    }

    @Test func scriptsAndStylesNeverReachTheTree() {
        let document = HTMLParser.parse("<p>Hi<script>alert('<p>x</p>')</script><style>p{}</style> there</p>")
        #expect(document.normalizedText == "Hi there")
    }

    @Test func entitiesAndAttributes() {
        let document = HTMLParser.parse(#"<a href="/x?a=1&amp;b=2" title='It&#8217;s'>Caf&eacute; &mdash; &#x1F600; &copy 2020</a>"#)
        let link = document.firstElement("a")
        #expect(link?.attribute("href") == "/x?a=1&b=2")
        #expect(link?.attribute("title") == "It\u{2019}s")
        #expect(link?.normalizedText == "Café \u{2014} 😀 © 2020")
    }

    @Test func strayEndTagsDoNotBreakTables() {
        let document = HTMLParser.parse("<table><tr><td>A</div></td><td>B</td></tr></table><p>After</p>")
        #expect(document.elements("td").count == 2)
        #expect(document.elements("p").first?.normalizedText == "After")
    }

    @Test func charsetDetection() {
        let latin = Data("<meta charset=\"iso-8859-1\"><p>caf\u{e9}</p>".data(using: .isoLatin1)!)
        #expect(HTMLParser.decode(latin).contains("café"))
        let utf8 = Data("<p>café</p>".utf8)
        #expect(HTMLParser.decode(utf8).contains("café"))
    }
}

@Suite("Links")
struct LinkTests {
    @Test func tracking() throws {
        let url = URL(string: "https://Example.com/story?id=4&utm_source=x&utm_medium=y&fbclid=abc#utm_campaign=z")!
        #expect(LinkCleaner.clean(url)?.absoluteString == "https://example.com/story?id=4")
    }

    @Test func dedupeKeysMatchTheSamePage() {
        let a = LinkCleaner.dedupeKey(URL(string: "http://www.example.com/a/b/?utm_source=x")!)
        let b = LinkCleaner.dedupeKey(URL(string: "https://example.com/a/b#section")!)
        let c = LinkCleaner.dedupeKey(URL(string: "https://example.com/a/b/amp")!)
        #expect(a == b)
        #expect(b == c)
        #expect(LinkCleaner.dedupeKey(URL(string: "https://youtu.be/abc123")!) == LinkCleaner.dedupeKey(URL(string: "https://www.youtube.com/watch?v=abc123&si=xyz")!))
        #expect(LinkCleaner.dedupeKey(URL(string: "https://example.com/a?b=1&c=2")!) == LinkCleaner.dedupeKey(URL(string: "https://example.com/a?c=2&b=1")!))
        #expect(LinkCleaner.dedupeKey(URL(string: "https://example.com/a?page=2")!) != LinkCleaner.dedupeKey(URL(string: "https://example.com/a?page=3")!))
    }

    @Test func parsingTypedText() {
        #expect(LinkCleaner.parse("example.com/page")?.absoluteString == "https://example.com/page")
        #expect(LinkCleaner.parse("  https://example.com  ")?.host() == "example.com")
        #expect(LinkCleaner.parse("not a link") == nil)
        #expect(LinkCleaner.parse("javascript:alert(1)") == nil)
        #expect(LinkCleaner.parse("hello") == nil)
    }

    @Test func linksInText() {
        let text = "Read https://a.example.com/one and https://b.example.com/two?utm_source=x, then https://a.example.com/one again."
        #expect(LinkCleaner.links(in: text).map(\.absoluteString) == ["https://a.example.com/one", "https://b.example.com/two"])
    }

    @Test func resolver() {
        let base = URL(string: "https://example.com/blog/post.html")!
        #expect(LinkResolver.absolute("../img/a.jpg", base: base) == "https://example.com/img/a.jpg")
        #expect(LinkResolver.absolute("//cdn.example.com/a.jpg", base: base) == "https://cdn.example.com/a.jpg")
        #expect(LinkResolver.absolute("javascript:void(0)", base: base) == nil)
        #expect(LinkResolver.absolute("data:image/png;base64,xx", base: base) == nil)
        #expect(LinkResolver.absolute("#top", base: base) == nil)
    }
}

@Suite("Article content")
struct ArticleContentTests {
    let content = ArticleContent(blocks: [
        .heading(level: 2, runs: [InlineRun("Start")]),
        .paragraph(runs: [InlineRun("Hello "), InlineRun("world", style: .bold, link: "https://example.com")]),
        .list(ordered: true, start: 3, items: [[.paragraph(runs: [InlineRun("three")])], [.paragraph(runs: [InlineRun("four")])]]),
        .image(ArticleImage(source: "https://example.com/a.jpg", alt: "A", caption: [InlineRun("Caption")])),
        .table(rows: [[TableCell(runs: [InlineRun("h")], isHeader: true), TableCell(runs: [InlineRun("i")], isHeader: true)], [TableCell(runs: [InlineRun("1")])]]),
        .code(text: "let x = 1\nprint(x)", language: "swift"),
    ])

    @Test func canonicalText() {
        #expect(content.canonicalText == "Start\nHello world\n3. three\n4. four\n\u{FFFC}\nCaption\nh\ni\n1\n\nlet x = 1\nprint(x)\n")
        #expect(!content.plainText.contains("\u{FFFC}"))
    }

    @Test func roundTripsThroughStorage() throws {
        let data = try content.encoded()
        let decoded = try ArticleContent.decode(data)
        #expect(decoded == content)
    }

    @Test func refusesNewerFormats() throws {
        let newer = ArticleContent(blocks: [], version: ArticleContent.currentVersion + 1)
        let data = try newer.encoded()
        #expect(throws: ArticleContent.DecodingError.newerFormat(ArticleContent.currentVersion + 1)) { try ArticleContent.decode(data) }
        #expect(throws: ArticleContent.DecodingError.damaged) { try ArticleContent.decode(Data("nonsense".utf8)) }
    }

    @Test func readingTime() {
        #expect(ReadingTime.minutes(forWords: 0) == 1)
        #expect(ReadingTime.minutes(forWords: 230) == 1)
        #expect(ReadingTime.minutes(forWords: 231) == 2)
        #expect(ReadingTime.minutes(forWords: 4600) == 20)
    }
}

@Suite("Highlight anchors")
struct HighlightAnchorTests {
    @Test func findsTheHighlightAgainAfterTheTextMoves() throws {
        let original = "Intro.\nThe quick brown fox jumps over the lazy dog.\nEnd.\n"
        let range = (original as NSString).range(of: "brown fox")
        let anchor = try #require(HighlightAnchor.make(range: range, in: original))
        #expect(anchor.resolve(in: original) == range)
        let moved = "A new first paragraph appeared.\n" + original
        let found = try #require(anchor.resolve(in: moved))
        #expect((moved as NSString).substring(with: found) == "brown fox")
        #expect(anchor.resolve(in: "Nothing like it here.") == nil)
    }
}

@Suite("Import")
struct ImportTests {
    func fixtureData(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func pocketExportWithTwoThousandLinks() throws {
        let result = try Importer.read(data: fixtureData("pocket-export-2000.csv"), filename: "part_000000.csv")
        #expect(result.format == .pocketCSV)
        #expect(result.links.count == 2000)
        #expect(Set(result.links.map { LinkCleaner.dedupeKey($0.url) }).count == 1850)
        #expect(result.links.filter(\.isArchived).count == 463)
        #expect(result.links[1].tags == ["work"])
        #expect(result.links.last?.tags == ["duplicate", "merged"])
        #expect(result.links[0].savedAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func pocketHTML() throws {
        let html = """
        <!DOCTYPE html><html><head><title>Pocket Export</title></head><body>
        <h1>Unread</h1><ul><li><a href="https://example.com/a" time_added="1600000000" tags="one,two">Article A</a></li></ul>
        <h1>Read Archive</h1><ul><li><a href="https://example.com/b" time_added="1600000100" tags="">https://example.com/b</a></li></ul></body></html>
        """
        let result = try Importer.read(data: Data(html.utf8))
        #expect(result.format == .pocketHTML)
        #expect(result.links.map(\.isArchived) == [false, true])
        #expect(result.links[0].tags == ["one", "two"])
        #expect(result.links[1].title == nil)
    }

    @Test func instapaper() throws {
        let csv = """
        URL,Title,Selection,Folder,Timestamp,Tags
        https://example.com/1,One,,Unread,1600000000,"[""reading""]"
        https://example.com/2,Two,,Archive,1600000001,[]
        https://example.com/3,Three,"A, quoted selection",Starred,1600000002,[]
        https://example.com/4,Four,,Essays,1600000003,[]
        """
        let result = try Importer.read(data: Data(csv.utf8))
        #expect(result.format == .instapaperCSV)
        #expect(result.links.map(\.isArchived) == [false, true, false, false])
        #expect(result.links[2].isStarred)
        #expect(result.links[0].tags == ["reading"])
        #expect(result.links[3].tags == ["Essays"])
    }

    @Test func raindrop() throws {
        let csv = """
        id,title,note,excerpt,url,folder,tags,created,cover,highlights,favorite
        1,First,,An excerpt,https://example.com/r1,Reading/Essays,"long, slow",2024-01-02T03:04:05.000Z,,,true
        2,Second,,,https://example.com/r2,Unsorted,,2024-01-03T03:04:05.000Z,,,false
        """
        let result = try Importer.read(data: Data(csv.utf8))
        #expect(result.format == .raindropCSV)
        #expect(result.links[0].tags == ["long", "slow", "Essays"])
        #expect(result.links[0].isStarred)
        #expect(result.links[1].tags.isEmpty)
    }

    @Test func browserBookmarks() throws {
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks Bar</H3>
            <DL><p>
                <DT><A HREF="https://example.com/top" ADD_DATE="1600000000">Top</A>
                <DT><H3>Recipes</H3>
                <DL><p>
                    <DT><A HREF="https://example.com/soup" ADD_DATE="1600000001" TAGS="dinner">Soup</A>
                </DL><p>
            </DL><p>
            <DT><A HREF="place:sort=8">Recent</A>
        </DL><p>
        """
        let result = try Importer.read(data: Data(html.utf8))
        #expect(result.format == .bookmarksHTML)
        #expect(result.links.count == 2)
        #expect(result.links[0].tags.isEmpty)
        #expect(result.links[1].tags == ["dinner", "Recipes"])
        #expect(result.links.allSatisfy { $0.isArchived })
    }

    @Test func plainListAndRejection() throws {
        let result = try Importer.read(data: Data("https://example.com/x\nhttps://example.com/y\n".utf8))
        #expect(result.format == .plainText)
        #expect(result.links.count == 2)
        #expect(throws: ImportError.unrecognized) { try Importer.read(data: Data("just some words".utf8)) }
        #expect(throws: ImportError.empty) { try Importer.read(data: Data()) }
    }

    @Test func csvQuoting() {
        #expect(CSV.parse("a,\"b,c\",\"d\"\"e\"\n1,2,3") == [["a", "b,c", "d\"e"], ["1", "2", "3"]])
        #expect(CSV.row(["x", "y,z", "q\"t"]) == "x,\"y,z\",\"q\"\"t\"")
    }
}

@Suite("Export")
struct ExportTests {
    let item = ExportItem(
        id: 7, url: "https://example.com/a", title: "A \"quoted\" <title>", siteName: "Example", author: "Ann", savedAt: Date(timeIntervalSince1970: 1_700_000_000),
        tags: ["one", "two"], isArchived: false, isStarred: true, readingMinutes: 4, excerpt: "Short.",
        content: ArticleContent(blocks: [.paragraph(runs: [InlineRun("Body with "), InlineRun("bold", style: .bold), InlineRun(" <b>not html</b>")]),
                                         .image(ArticleImage(source: "https://example.com/i.jpg", alt: "pic"))]),
        highlights: [ExportHighlight(quote: "Body with", note: "A note", color: .yellow, createdAt: Date(timeIntervalSince1970: 1_700_000_100))])

    @Test func csvRoundTripsThroughTheImporter() throws {
        let csv = ExportWriters.csv([item])
        let result = try Importer.read(data: Data(csv.utf8))
        #expect(result.format == .laterlyCSV)
        #expect(result.links.first?.title == item.title)
        #expect(result.links.first?.tags == ["one", "two"])
        #expect(result.links.first?.isStarred == true)
    }

    @Test func bookmarksRoundTrip() throws {
        let html = ExportWriters.bookmarksHTML([item])
        let result = try Importer.read(data: Data(html.utf8))
        #expect(result.links.first?.url.absoluteString == item.url)
        #expect(result.links.first?.tags == ["one", "two"])
        #expect(result.links.first?.isArchived == false)
    }

    @Test func markdownAndHTMLEscape() {
        let markdown = ExportWriters.markdown(item) { _ in "images/i.jpg" }
        #expect(markdown.contains("**bold**"))
        #expect(markdown.contains("![pic](images/i.jpg)"))
        #expect(markdown.contains("> Body with"))
        let html = ExportWriters.articleHTML(item)
        #expect(html.contains("&lt;b&gt;not html&lt;/b&gt;"))
        #expect(!html.contains("<b>not html</b>"))
        #expect(html.contains("<strong>bold</strong>"))
    }

    @Test func highlights() {
        let markdown = ExportWriters.highlightsMarkdown([item])
        #expect(markdown.contains("> Body with"))
        #expect(markdown.contains("Note: A note"))
        let csv = ExportWriters.highlightsCSV([item])
        #expect(CSV.parse(csv)[1][0] == "Body with")
    }
}
