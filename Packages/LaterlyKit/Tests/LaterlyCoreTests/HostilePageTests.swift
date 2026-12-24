import Foundation
import Testing
@testable import LaterlyCore

/// Processor time used by `body`, so a busy Mac doesn't fail a speed check. Runs on a thread with the same
/// stack as `ArticleExtractor.extractInBackground`.
func processorSeconds(_ body: @escaping @Sendable () -> Void) async -> Double {
    await withCheckedContinuation { continuation in
        let thread = Thread {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            body()
            continuation.resume(returning: Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9)
        }
        thread.stackSize = 8 << 20
        thread.start()
    }
}

/// Pages are written by strangers, and a link whose page stops the app is fetched again at every launch.
@Suite("Hostile pages")
struct HostilePageTests {
    static let url = URL(string: "https://hostile.example/page")!
    static let filler = (0..<12).map { "<p>Paragraph \($0) with enough words, commas, and detail to read as a real article about the harbour and the ferry.</p>" }.joined()

    @Test("Absurd numbers are ignored", arguments: ["9223372036854775807", "99999999999999999999999", "-9223372036854775808", "1e999", "inf", "nan", "-1"])
    func absurdNumbers(_ number: String) throws {
        let html = """
        <html><head><title>Numbers</title><meta property="video:duration" content="\(number)">
        <script type="application/ld+json">{"@type":"VideoObject","name":"V","duration":"PT\(number)H\(number)M\(number)S"}</script></head><body><article>
        <img src="/a.jpg" width="\(number)" height="\(number)" srcset="/a.jpg \(number)x, /b.jpg \(number)w">
        <ol start="\(number)"><li>One item, with words</li><li>Two items, with words</li></ol>\(Self.filler)</article></body></html>
        """
        let article = ArticleExtractor.extract(html: html, url: Self.url)
        #expect(article.content.plainText.contains("Two items"))
        #expect(try ArticleContent.decode(article.content.encoded()) == article.content)
        #expect(DateParsing.isoDurationSeconds("PT" + String(repeating: "9999H", count: 100_000)) == nil)
        #expect(DateParsing.isoDurationSeconds("PT1H2M3S") == 3723)
    }

    @Test("Deep nesting never crashes, and plain containers keep the text", arguments: ["div", "blockquote", "ul><li", "span", "b", "section", "table><tr><td"])
    func deepNesting(_ tags: String) async throws {
        let html = "<html><body><article>" + String(repeating: "<\(tags)>", count: 10_000) + "<p>The deepest words, kept.</p>" + Self.filler
        let content = await ArticleExtractor.extractInBackground(html: html, url: Self.url).content
        // Thousands of nested tables read as layout and may be dropped as clutter.
        if !tags.hasPrefix("table") { #expect(content.plainText.contains("Paragraph 11")) }
        #expect(try ArticleContent.decode(content.encoded()) == content, "stored articles can be read back")
        _ = ExportWriters.articleHTML(ExportItem(id: 1, url: "https://a.test", title: "t", savedAt: Date(), content: content))
    }

    @Test("Long and broken pages finish", arguments: ["paragraphs", "breaks", "links", "unclosed", "attributes", "comments"])
    func longPages(_ shape: String) async {
        let body: String = switch shape {
        case "paragraphs": (0..<4000).map { "<p>Line \($0), with a few words, and more of them to count.</p>" }.joined()
        case "breaks": (0..<3000).map { "Line \($0), with a few words<br><br>" }.joined()
        case "links": (0..<4000).map { "<a href='/\($0)'>Link \($0)</a> " }.joined()
        case "unclosed": String(repeating: "<div><p>text <b>bold <a href='/x'>x", count: 1500)
        case "attributes": "<p " + (0..<20_000).map { "a\($0)='1'" }.joined(separator: " ") + ">text</p>"
        default: String(repeating: "<!-- <p> --", count: 20_000)
        }
        let html = "<html><body><article>\(body)</article></body></html>"
        let time = await processorSeconds { _ = ArticleExtractor.extract(html: html, url: Self.url) }
        print("PERF \(shape) (\(html.utf8.count / 1024) KB): \(time) s")
        #expect(time < 20)
    }

    @Test("A spreadsheet never runs a page's title")
    func csvFormulas() throws {
        let item = ExportItem(id: 1, url: "https://a.test/x", title: "=HYPERLINK(\"https://evil.test\")", siteName: "+1", savedAt: Date(timeIntervalSince1970: 1_700_000_000),
                              tags: ["-a"], excerpt: "@x\r\ny")
        let csv = ExportWriters.csv([item])
        let row = try #require(CSV.parse(csv).last)
        #expect(row[1] == "'=HYPERLINK(\"https://evil.test\")" && row[2] == "'+1" && row[6] == "'-a")
        #expect(CSV.escape("a\r\nb") == "\"a\r\nb\"")
        // Laterly reads its own file back unchanged.
        let link = try #require(try Importer.read(data: Data(csv.utf8), filename: "Laterly.csv").links.first)
        #expect(link.title == item.title && link.tags == ["-a"])
    }
}
