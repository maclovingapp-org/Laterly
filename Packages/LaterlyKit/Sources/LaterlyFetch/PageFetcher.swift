import Foundation
import LaterlyCore
import PDFKit

/// What came back for a saved address.
public enum FetchOutcome: Sendable {
    case article(ExtractedArticle, finalURL: URL)
    case pdf(data: Data, title: String?, author: String?, text: String, pages: Int, finalURL: URL)
    case image(finalURL: URL, contentType: String)
    case other(contentType: String, finalURL: URL)
}

public enum FetchFailure: Error, Equatable, Sendable {
    case offline
    case http(Int)
    case timedOut
    case unreachable(String)
    case tooLarge
    case notWeb

    /// A short sentence for the card and the reader.
    public var reason: String {
        switch self {
        case .offline: "No internet connection. Laterly tries again when you're back online."
        case let .http(code) where code == 404 || code == 410: "The page is gone (error \(code))."
        case let .http(code) where code == 401 || code == 403: "The site refused the request (error \(code)). It may need you to sign in."
        case .http(429): "The site asked Laterly to slow down. It tries again later."
        case let .http(code) where code >= 500: "The site had a problem (error \(code)). Laterly tries again later."
        case let .http(code): "The site answered with error \(code)."
        case .timedOut: "The site took too long to answer."
        case let .unreachable(detail): detail
        case .tooLarge: "The file is too large to keep (over 100 MB)."
        case .notWeb: "Only web addresses (http and https) can be fetched."
        }
    }

    public var isGone: Bool {
        if case let .http(code) = self { return code == 404 || code == 410 }
        return false
    }
}

/// Downloads one saved page politely: a single request with a normal browser user agent, no cookies
/// (pages fetch as signed out), redirects followed, and a size limit.
public struct PageFetcher: Sendable {
    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    static let maxBytes = 100 * 1024 * 1024
    static let maxHTMLBytes = 15 * 1024 * 1024

    let session: URLSession

    public init(session: URLSession = PageFetcher.makeSession()) {
        self.session = session
    }

