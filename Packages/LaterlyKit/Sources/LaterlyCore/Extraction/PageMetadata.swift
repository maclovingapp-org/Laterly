import Foundation

/// What a page says about itself: Open Graph, Twitter cards, `<meta>` tags, JSON-LD and the `<title>`.
public struct PageMetadata: Sendable, Equatable {
    public var title: String?
    public var documentTitle: String?
    public var author: String?
    public var siteName: String?
    public var description: String?
    public var publishedAt: Date?
    public var leadImage: String?
    public var canonicalURL: String?
    public var language: String?
    public var type: String?
    /// JSON-LD `isAccessibleForFree: false`: the publisher marks the page as paid.
    public var isPaywalled = false
    public var videoDuration: Int?

    public init() {}

    public static func read(document: HTMLNode, baseURL: URL) -> PageMetadata {
        var meta = PageMetadata()
        var values: [String: String] = [:]
        for node in document.elements("meta") {
            let key = (node.attribute("property") ?? node.attribute("name") ?? node.attribute("itemprop") ?? "").lowercased()
            guard !key.isEmpty, let content = node.attribute("content")?.collapsingWhitespace(), !content.isEmpty else { continue }
            if values[key] == nil { values[key] = content }
        }
        if let title = document.firstElement("title")?.normalizedText, !title.isEmpty { meta.documentTitle = title }

        meta.title = values["og:title"] ?? values["twitter:title"] ?? values["dc.title"] ?? values["parsely-title"]
        meta.author = values["author"] ?? values["article:author"].flatMap { $0.hasPrefix("http") ? nil : $0 }
            ?? values["parsely-author"] ?? values["dc.creator"] ?? values["twitter:creator"].flatMap { $0.hasPrefix("@") ? nil : $0 }
        meta.siteName = values["og:site_name"] ?? values["application-name"] ?? values["apple-mobile-web-app-title"]
        meta.description = values["og:description"] ?? values["description"] ?? values["twitter:description"]
        meta.type = values["og:type"]
        let dateString = values["article:published_time"] ?? values["og:article:published_time"] ?? values["datepublished"]
            ?? values["date"] ?? values["pubdate"] ?? values["publishdate"] ?? values["dc.date"] ?? values["dc.date.issued"]
            ?? values["parsely-pub-date"] ?? values["sailthru.date"]
        meta.publishedAt = dateString.flatMap(DateParsing.parse)
        meta.leadImage = (values["og:image:secure_url"] ?? values["og:image"] ?? values["og:image:url"] ?? values["twitter:image"]
            ?? values["twitter:image:src"]).flatMap { LinkResolver.absolute($0, base: baseURL) }
        if let duration = PageNumber.int(values["video:duration"], in: 0...DateParsing.longestDuration) { meta.videoDuration = duration }

        for link in document.elements("link") {
            let rel = (link.attribute("rel") ?? "").lowercased()
            if rel.split(separator: " ").contains("canonical"), let href = link.attribute("href") {
                meta.canonicalURL = LinkResolver.absolute(href, base: baseURL)
            }
        }
        if let html = document.firstElement("html"), let lang = html.attribute("lang"), !lang.isEmpty {
            meta.language = lang
        }
        readJSONLD(document: document, baseURL: baseURL, into: &meta)
        if meta.publishedAt == nil, let time = document.firstElement("time")?.attribute("datetime") {
            meta.publishedAt = DateParsing.parse(time)
        }
        return meta
    }

    private static let articleTypes: Set<String> = [
        "article", "newsarticle", "blogposting", "report", "scholarlyarticle", "techarticle", "analysisnewsarticle",
        "opinionnewsarticle", "reviewnewsarticle", "reportagenewsarticle", "socialmediaposting", "webpage", "recipe",
        "videoobject", "liveblogposting", "medicalscholarlyarticle", "howto", "review", "podcastepisode",
    ]

