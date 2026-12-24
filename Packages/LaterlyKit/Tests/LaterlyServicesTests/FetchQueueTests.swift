import AppKit
import Foundation
import Testing
import LaterlyCore
@testable import LaterlyFetch
import LaterlyStore
import os
@testable import LaterlyServices

/// Serves canned responses for `https://stub.test/...` so the fetch queue runs without the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status: Int
        var mime: String
        var body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: Response] = [:]
    nonisolated(unsafe) private static var requests: [String] = []

    static func set(_ path: String, _ response: Response) {
        lock.withLock { routes[path] = response }
    }

    static func requested() -> [String] { lock.withLock { requests } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path() ?? "/"
        let response = Self.lock.withLock { () -> Response? in
            Self.requests.append(path)
            return Self.routes[path]
        } ?? Response(status: 404, mime: "text/html", body: Data("Not found".utf8))
        if path.hasPrefix("/hang-up") { return client!.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
        if path.hasPrefix("/offline"), Self.requested().filter({ $0 == path }).count == 1 {
            return client!.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
        let http = HTTPURLResponse(url: request.url!, statusCode: response.status, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": response.mime])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        if path.hasPrefix("/endless") { return sendWithoutEnd(response.body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    /// Keeps sending until the app gives up. Off this thread, which has to stay free to be told to stop.
    private func sendWithoutEnd(_ chunk: Data) {
        DispatchQueue.global().async { [self] in
            for _ in 0..<2000 where !stopped.withLock({ $0 }) {
                Self.lock.withLock { Self.endlessBytes += chunk.count }
                client?.urlProtocol(self, didLoad: chunk)
                usleep(2000)
            }
        }
    }

    nonisolated(unsafe) static var endlessBytes = 0
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    override func stopLoading() { stopped.withLock { $0 = true } }
}

enum Samples {
    static func article(_ title: String, paragraphs: Int = 8, image: String? = nil) -> Data {
        let body = (0..<paragraphs).map { "<p>Paragraph \($0) of \(title), with enough words, commas, and detail to read as a real article about the harbour, the ferry and the market.</p>" }.joined()
        let img = image.map { "<figure><img src=\"\($0)\" width=\"800\" height=\"600\" alt=\"A picture\"></figure>" } ?? ""
        return Data("""
        <html><head><title>\(title)</title><meta property="og:title" content="\(title)"><meta name="author" content="Ann Writer"></head>
        <body><nav><a href="/">Home</a> <a href="/about">About</a></nav><article><h1>\(title)</h1>\(img)\(body)</article><footer>Footer text</footer></body></html>
        """.utf8)
    }

    static let paywall = Data("""
    <html><head><title>Paid story</title><script type="application/ld+json">{"@type":"NewsArticle","headline":"Paid story","isAccessibleForFree":false}</script></head>
    <body><article><h1>Paid story</h1><p>The opening paragraph is free to read, with a few words, commas, and a hint of what follows behind the wall.</p>
    <div class="paywall"><p>Subscribe to keep reading.</p></div></article></body></html>
    """.utf8)

    static let video = Data("""
    <html><head><title>Wheel truing - Video</title><meta property="og:type" content="video.other"><meta property="og:title" content="Wheel truing">
    <meta property="og:description" content="A short film about truing a wheel."><meta property="og:image" content="https://stub.test/thumb.jpg"></head>
    <body><div id="player"></div><div id="description"><p>A short film about truing a wheel with a spoke key.</p></div></body></html>
    """.utf8)

    static func jpeg(width: Int = 640, height: Int = 480) -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .jpeg, properties: [:])!
    }

    static func pdf() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: "Harbour Report"] as CFDictionary)!
        context.beginPDFPage(nil)
        let text = NSAttributedString(string: "The harbour report counts ferries, boats and visitors for the year.", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let line = CTLineCreateWithAttributedString(text)
        context.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

@Suite("Fetch queue", .serialized)
struct FetchQueueTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LaterlyTests-\(UUID().uuidString)")

    func makeQueue(_ store: LibraryStore, maxConcurrent: Int = 3, offlineRecheck: TimeInterval = 30) -> FetchQueue {
        let session = PageFetcher.makeSession(protocolClasses: [StubProtocol.self])
        return FetchQueue(store: store, fetcher: PageFetcher(session: session), images: ImageStore(root: folder.appendingPathComponent("Images"), session: session),
                          documentsFolder: folder.appendingPathComponent("Documents"), maxConcurrent: maxConcurrent, perHostSpacing: 0,
                          offlineRecheck: offlineRecheck)
    }

    @Test("A dead link, a paywalled page, a PDF and a video are each handled sensibly")
    func edgeCases() async throws {
        StubProtocol.set("/article", .init(status: 200, mime: "text/html", body: Samples.article("Harbour notes", image: "https://stub.test/img/1.jpg")))
        StubProtocol.set("/img/1.jpg", .init(status: 200, mime: "image/jpeg", body: Samples.jpeg(width: 3000, height: 2000)))
        StubProtocol.set("/paid", .init(status: 200, mime: "text/html", body: Samples.paywall))
        StubProtocol.set("/report.pdf", .init(status: 200, mime: "application/pdf", body: Samples.pdf()))
        StubProtocol.set("/watch", .init(status: 200, mime: "text/html", body: Samples.video))
        StubProtocol.set("/thumb.jpg", .init(status: 200, mime: "image/jpeg", body: Samples.jpeg()))
        StubProtocol.set("/broken", .init(status: 503, mime: "text/html", body: Data()))

        let store = try LibraryStore()
        let queue = makeQueue(store)
        let article = try store.save(url: URL(string: "https://stub.test/article?utm_source=feed")!, source: .paste)
        let dead = try store.save(url: URL(string: "https://stub.test/gone")!, source: .paste)
        let paid = try store.save(url: URL(string: "https://stub.test/paid")!, source: .paste)
        let pdf = try store.save(url: URL(string: "https://stub.test/report.pdf")!, source: .paste)
        let video = try store.save(url: URL(string: "https://stub.test/watch")!, source: .paste)
        let broken = try store.save(url: URL(string: "https://stub.test/broken")!, source: .paste)
        await queue.start(watchNetwork: false)
        await queue.waitUntilIdle(timeout: 30)

        let a = try #require(try store.detail(id: article.id))
        #expect(a.summary.state == .ready)
        #expect(a.summary.title == "Harbour notes")
        #expect(a.summary.author == "Ann Writer")
        #expect(a.summary.completeness == .full)
        #expect(a.summary.readingMinutes == 1)
        #expect(a.content?.plainText.contains("Paragraph 7 of Harbour notes") == true)
        #expect(a.content?.plainText.contains("Footer text") == false)
        let stored = try #require(a.images["https://stub.test/img/1.jpg"])
        let file = folder.appendingPathComponent("Images").appendingPathComponent(stored)
        let rep = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
        #expect(max(rep.pixelsWide, rep.pixelsHigh) <= ImageStore.maxPixelSize, "images are scaled down")
        #expect(a.summary.leadImageFile != nil)
        #expect(!a.summary.url.contains("utm_source"), "tracking parameters are never kept")

        let d = try #require(try store.summary(id: dead.id))
        #expect(d.state == .failed)
        #expect(d.failureReason?.contains("404") == true)

        let p = try #require(try store.summary(id: paid.id))
        #expect(p.completeness == .partial)

        let doc = try #require(try store.detail(id: pdf.id))
        #expect(doc.summary.kind == .pdf)
        #expect(doc.summary.title == "Harbour Report")
        #expect(doc.documentFile != nil)
        #expect(try store.summaries(filter: LibraryFilter(scope: .all, text: "visitors")).map(\.id) == [pdf.id], "PDF text is searchable")

        let v = try #require(try store.summary(id: video.id))
        #expect(v.kind == .video)
        #expect(v.title == "Wheel truing")

        let b = try #require(try store.summary(id: broken.id))
        #expect(b.state == .failed)
        #expect(b.failureReason?.contains("503") == true)
        await queue.stop()
    }

    @Test("A site that hangs up doesn't stop the other links")
    func hangingUp() async throws {
        StubProtocol.set("/fine", .init(status: 200, mime: "text/html", body: Samples.article("Fine")))
        let store = try LibraryStore()
        let fine = try store.save(url: URL(string: "https://stub.test/fine")!, source: .paste, savedAt: Date(timeIntervalSinceNow: -60))
        let bad = try store.save(url: URL(string: "https://stub.test/hang-up")!, source: .paste)
        let queue = makeQueue(store, maxConcurrent: 1)
        await queue.start(watchNetwork: false)
        await queue.waitUntilIdle(timeout: 10)
        #expect(try store.summary(id: fine.id)?.state == .ready)
        #expect(try store.summary(id: bad.id)?.state == .failed)
        #expect(try store.nextRetryDate() != nil, "it is tried again later")
        await queue.stop()
    }

    @Test("After a dropped connection the queue starts again by itself")
    func backOnline() async throws {
        StubProtocol.set("/offline-once", .init(status: 200, mime: "text/html", body: Samples.article("Back")))
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://stub.test/offline-once")!, source: .paste)
        let queue = makeQueue(store, offlineRecheck: 0.2)
        await queue.start(watchNetwork: false)
        await queue.waitUntilIdle(timeout: 10)
        #expect(try store.summary(id: link.id)?.state == .ready)
        await queue.stop()
    }

    @Test("Fetching again never replaces a kept article with nothing")
    func storedCopyStays() async throws {
        StubProtocol.set("/kept", .init(status: 200, mime: "text/html", body: Samples.article("Kept")))
        let store = try LibraryStore()
        let link = try store.save(url: URL(string: "https://stub.test/kept")!, source: .paste)
        let queue = makeQueue(store)
        await queue.start(watchNetwork: false)
        await queue.waitUntilIdle(timeout: 10)
        let original = try #require(try store.detail(id: link.id)?.content)
        let signIn = Data("<html><head><title>Sign in</title></head><body><form><input name='user'></form></body></html>".utf8)
        for response in [StubProtocol.Response(status: 404, mime: "text/html", body: Data()), .init(status: 503, mime: "text/html", body: Data()),
                         .init(status: 200, mime: "text/html", body: signIn)] {
            StubProtocol.set("/kept", response)
            await queue.refetch(link.id)
            await queue.waitUntilIdle(timeout: 10)
            let detail = try #require(try store.detail(id: link.id))
            #expect(detail.summary.state == .ready && detail.summary.completeness == .full)
            #expect(detail.content == original && detail.summary.title == "Kept")
        }
        await queue.stop()
    }

    @Test("A response that never ends is given up", .timeLimit(.minutes(1)))
    func endless() async throws {
        StubProtocol.set("/endless", .init(status: 200, mime: "text/html", body: Data(repeating: 65, count: 1 << 20)))
        let fetcher = PageFetcher(session: PageFetcher.makeSession(protocolClasses: [StubProtocol.self]))
        await #expect(throws: FetchFailure.tooLarge) { _ = try await fetcher.fetch(URL(string: "https://stub.test/endless")!) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(StubProtocol.endlessBytes < 500 << 20, "the connection is closed too")
    }

    @Test("Cancelled fetches always end", .timeLimit(.minutes(1)))
    func cancelled() async {
        StubProtocol.set("/fine", .init(status: 200, mime: "text/html", body: Samples.article("Fine")))
        let fetcher = PageFetcher(session: PageFetcher.makeSession(protocolClasses: [StubProtocol.self]))
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask {
                    let task = Task { _ = try? await fetcher.fetch(URL(string: "https://stub.test/fine")!) }
                    if index % 2 == 0 { await Task.yield() }
                    task.cancel()
                    await task.value
                }
            }
        }
    }

    @Test("Pictures come only from the web, at a sane size, and other sites see only the page's origin")
    func pictures() async throws {
        let page = URL(string: "https://a.test/read?token=secret#part")!
        #expect(ImageStore.refererValue(page: page, image: URL(string: "https://a.test/i.jpg")!) == "https://a.test/read?token=secret")
        #expect(ImageStore.refererValue(page: page, image: URL(string: "https://cdn.test/i.jpg")!) == "https://a.test/")
        #expect(ImageStore.refererValue(page: page, image: URL(string: "http://a.test/i.jpg")!) == nil)
        let local = folder.appendingPathComponent("local.jpg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Samples.jpeg().write(to: local)
        #expect(await ImageStore(root: folder.appendingPathComponent("Images")).store([local.absoluteString], linkId: 1).isEmpty)
        let bomb = try #require(CGContext(data: nil, width: 15_000, height: 14_000, bitsPerComponent: 8, bytesPerRow: 15_000,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: bomb).representation(using: .png, properties: [:]))
        #expect(ImageStore.downsample(png) == nil)
    }

    @Test("Two thousand imported links fetch in the background")
    func largeImport() async throws {
        for index in 0..<40 {
            StubProtocol.set("/bulk/\(index)", .init(status: 200, mime: "text/html", body: Samples.article("Bulk \(index)", paragraphs: 4)))
        }
        let store = try LibraryStore()
        let links = (0..<2000).map { ImportedLink(url: URL(string: "https://stub.test/bulk/\($0 % 40)?item=\($0)")!, tags: ["pocket"]) }
        let summary = try store.importLinks(links)
        #expect(summary.added == 2000)
        let queue = makeQueue(store)
        let start = Date()
        await queue.start(watchNetwork: false)
        await queue.waitUntilIdle(timeout: 300)
        let elapsed = Date().timeIntervalSince(start)
        print("Fetched 2,000 stubbed links in \(Int(elapsed)) s")
        let counts = try store.counts()
        #expect(counts.waiting == 0)
        #expect(try store.summaries(filter: LibraryFilter(scope: .all)).allSatisfy { $0.state == .ready })
        await queue.stop()
    }
}