    public static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 120
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,application/pdf;q=0.8,*/*;q=0.7",
            "Accept-Language": Locale.preferredLanguages.prefix(3).enumerated()
                .map { $0.offset == 0 ? $0.element : "\($0.element);q=0.\(9 - $0.offset)" }.joined(separator: ", "),
            "DNT": "1",
        ]
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration)
    }

    public func fetch(_ url: URL) async throws -> FetchOutcome {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { throw FetchFailure.notWeb }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await LimitedLoader.load(request, session: session) { response in
                let mime = (response.mimeType ?? "").lowercased()
                return mime.contains("html") || mime.hasPrefix("text/") ? Self.maxHTMLBytes : Self.maxBytes
            }
        } catch is LimitedLoader.TooLarge {
            throw FetchFailure.tooLarge
        } catch let error as URLError {
            throw Self.failure(for: error)
        }
        try Task.checkCancellation()
        let finalURL = response.url ?? url
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchFailure.http(http.statusCode)
        }
        let mime = (response.mimeType ?? "").lowercased()
        let sniffedPDF = data.prefix(5) == Data("%PDF-".utf8)
        if mime == "application/pdf" || sniffedPDF {
            return Self.pdfOutcome(data: data, url: finalURL)
        }
        if mime.hasPrefix("image/") {
            return .image(finalURL: finalURL, contentType: mime)
        }
        let isHTML = mime.isEmpty || mime.contains("html") || mime.contains("xml") || mime == "text/plain"
        guard isHTML else { return .other(contentType: mime, finalURL: finalURL) }
        guard data.count <= Self.maxHTMLBytes else { throw FetchFailure.tooLarge }
        let html: String
        if mime == "text/plain" {
            let text = HTMLParser.decode(data, httpCharset: response.textEncodingName)
            let paragraphs = text.components(separatedBy: "\n\n").map { "<p>" + ExportWriters.escape($0) + "</p>" }.joined()
            html = "<html><head><title>\(ExportWriters.escape(finalURL.lastPathComponent))</title></head><body><article>\(paragraphs)</article></body></html>"
        } else {
            html = HTMLParser.decode(data, httpCharset: response.textEncodingName)
        }
        let article = await ArticleExtractor.extractInBackground(html: html, url: finalURL)
        return .article(article, finalURL: finalURL)
    }

    static func failure(for error: URLError) -> FetchFailure {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: .offline
        case .timedOut: .timedOut
        // Usually this one server hanging up. Taking it for "offline" stopped every other link too.
        case .networkConnectionLost: .unreachable("The site closed the connection. Laterly tries again later.")
        case .cannotFindHost, .dnsLookupFailed: .unreachable("The site's address couldn't be found.")
        case .cannotConnectToHost: .unreachable("The site couldn't be reached.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            .unreachable("The site's secure connection failed.")
        case .badServerResponse, .cannotParseResponse, .zeroByteResource: .unreachable("The site sent a response Laterly couldn't read.")
        case .httpTooManyRedirects, .redirectToNonExistentLocation: .unreachable("The site redirects in a loop.")
        case .unsupportedURL, .badURL: .notWeb
        default: .unreachable("The page couldn't be fetched (\(error.code.rawValue)).")
        }
    }

    static func pdfOutcome(data: Data, url: URL) -> FetchOutcome {
        let document = PDFDocument(data: data)
        let attributes = document?.documentAttributes ?? [:]
        var title = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?.collapsingWhitespace()
        let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?.collapsingWhitespace()
        var text = ""
        if let document {
            for index in 0..<min(document.pageCount, 500) {
                if let page = document.page(at: index)?.string { text += page + "\n\n" }
            }
        }
        if title?.isEmpty ?? true {
            // No title in the file: its first real line of text, else the file name.
            let firstLine = text.split(whereSeparator: \.isNewline).prefix(15).map { String($0).collapsingWhitespace() }
                .first { line in
                    let lower = line.lowercased()
                    let words = line.split(separator: " ").count
                    let digits = line.filter(\.isNumber).count
                    return (2...20).contains(words) && line.count <= 160 && digits * 3 < line.count
                        && !lower.contains("arxiv") && !lower.contains("doi") && !lower.contains("http")
                }
            if let largest = largestText(on: document?.page(at: 0)) {
                title = largest
            } else if let firstLine {
                title = firstLine
            } else {
                let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
                let base = name.lowercased().hasSuffix(".pdf") ? String(name.dropLast(4)) : name
                title = base.replacingOccurrences(of: "_", with: " ")
            }
        }
        return .pdf(data: data, title: title, author: author?.isEmpty == true ? nil : author, text: text, pages: document?.pageCount ?? 0, finalURL: url)
    }

    /// Not a margin stamp ("arXiv:1706.03762v7 [cs.CL]") or a page number.
    static func isTitleLike(_ piece: String) -> Bool {
        let lower = piece.lowercased()
        let letters = piece.filter(\.isLetter).count
        let digits = piece.filter(\.isNumber).count
        return letters >= 2 && digits * 2 < letters && !lower.contains("arxiv") && !lower.contains("doi.org")
    }

    /// The biggest type on the first page, which is the title in most papers and reports.
    static func largestText(on page: PDFPage?) -> String? {
        guard let text = page?.attributedString, text.length > 0 else { return nil }
        var best: CGFloat = 0
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let piece = (text.string as NSString).substring(with: range)
            if isTitleLike(piece), font.pointSize > best { best = font.pointSize }
        }
        guard best > 0 else { return nil }
        var parts: [String] = []
        var started = false
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            let size = (value as? NSFont)?.pointSize ?? 0
            let piece = (text.string as NSString).substring(with: range)
            if abs(size - best) < 0.5, isTitleLike(piece) || piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(piece)
                started = true
            } else if started, piece.contains(where: \.isLetter) {
                stop.pointee = true
            }
        }
        let title = parts.joined().collapsingWhitespace()
        return (4...200).contains(title.count) ? title : nil
    }
}