    private static func readJSONLD(document: HTMLNode, baseURL: URL, into meta: inout PageMetadata) {
        for script in document.elements("script") where (script.attribute("type") ?? "").lowercased().contains("ld+json") {
            let raw = script.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = raw.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
            for object in flatten(json) {
                let types: [String] = {
                    if let single = object["@type"] as? String { return [single.lowercased()] }
                    if let many = object["@type"] as? [String] { return many.map { $0.lowercased() } }
                    return []
                }()
                guard types.contains(where: articleTypes.contains) else { continue }
                if let free = object["isAccessibleForFree"] {
                    if let flag = free as? Bool, !flag { meta.isPaywalled = true }
                    if let text = free as? String, text.lowercased() == "false" { meta.isPaywalled = true }
                }
                let isWebPage = types == ["webpage"]
                if !isWebPage, meta.title == nil || meta.title?.isEmpty == true {
                    meta.title = (object["headline"] as? String) ?? (object["name"] as? String)
                }
                if meta.author == nil { meta.author = authorName(object["author"]) ?? authorName(object["creator"]) }
                if meta.publishedAt == nil, let date = (object["datePublished"] as? String) ?? (object["uploadDate"] as? String) {
                    meta.publishedAt = DateParsing.parse(date)
                }
                if meta.leadImage == nil, let image = imageURL(object["image"] ?? object["thumbnailUrl"]) {
                    meta.leadImage = LinkResolver.absolute(image, base: baseURL)
                }
                if meta.siteName == nil, let publisher = object["publisher"] as? [String: Any], let name = publisher["name"] as? String {
                    meta.siteName = name
                }
                if meta.description == nil, let description = object["description"] as? String {
                    meta.description = description.collapsingWhitespace()
                }
                if types.contains("videoobject"), meta.type == nil { meta.type = "video" }
                if types.contains("videoobject"), let duration = object["duration"] as? String {
                    meta.videoDuration = DateParsing.isoDurationSeconds(duration)
                }
            }
        }
        meta.title = meta.title.map { HTMLEntities.decode($0).collapsingWhitespace() }
        meta.author = meta.author.map { HTMLEntities.decode($0).collapsingWhitespace() }
    }

    private static func flatten(_ json: Any) -> [[String: Any]] {
        if let array = json as? [Any] { return array.flatMap(flatten) }
        guard let object = json as? [String: Any] else { return [] }
        var result = [object]
        if let graph = object["@graph"] { result += flatten(graph) }
        if let main = object["mainEntity"] { result += flatten(main) }
        return result
    }

    private static func authorName(_ value: Any?) -> String? {
        if let name = value as? String { return name.hasPrefix("http") ? nil : name }
        if let object = value as? [String: Any] { return object["name"] as? String }
        if let array = value as? [Any] {
            let names = array.compactMap { authorName($0) }
            return names.isEmpty ? nil : ListFormatter.localizedString(byJoining: names)
        }
        return nil
    }

    private static func imageURL(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let object = value as? [String: Any] { return (object["url"] as? String) ?? (object["contentUrl"] as? String) }
        if let array = value as? [Any] { return array.lazy.compactMap { imageURL($0) }.first }
        return nil
    }
}

public enum DateParsing {
    public static func parse(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime], [.withFullDate],
            [.withFullDate, .withTime, .withColonSeparatorInTime], [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone],
        ] {
            iso.formatOptions = options
            if let date = iso.date(from: trimmed) { return date }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mmZ", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss",
            "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z", "MMMM d, yyyy", "MMM d, yyyy", "d MMMM yyyy",
            "yyyy/MM/dd", "yyyyMMdd", "yyyy-MM-dd",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        // Unix timestamps.
        if let seconds = TimeInterval(trimmed), seconds > 100_000_000 {
            return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
        }
        return nil
    }

    /// Ten years, far more than any video.
    static let longestDuration = 10 * 366 * 86400

    /// "PT1H2M3S" → 3723.
    public static func isoDurationSeconds(_ string: String) -> Int? {
        guard string.hasPrefix("PT") || string.hasPrefix("P") else { return nil }
        var total = 0
        var number = ""
        var inTime = false
        for character in string.dropFirst() {
            if character == "T" { inTime = true; continue }
            if character.isNumber || character == "." { number.append(character); continue }
            guard let value = PageNumber.int(Double(number) ?? 0, max: longestDuration) else { return nil }
            number = ""
            switch character {
            case "H": total += value * 3600
            case "M": total += inTime ? value * 60 : value * 30 * 86400
            case "S": total += value
            case "D": total += value * 86400
            default: break
            }
            // Checked at each step, so a long string of parts can't overflow either.
            if total > longestDuration { return nil }
        }
        return total > 0 ? total : nil
    }
}

public enum LinkResolver {
    /// An absolute http(s) URL for `href` relative to `base`, or nil for javascript:, data: and the like.
    public static func absolute(_ href: String, base: URL) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("data:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("blob:") {
            return nil
        }
        if lower.hasPrefix("mailto:") { return trimmed }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "%#"))) ?? trimmed
        guard let url = URL(string: trimmed, relativeTo: base) ?? URL(string: encoded, relativeTo: base) else { return nil }
        let absolute = url.absoluteURL
        guard let scheme = absolute.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return absolute.absoluteString
    }
}