/// `LATERLY_REAL_PAGES=1 swift test --filter realPages` fetches a few public pages and prints what the
/// extractor keeps. Off by default: tests never need the network.
@Test func realPages() async throws {
    guard ProcessInfo.processInfo.environment["LATERLY_REAL_PAGES"] != nil else { return }
    let urls = [
        "https://en.wikipedia.org/wiki/Index_card",
        "https://www.gutenberg.org/ebooks/1342",
        "https://blog.mozilla.org/en/",
        "https://developer.apple.com/documentation/swiftui/text",
        "https://www.bbc.co.uk/news",
        "https://daringfireball.net/projects/markdown/syntax",
        "https://paulgraham.com/greatwork.html",
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://arxiv.org/pdf/1706.03762",
        "https://example.com/this-page-does-not-exist-404",
    ]
    let fetcher = PageFetcher()
    for raw in urls {
        do {
            switch try await fetcher.fetch(URL(string: raw)!) {
            case let .article(article, _):
                print("ARTICLE \(raw)\n  \(article.title) | \(article.siteName ?? "-") | \(article.author ?? "-") | \(article.completeness) | \(article.kind) | \(article.wordCount) words | \(article.content.images.count) images")
                print("  starts: \(article.content.plainText.prefix(160).replacingOccurrences(of: "\n", with: " / "))")
            case let .pdf(_, title, _, text, pages, _):
                print("PDF \(raw): \(title ?? "-") \(pages) pages \(text.count) chars")
            case let .image(url, type): print("IMAGE \(url) \(type)")
            case let .other(type, url): print("OTHER \(url) \(type)")
            }
        } catch {
            print("FAILED \(raw): \(error)")
        }
    }
}
