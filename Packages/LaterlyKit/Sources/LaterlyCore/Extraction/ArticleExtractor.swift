import Foundation

/// How much of a page Laterly could keep.
public enum Completeness: String, Codable, Sendable {
    /// The whole article.
    case full
    /// Only the opening: the page is paid or asks to sign in, so the stored copy is a teaser.
    case partial
    /// No readable text: only the title and the link are stored (signed-in pages, apps, empty pages).
    case titleOnly
}

public enum LinkKind: String, Codable, Sendable, CaseIterable {
    case article, video, pdf, image, other
}

public struct ExtractedArticle: Sendable {
    public var title: String
    public var author: String?
    public var siteName: String?
    public var publishedAt: Date?
    public var leadImage: String?
    public var excerpt: String?
    public var content: ArticleContent
    public var wordCount: Int
    public var language: String?
    public var canonicalURL: String?
    public var completeness: Completeness
    public var kind: LinkKind
    public var videoDuration: Int?
}

/// Laterly's article extractor, after the approach of Mozilla's Readability: score blocks of text by their
/// length, commas and class names, pick the best container, add related siblings, drop navigation,
/// adverts and other clutter, then turn what is left into structured blocks.
public enum ArticleExtractor {
    /// Extracts on a thread of its own with a full-size stack. Reading a page's tree is recursive, and the
    /// threads Swift tasks run on have only about half a megabyte, too little for a deeply nested page.
    public static func extractInBackground(html: String, url: URL) async -> ExtractedArticle {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: extract(html: html, url: url)) }
            thread.name = "Laterly article extraction"
            thread.stackSize = 8 << 20
            thread.qualityOfService = .utility
            thread.start()
        }
    }

    public static func extract(html: String, url: URL) -> ExtractedArticle {
        let metaDocument = HTMLParser.parse(html)
        var baseURL = url
        if let href = metaDocument.firstElement("base")?.attribute("href"), let base = URL(string: href, relativeTo: url) {
            baseURL = base.absoluteURL
        }
        let metadata = PageMetadata.read(document: metaDocument, baseURL: baseURL)
        let paywallMarkers = hasPaywallMarkers(metaDocument)
        let headlineCandidates = metaDocument.elements("h1").map(\.normalizedText)
        let title = articleTitle(metadata: metadata, h1s: headlineCandidates, siteName: metadata.siteName, url: url)

        var best: (container: HTMLNode, length: Int, byline: String?, linkDensity: Double)?
        for flags in Grabber.Flags.attempts {
            let document = HTMLParser.parse(html)
            var grabber = Grabber(flags: flags, title: title, baseURL: baseURL)
            guard let container = grabber.grab(document: document) else { continue }
            let length = container.normalizedText.count
            // A later, looser attempt only wins when it finds much more text: otherwise it is just
            // picking up the clutter the first attempt rightly dropped (short, paid or teaser pages).
            if best == nil || (best!.length < 140 && length > best!.length) || length > best!.length * 2 {
                best = (container, length, grabber.byline ?? best?.byline, grabber.linkDensity(container))
            }
            if length >= 500 { break }
        }

        var content = ArticleContent.empty
        if let container = best?.container {
            var builder = BlockBuilder(baseURL: baseURL)
            content = ArticleContent(blocks: builder.blocks(from: container))
            content = removingDuplicateTitle(content, title: title)
        }
        let words = content.wordCount
        let videoHosts = ["youtube.com", "youtu.be", "vimeo.com", "dailymotion.com", "twitch.tv", "tiktok.com", "loom.com", "wistia.com"]
        let host = url.host()?.lowercased() ?? ""
        let isVideo = (metadata.type?.lowercased().hasPrefix("video") ?? false)
            || videoHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) })
        let completeness: Completeness
        let mostlyLinks = (best?.linkDensity ?? 0) > 0.5 || ((metadata.type ?? "") == "website" && (best?.linkDensity ?? 0) > 0.3)
        let isFrontPage = (metadata.type ?? "").lowercased() == "website" && words < 400
        if (mostlyLinks || isFrontPage) && !isVideo {
            // A front page or a list of links, not an article.
            completeness = .titleOnly
        } else if isVideo {
            completeness = .full
        } else if metadata.isPaywalled && words >= 15 && words < 900 {
            completeness = .partial
        } else if paywallMarkers && words >= 15 && words < 450 {
            completeness = .partial
        } else if words < 60 {
            completeness = content.images.count >= 3 && words > 0 ? .full : .titleOnly
        } else {
            completeness = .full
        }
        if completeness == .titleOnly {
            // Sign-in forms, app shells and link lists are not worth keeping as text.
            content = .empty
        }
        var excerpt = metadata.description ?? content.firstParagraph
        if let text = excerpt, text.count > 280 {
            excerpt = String(text.prefix(277)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
        }
        let author = (metadata.author ?? best?.byline).map { cleanByline($0) }.flatMap { $0.isEmpty ? nil : $0 }
        return ExtractedArticle(
            title: title,
            author: author,
            siteName: metadata.siteName ?? siteName(from: url),
            publishedAt: metadata.publishedAt,
            leadImage: metadata.leadImage ?? content.images.first?.source,
            excerpt: excerpt,
            content: content,
            wordCount: words,
            language: metadata.language,
            canonicalURL: metadata.canonicalURL,
            completeness: completeness,
            kind: isVideo ? .video : .article,
            videoDuration: metadata.videoDuration
        )
    }

    // MARK: Title

    static let titleSeparators = [" | ", " - ", " \u{2013} ", " \u{2014} ", " :: ", " \u{00BB} ", " / ", " \u{00B7} ", " \u{2022} "]

    static func articleTitle(metadata: PageMetadata, h1s: [String], siteName: String?, url: URL) -> String {
        if var title = metadata.title?.collapsingWhitespace(), !title.isEmpty {
            if let siteName, !siteName.isEmpty {
                for separator in titleSeparators {
                    if title.hasSuffix(separator + siteName) { title = String(title.dropLast((separator + siteName).count)) }
                    if title.hasPrefix(siteName + separator) { title = String(title.dropFirst((siteName + separator).count)) }
                }
            }
            // "Index card - Wikipedia": drop a trailing part that names the site (its host) or that the page's
            // only headline leaves over.
            let hostWords = (url.host() ?? "").lowercased().split(separator: ".").map(String.init)
            for separator in titleSeparators {
                guard let range = title.range(of: separator, options: .backwards) else { continue }
                let head = String(title[..<range.lowerBound])
                let tail = normalizeForComparison(String(title[range.upperBound...]))
                let matchesHost = !tail.isEmpty && hostWords.contains { $0.count > 2 && (tail == $0 || tail.hasPrefix($0) || $0.hasPrefix(tail)) }
                let matchesHeadline = h1s.count == 1 && normalizeForComparison(h1s[0]) == normalizeForComparison(head)
                if head.count >= 3, matchesHost || matchesHeadline {
                    title = head
                    break
                }
            }
            return title
        }
        let document = metadata.documentTitle?.collapsingWhitespace() ?? ""
        if h1s.count == 1, let h1 = h1s.first, !h1.isEmpty, h1.count < 300 {
            if document.isEmpty || document.localizedCaseInsensitiveContains(h1) { return h1 }
        }
        if !document.isEmpty {
            for separator in titleSeparators where document.contains(separator) {
                let parts = document.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }
                if let first = parts.first, first.split(separator: " ").count >= 3 { return first }
                if let longest = parts.max(by: { $0.count < $1.count }), longest.split(separator: " ").count >= 2 { return longest }
            }
            return document
        }
        if let h1 = h1s.first(where: { !$0.isEmpty }) { return h1 }
        return url.host() ?? url.absoluteString
    }

    static func siteName(from url: URL) -> String? {
        guard var host = url.host()?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    static func cleanByline(_ byline: String) -> String {
        var text = byline.collapsingWhitespace()
        for prefix in ["By ", "by ", "BY ", "Written by ", "Words by ", "Posted by "] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.count > 120 { text = String(text.prefix(120)) }
        return text
    }

    static func removingDuplicateTitle(_ content: ArticleContent, title: String) -> ArticleContent {
        var blocks = content.blocks
        let normalizedTitle = normalizeForComparison(title)
        for (index, block) in blocks.prefix(4).enumerated() {
            var headingRuns: [InlineRun]?
            if case let .heading(_, runs) = block { headingRuns = runs }
            if case let .paragraph(runs) = block, runs.allSatisfy({ $0.style.contains(.bold) }) || normalizeForComparison(runs.plainText) == normalizedTitle {
                headingRuns = runs
            }
            if let runs = headingRuns {
                let text = normalizeForComparison(runs.plainText)
                if !text.isEmpty, text == normalizedTitle || (normalizedTitle.count > 15 && (text.hasPrefix(normalizedTitle) || normalizedTitle.hasPrefix(text))) {
                    blocks.remove(at: index)
                    break
                }
            }
        }
        return ArticleContent(blocks: blocks)
    }

    static func normalizeForComparison(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func hasPaywallMarkers(_ document: HTMLNode) -> Bool {
        let markers = ["paywall", "subscriber-only", "subscribers-only", "premium-content", "meteredcontent", "regwall",
                       "piano-", "tp-modal", "article-locked", "locked-content", "gated-content", "subscription-required"]
        for node in document.descendants() {
            let match = (node.className + " " + node.id).lowercased()
            if !match.trimmingCharacters(in: .whitespaces).isEmpty, markers.contains(where: { match.contains($0) }) { return true }
        }
        return false
    }
}

// MARK: - Patterns

enum Patterns {
    static let unlikely = regex(
        "-ad-|ai2html|banner|breadcrumb|combx|comment|community|cover-wrap|disqus|extra|footer|gdpr|header|legends|menu|related|remark|replies|rss|shoutbox|sidebar|skyscraper|social|sponsor|supplemental|ad-break|agegate|pagination|pager|popup|yom-remote|cookie|consent|newsletter|subscribe|signup|sign-up|promo|outbrain|taboola|share|toolbar|masthead|navbar|nav-|-nav|topbar|modal|overlay|recirc|trending|most-popular|read-next|more-stories|author-bio|tag-list|taglist")
    static let maybeCandidate = regex("and|article|body|column|content|main|mathjax|shadow|entry|post-body|story")
    static let positive = regex("article|body|content|entry|hentry|h-entry|main|page|pagination|post|text|blog|story|prose|markdown")
    static let negative = regex(
        "-ad-|hidden|^hid$| hid$| hid |^hid |banner|combx|comment|com-|contact|footer|gdpr|masthead|media|meta|outbrain|promo|related|scroll|share|shoutbox|sidebar|skyscraper|sponsor|shopping|tags|widget|cookie|newsletter|subscribe|byline|author|dateline|caption-credit|social|toolbar|recirc|taboola|nav")
    static let consent = regex("cookie|consent|gdpr|onetrust|cmp-|cc-banner|privacy-banner")
    static let prompts = regex("paywall|tp-modal|regwall|subscription-widget|newsletter-signup|newsletter-cta|subscribe-box|signup-box|piano-")
    static let boilerplate = regex("unsubscribe|view (this email|it|this) in (your|a) browser|update your preferences|you are receiving this|enable javascript|skip to (main )?content")
    static let byline = regex("byline|author|dateline|writtenby|p-author")
    static let shareElements = regex("(\\b|_)(share|sharedaddy|sharing|social-links|follow-us)(\\b|_)")
    static let videos = regex("//(www\\.)?((dailymotion|youtube|youtube-nocookie|player\\.vimeo|v\\.qq|bilibili|live\\.bilibili)\\.com|(archive|upload\\.wikimedia)\\.org|player\\.twitch\\.tv)")
    static let imageExtension = regex("\\.(jpe?g|png|webp|gif|avif|heic)(\\?|#|$|\\s)")
    static let trackingImage = regex("(doubleclick|/pixel|pixel\\.|tracking|beacon|/analytics|feedburner|/1x1|spacer\\.gif|blank\\.gif|transparent\\.gif|gravatar\\.com/avatar)")

    static func regex(_ pattern: String) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
}

extension NSRegularExpression {
    func matches(_ string: String) -> Bool {
        guard !string.isEmpty else { return false }
        return firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil
    }
}

// MARK: - Grabbing the article container

struct Grabber {
    struct Flags {
        var stripUnlikely: Bool
        var weightClasses: Bool
        var cleanConditionally: Bool

        static let attempts = [
            Flags(stripUnlikely: true, weightClasses: true, cleanConditionally: true),
            Flags(stripUnlikely: false, weightClasses: true, cleanConditionally: true),
            Flags(stripUnlikely: false, weightClasses: false, cleanConditionally: true),
            Flags(stripUnlikely: false, weightClasses: false, cleanConditionally: false),
        ]
    }

    let flags: Flags
    let title: String
    let baseURL: URL
    var byline: String?
    private var scores: [ObjectIdentifier: Double] = [:]

    init(flags: Flags, title: String, baseURL: URL) {
        self.flags = flags
        self.title = title
        self.baseURL = baseURL
    }

    static let removedTags: Set<String> = [
        "script", "style", "template", "link", "meta", "svg", "canvas", "object", "embed", "button", "input", "select",
        "textarea", "dialog", "head", "map", "audio", "video", "source", "track", "picture-placeholder", "iframe", "frame",
        "frameset", "applet", "math-placeholder",
    ]
    static let unlikelyRoles: Set<String> = ["menu", "menubar", "complementary", "navigation", "alert", "alertdialog", "dialog", "banner", "contentinfo", "search"]
    static let tagsToScore: Set<String> = ["section", "h2", "h3", "h4", "h5", "h6", "p", "td", "pre"]
    static let divToParagraphBlockers: Set<String> = ["blockquote", "dl", "div", "img", "ol", "p", "pre", "table", "ul", "figure", "section", "article", "h1", "h2", "h3", "h4", "h5", "h6", "picture", "header", "aside", "main", "hr", "form"]
    static let phrasingTags: Set<String> = [
        "abbr", "audio", "b", "bdo", "br", "button", "cite", "code", "data", "datalist", "dfn", "em", "embed", "i", "img",
        "input", "kbd", "label", "mark", "math", "meter", "noscript", "object", "output", "progress", "q", "ruby", "samp",
        "script", "select", "small", "span", "strong", "sub", "sup", "textarea", "time", "var", "wbr", "u", "s", "font", "big", "tt",
    ]

    mutating func grab(document: HTMLNode) -> HTMLNode? {
        prepare(document)
        let body = document.firstElement("body") ?? document
        var elementsToScore: [HTMLNode] = []

        var node: HTMLNode? = body.isElement ? body : body.children.first(where: \.isElement)
        if node == nil { return nil }
        while let current = node {
            guard current.isElement else {
                node = nextNode(current, skipChildren: true)
                continue
            }
            let matchString = current.className + " " + current.id
            if !isProbablyVisible(current) {
                node = removeAndGetNext(current)
                continue
            }
            if Grabber.isAlwaysClutter(current, matchString: matchString) {
                node = removeAndGetNext(current)
                continue
            }
            if byline == nil, isByline(current, matchString: matchString) {
                byline = current.normalizedText
                node = removeAndGetNext(current)
                continue
            }
            if flags.stripUnlikely {
                if current.tag != "body", current.tag != "a", current.tag != "article", current.tag != "main",
                   !current.hasAncestor("table", maxDepth: 3), !current.hasAncestor("code"),
                   Patterns.unlikely.matches(matchString), !Patterns.maybeCandidate.matches(matchString) {
                    node = removeAndGetNext(current)
                    continue
                }
                if let role = current.attribute("role")?.lowercased(), Grabber.unlikelyRoles.contains(role) {
                    node = removeAndGetNext(current)
                    continue
                }
                if ["nav", "aside", "footer"].contains(current.tag) {
                    node = removeAndGetNext(current)
                    continue
                }
                if current.tag == "header", !current.hasAncestor("article"), current.normalizedText.count < 400 || current.firstElement("nav") != nil {
                    node = removeAndGetNext(current)
                    continue
                }
            }
            if ["div", "section", "header", "h1", "h2", "h3", "h4", "h5", "h6"].contains(current.tag), isWithoutContent(current) {
                node = removeAndGetNext(current)
                continue
            }
            if Grabber.tagsToScore.contains(current.tag) { elementsToScore.append(current) }

            if current.tag == "div" || current.tag == "section" || current.tag == "article" || current.tag == "main" {
                wrapPhrasingRuns(in: current)
                if current.tag == "div" {
                    let elements = current.elementChildren
                    let hasOnlyOneParagraph = elements.count == 1 && elements[0].tag == "p"
                        && current.children.filter { $0.isText && !$0.text.collapsingWhitespace().isEmpty }.isEmpty
                    if hasOnlyOneParagraph, linkDensity(current) < 0.25 {
                        let paragraph = elements[0]
                        current.replace(with: paragraph)
                        elementsToScore.append(paragraph)
                        node = nextNode(paragraph, skipChildren: false)
                        continue
                    } else if !hasBlockChild(current) {
                        let paragraph = current.renamed(to: "p")
                        elementsToScore.append(paragraph)
                        node = nextNode(paragraph, skipChildren: false)
                        continue
                    }
                }
            }
            node = nextNode(current, skipChildren: false)
        }

        // Score paragraphs and give their ancestors the points.
        var candidates: [HTMLNode] = []
        for element in elementsToScore {
            guard element.parent != nil else { continue }
            let text = element.normalizedText
            guard text.count >= 25 else { continue }
            let ancestors = Array(element.ancestors.prefix(5)).filter(\.isElement)
            guard !ancestors.isEmpty else { continue }
            var contentScore = 1.0
            contentScore += Double(commaCount(text))
            contentScore += min(Double(text.count / 100), 3)
            for (level, ancestor) in ancestors.enumerated() {
                guard ancestor.parent != nil || ancestor.tag == "body" else { continue }
                let key = ObjectIdentifier(ancestor)
                if scores[key] == nil {
                    scores[key] = initialScore(ancestor)
                    candidates.append(ancestor)
                }
                let divider: Double = level == 0 ? 1 : (level == 1 ? 2 : Double(level * 3))
                scores[key, default: 0] += contentScore / divider
            }
        }
        for candidate in candidates {
            let key = ObjectIdentifier(candidate)
            scores[key] = (scores[key] ?? 0) * (1 - linkDensity(candidate))
        }
        let ranked = candidates.sorted { (scores[ObjectIdentifier($0)] ?? 0) > (scores[ObjectIdentifier($1)] ?? 0) }
        let topCandidates = Array(ranked.prefix(5))

        var top: HTMLNode
        if let first = topCandidates.first, first.tag != "body" {
            top = first
            let topScore = score(top)
            // Several strong candidates sharing an ancestor: the ancestor is the article.
            let alternatives = topCandidates.dropFirst().filter { score($0) / max(topScore, 0.0001) >= 0.75 }
            if alternatives.count >= 2 {
                var parent = top.parent
                while let current = parent, current.tag != "body" {
                    let contained = alternatives.filter { alt in alt.ancestors.contains(where: { $0 === current }) }.count
                    if contained >= min(alternatives.count, 3) {
                        top = current
                        break
                    }
                    parent = current.parent
                }
                if scores[ObjectIdentifier(top)] == nil { scores[ObjectIdentifier(top)] = initialScore(top) }
            }
            // Climb while the parent scores well.
            var lastScore = score(top)
            let threshold = lastScore / 3
            var parent = top.parent
            while let current = parent, current.tag != "body", current.kind != .document {
                guard let parentScore = scores[ObjectIdentifier(current)] else {
                    parent = current.parent
                    continue
                }
                if parentScore < threshold { break }
                if parentScore > lastScore {
                    top = current
                    break
                }
                lastScore = parentScore
                parent = current.parent
            }
            var onlyChildParent = top.parent
            while let current = onlyChildParent, current.tag != "body", current.kind != .document, current.elementChildren.count == 1 {
                top = current
                onlyChildParent = current.parent
            }
        } else {
            // No candidate: the whole body is the article.
            let container = HTMLNode.element("div")
            for child in body.children { container.append(child) }
            body.append(container)
            top = container
            scores[ObjectIdentifier(container)] = initialScore(container)
        }

        let article = HTMLNode.element("div")
        let topScore = score(top)
        let siblingThreshold = max(10, topScore * 0.2)
        if let parent = top.parent, parent.kind != .document {
            for sibling in parent.elementChildren {
                var include = sibling === top
                if !include {
                    var bonus = 0.0
                    if !top.className.isEmpty, sibling.className == top.className { bonus += topScore * 0.2 }
                    if let siblingScore = scores[ObjectIdentifier(sibling)], siblingScore + bonus >= siblingThreshold {
                        include = true
                    } else if ["figure", "picture", "img"].contains(sibling.tag)
                                || (sibling.elements(["img", "picture"]).count == 1 && sibling.normalizedText.count < 200 && linkDensity(sibling) < 0.3) {
                        // The lead picture often sits just outside the article text.
                        include = !sibling.elements(["img"]).isEmpty || sibling.tag == "img"
                    } else if sibling.tag == "p" {
                        let density = linkDensity(sibling)
                        let text = sibling.normalizedText
                        if text.count > 80, density < 0.25 {
                            include = true
                        } else if text.count < 80, !text.isEmpty, density == 0, text.range(of: "\\.( |$)", options: .regularExpression) != nil {
                            include = true
                        }
                    }
                }
                if include { article.append(sibling) }
            }
        } else {
            article.append(top)
        }
        prepareArticle(article)
        return article
    }

    // MARK: Preparation

    private mutating func prepare(_ document: HTMLNode) {
        // Lazy images: a <noscript> holding the real <img> after a placeholder.
        for noscript in document.elements("noscript") {
            let images = noscript.elements("img")
            let hasText = !noscript.normalizedText.isEmpty
            if images.count == 1, !hasText, let previous = noscript.previousElementSibling {
                let placeholder = previous.tag == "img" ? previous : (previous.elements("img").count == 1 ? previous.elements("img")[0] : nil)
                if let placeholder {
                    placeholder.replace(with: images[0])
                    noscript.remove()
                    continue
                }
            }
            if images.count >= 1, !hasText {
                noscript.unwrap()
            } else {
                noscript.remove()
            }
        }
        for node in document.descendants(where: { Grabber.removedTags.contains($0.tag) }) {
            node.remove()
        }
        // Headings: h1 becomes h2 inside the article (the title is shown separately).
        for heading in document.elements("h1") { _ = heading.renamed(to: "h2") }
        // Turn <font> and <center> into neutral containers.
        for node in document.elements(["font", "center"]) { node.unwrap() }
        // Runs of <br><br> separate paragraphs in old pages.
        replaceBreakRuns(in: document)
    }

    private func replaceBreakRuns(in document: HTMLNode) {
        for br in document.elements("br") {
            guard let parent = br.parent, br.parent != nil else { continue }
            guard let index = parent.position(of: br) else { continue }
            // Find the next element sibling, skipping whitespace text.
            var next = index + 1
            while next < parent.children.count, parent.children[next].isText, parent.children[next].text.collapsingWhitespace().isEmpty { next += 1 }
            guard next < parent.children.count, parent.children[next].tag == "br" else { continue }
            // Remove the following <br>s and wrap the phrasing content after them into a <p>.
            let cursor = next
            while cursor < parent.children.count {
                let child = parent.child(at: cursor)
                if child.tag == "br" || (child.isText && child.text.collapsingWhitespace().isEmpty) {
                    child.remove()
                } else { break }
            }
            let paragraph = HTMLNode.element("p")
            while index + 1 < parent.children.count {
                let child = parent.child(at: index + 1)
                if child.tag == "br", let after = child.nextElementSibling, after.tag == "br" { break }
                if !child.isText, !Grabber.phrasingTags.contains(child.tag), child.tag != "a" { break }
                paragraph.append(child)
            }
            br.replace(with: paragraph)
            while let last = paragraph.children.last, last.isText && last.text.collapsingWhitespace().isEmpty || last.tag == "br" {
                last.remove()
            }
            if paragraph.children.isEmpty { paragraph.remove() }
        }
    }

    /// Groups loose text and inline elements inside a container into paragraphs.
    private func wrapPhrasingRuns(in container: HTMLNode) {
        var paragraph: HTMLNode?
        var index = 0
        while index < container.children.count {
            let child = container.child(at: index)
            if isPhrasing(child) {
                if paragraph == nil {
                    if child.isText, child.text.collapsingWhitespace().isEmpty {
                        index += 1
                        continue
                    }
                    let newParagraph = HTMLNode.element("p")
                    container.insert(newParagraph, at: index)
                    paragraph = newParagraph
                    index += 1
                }
                paragraph!.append(child)
            } else {
                if let current = paragraph {
                    trimTrailingWhitespace(current)
                    if current.children.isEmpty { current.remove(); index -= 1 }
                }
                paragraph = nil
                index += 1
            }
        }
        if let current = paragraph {
            trimTrailingWhitespace(current)
            if current.children.isEmpty { current.remove() }
        }
    }

    private func trimTrailingWhitespace(_ node: HTMLNode) {
        while let last = node.children.last, last.isText && last.text.collapsingWhitespace().isEmpty || last.tag == "br" {
            last.remove()
        }
    }

    private func isPhrasing(_ node: HTMLNode) -> Bool {
        if node.isText { return true }
        if Grabber.phrasingTags.contains(node.tag) { return true }
        if ["a", "del", "ins"].contains(node.tag) { return node.children.allSatisfy(isPhrasing) }
        return false
    }

    private func hasBlockChild(_ node: HTMLNode) -> Bool {
        node.children.contains { child in
            child.isElement && (Grabber.divToParagraphBlockers.contains(child.tag) || hasBlockChild(child))
        }
    }

    private func isWithoutContent(_ node: HTMLNode) -> Bool {
        node.normalizedText.isEmpty && node.elementChildren.allSatisfy { $0.tag == "br" || $0.tag == "hr" }
            && node.elements(["img", "picture", "figure", "table", "pre"]).isEmpty
    }

    /// Consent banners, dialogs and paywall prompts are never part of an article, whatever the attempt.
    static func isAlwaysClutter(_ node: HTMLNode, matchString: String) -> Bool {
        if let role = node.attribute("role")?.lowercased(), role == "dialog" || role == "alertdialog" {
            return node.normalizedText.count < 600
        }
        guard !matchString.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if Patterns.consent.matches(matchString) { return node.normalizedText.count < 1000 }
        if Patterns.prompts.matches(matchString) { return node.normalizedText.count < 400 }
        return false
    }

    private func isProbablyVisible(_ node: HTMLNode) -> Bool {
        if node.attributes["hidden"] != nil { return false }
        if let style = node.attribute("style")?.lowercased().replacingOccurrences(of: " ", with: ""),
           style.contains("display:none") || style.contains("visibility:hidden") {
            return false
        }
        if node.attribute("aria-hidden") == "true", !node.className.contains("fallback-image"), node.tag != "img",
           node.elements("img").isEmpty || node.normalizedText.isEmpty {
            return node.normalizedText.count > 200
        }
        return true
    }

    private func isByline(_ node: HTMLNode, matchString: String) -> Bool {
        let rel = node.attribute("rel") ?? ""
        let itemprop = node.attribute("itemprop") ?? ""
        guard rel == "author" || itemprop.contains("author") || Patterns.byline.matches(matchString) else { return false }
        let text = node.normalizedText
        return !text.isEmpty && text.count < 100 && node.elements(["p", "img", "h2", "h3"]).isEmpty
    }

    // MARK: Scoring

    private func initialScore(_ node: HTMLNode) -> Double {
        var score: Double
        switch node.tag {
        case "div", "article", "main": score = 5
        case "pre", "td", "blockquote": score = 3
        case "address", "ol", "ul", "dl", "dd", "dt", "li", "form": score = -3
        case "h1", "h2", "h3", "h4", "h5", "h6", "th": score = -5
        default: score = 0
        }
        if node.tag == "article" { score += 10 }
        if (node.attribute("itemprop") ?? "").lowercased().contains("articlebody") { score += 30 }
        return score + classWeight(node)
    }

    private func score(_ node: HTMLNode) -> Double { scores[ObjectIdentifier(node)] ?? 0 }

    func classWeight(_ node: HTMLNode) -> Double {
        guard flags.weightClasses else { return 0 }
        var weight = 0.0
        for value in [node.className, node.id] where !value.isEmpty {
            if Patterns.negative.matches(value) { weight -= 25 }
            if Patterns.positive.matches(value) { weight += 25 }
        }
        return weight
    }

    func linkDensity(_ node: HTMLNode) -> Double {
        let length = node.normalizedText.count
        guard length > 0 else { return 0 }
        var linkLength = 0.0
        for link in node.elements("a") {
            let href = link.attribute("href") ?? ""
            let coefficient = href.hasPrefix("#") ? 0.3 : 1
            linkLength += Double(link.normalizedText.count) * coefficient
        }
        return linkLength / Double(length)
    }

    private func commaCount(_ text: String) -> Int {
        text.reduce(0) { $0 + ($1 == "," || $1 == "\u{FF0C}" || $1 == "\u{3001}" || $1 == "\u{060C}" ? 1 : 0) }
    }

    // MARK: Traversal

    private func nextNode(_ node: HTMLNode, skipChildren: Bool) -> HTMLNode? {
        if !skipChildren, let first = node.children.first { return first }
        var current: HTMLNode? = node
        while let candidate = current {
            if let parent = candidate.parent, let index = parent.position(of: candidate), index + 1 < parent.children.count {
                return parent.child(at: index + 1)
            }
            current = candidate.parent
        }
        return nil
    }

    private func removeAndGetNext(_ node: HTMLNode) -> HTMLNode? {
        let next = nextNode(node, skipChildren: true)
        let parent = node.parent
        let index = parent?.position(of: node)
        node.remove()
        // The next sibling has moved into this node's place.
        if let parent, let index, index < parent.children.count { _ = parent.child(at: index) }
        return next
    }

    // MARK: Cleaning the chosen article

    private mutating func prepareArticle(_ article: HTMLNode) {
        fixLazyImages(article)
        markDataTables(article)
        cleanConditionally(article, tag: "form")
        cleanConditionally(article, tag: "fieldset")
        for node in article.elements(["footer", "aside", "nav"]) { node.remove() }
        // Share and follow widgets.
        for node in article.descendants(where: { Patterns.shareElements.matches($0.className + " " + $0.id) }) where node.normalizedText.count < 500 {
            node.remove()
        }
        cleanConditionally(article, tag: "table")
        cleanConditionally(article, tag: "ul")
        cleanConditionally(article, tag: "ol")
        cleanConditionally(article, tag: "div")
        cleanConditionally(article, tag: "section")
        // Headings that look like widgets ("Related", "Share this").
        for heading in article.elements(["h2", "h3"]) where classWeight(heading) < 0 { heading.remove() }
        // Empty paragraphs.
        for paragraph in article.elements("p") {
            let media = paragraph.elements(["img", "picture", "embed", "object", "iframe"]).count
            if media == 0, paragraph.normalizedText.isEmpty { paragraph.remove() }
        }
        // Single-cell tables are layout: keep their content.
        for table in article.elements("table") where table.attributes["data-laterly-table"] != "data" {
            let cells = table.elements(["td", "th"])
            if cells.count == 1 {
                let wrapper = HTMLNode.element("div")
                for child in cells[0].children { wrapper.append(child) }
                table.replace(with: wrapper)
            }
        }
        // Layout tables: menu cells full of links.
        for table in article.elements("table") where table.attributes["data-laterly-table"] != "data" {
            for cell in table.elements(["td", "th"]) where !cell.hasAncestorTable(below: table) {
                if linkDensity(cell) > 0.5, cell.normalizedText.count < 300 { cell.remove() }
            }
        }
        // Mail and app boilerplate.
        for node in article.descendants(where: { ["p", "div", "td", "span", "center"].contains($0.tag) }) {
            let text = node.normalizedText
            if text.count < 250, Patterns.boilerplate.matches(text), node.elements(["p", "img"]).isEmpty { node.remove() }
        }
        // Dangling separators and "Advertisement" labels.
        for node in article.descendants(where: { ["p", "div", "span"].contains($0.tag) }) {
            let text = node.normalizedText.lowercased()
            if ["advertisement", "advertisment", "ad", "sponsored", "story continues below advertisement", "continue reading below",
                "skip advertisement", "scroll to continue with content", "article continues below", "share", "share this article"].contains(text),
               node.elements("img").isEmpty {
                node.remove()
            }
        }
    }

    private func fixLazyImages(_ article: HTMLNode) {
        for image in article.elements("img") {
            let src = image.attribute("src") ?? ""
            let isPlaceholder = src.isEmpty || src.hasPrefix("data:") || Patterns.trackingImage.matches(src)
                || src.lowercased().contains("placeholder") || src.lowercased().contains("lazy")
            if !isPlaceholder, image.attribute("srcset") != nil || image.attribute("data-srcset") == nil { continue }
            for (name, value) in image.attributes.sorted(by: { $0.key < $1.key }) where name != "src" && name.hasPrefix("data-") {
                if name.contains("srcset") {
                    image.attributes["srcset"] = value
                } else if Patterns.imageExtension.matches(value), !value.contains(" "), isPlaceholder {
                    image.attributes["src"] = value
                }
            }
        }
    }

    private func markDataTables(_ article: HTMLNode) {
        for table in article.elements("table") {
            table.attributes["data-laterly-table"] = isDataTable(table) ? "data" : "layout"
        }
    }

    private func isDataTable(_ table: HTMLNode) -> Bool {
        if table.attribute("role") == "presentation" || table.attribute("datatable") == "0" { return false }
        if table.attribute("summary") != nil { return true }
        if table.firstElement("caption") != nil { return true }
        if !table.elements(["col", "colgroup", "tfoot", "thead", "th"]).isEmpty { return true }
        if table.firstElement("table") != nil { return false }
        let rows = table.elements("tr")
        let columns = rows.map { $0.elementChildren.filter { $0.tag == "td" || $0.tag == "th" }.count }.max() ?? 0
        if rows.count >= 10 || columns > 4 { return true }
        return rows.count * columns > 10
    }

    private func cleanConditionally(_ article: HTMLNode, tag: String) {
        guard flags.cleanConditionally else { return }
        for node in article.elements(tag).reversed() {
            guard node.parent != nil else { continue }
            if tag == "table", node.attributes["data-laterly-table"] == "data" { continue }
            if node.ancestors.contains(where: { $0.tag == "table" && $0.attributes["data-laterly-table"] == "data" }) { continue }
            if node.hasAncestor("code") || node.hasAncestor("pre") { continue }
            let text = node.normalizedText
            var isList = tag == "ul" || tag == "ol"
            if !isList {
                let listLength = node.elements("li").reduce(0) { $0 + $1.normalizedText.count }
                isList = !text.isEmpty && Double(listLength) / Double(text.count) > 0.9
            }
            let weight = classWeight(node)
            if weight < 0 {
                node.remove()
                continue
            }
            guard commaCount(text) < 10 else { continue }
            let paragraphs = Double(node.elements("p").count)
            let images = Double(node.elements("img").count)
            let listItems = Double(node.elements("li").count) - 100
            let inputs = Double(node.elements("input").count)
            let headingLength = node.elements(["h1", "h2", "h3", "h4", "h5", "h6"]).reduce(0) { $0 + $1.normalizedText.count }
            let headingDensity = text.isEmpty ? 0 : Double(headingLength) / Double(text.count)
            let embeds = node.elements(["object", "embed", "iframe"]).filter { embed in
                !Patterns.videos.matches(embed.attributes.values.joined(separator: " "))
            }.count
            let density = linkDensity(node)
            let length = text.count
            let inFigure = node.hasAncestor("figure")
            var remove =
                (images > 1 && paragraphs / images < 0.5 && !inFigure) ||
                (!isList && listItems > paragraphs) ||
                (inputs > (paragraphs / 3).rounded(.down)) ||
                (!isList && headingDensity < 0.9 && length < 25 && (images == 0 || images > 2) && !inFigure) ||
                (!isList && weight < 25 && density > 0.2) ||
                (weight >= 25 && density > 0.5) ||
                ((embeds == 1 && length < 75) || embeds > 1)
            // Image galleries: lists where every item holds one image.
            if isList, remove {
                let items = node.elementChildren
                if !items.isEmpty, items.allSatisfy({ $0.elements("img").count == 1 }) { remove = false }
            }
            // A list of links inside running text (a table of contents) is clutter; a short list is not.
            if remove { node.remove() }
        }
    }
}

// MARK: - From cleaned HTML to blocks

struct BlockBuilder {
    let baseURL: URL
    private var blocks: [Block] = []

    init(baseURL: URL) { self.baseURL = baseURL }

    mutating func blocks(from container: HTMLNode) -> [Block] {
        blocks(in: container)
    }

    static let blockTags: Set<String> = [
        "p", "div", "section", "article", "main", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "pre",
        "figure", "table", "hr", "dl", "details", "summary", "header", "figcaption", "aside", "address", "center", "form",
        "fieldset", "picture", "li", "dt", "dd", "tr", "td", "th", "tbody", "thead", "tfoot", "img", "noscript", "body", "html",
    ]

    private func blocks(in node: HTMLNode) -> [Block] {
        var output: [Block] = []
        var inline = InlineAccumulator(baseURL: baseURL)
        func flush() {
            let runs = inline.finish()
            if !runs.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output.append(.paragraph(runs: runs))
            }
        }
        for child in node.children {
            if child.isText || !BlockBuilder.blockTags.contains(child.tag) || child.tag == "img" && isInlineIcon(child) {
                if child.isElement, containsBlock(child) {
                    flush()
                    output += blocks(in: child)
                } else {
                    var spill: [Block] = []
                    inline.append(child, style: [], link: nil, spill: &spill)
                    if !spill.isEmpty {
                        // An image inside running text: end the paragraph there.
                        let pending = inline.finish()
                        if !pending.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { output.append(.paragraph(runs: pending)) }
                        output += spill
                    }
                }
                continue
            }
            flush()
            output += block(for: child)
        }
        flush()
        return output
    }

    private func containsBlock(_ node: HTMLNode) -> Bool {
        node.children.contains { $0.isElement && (["p", "div", "ul", "ol", "table", "pre", "blockquote", "figure", "h2", "h3", "h4", "h5", "h6", "section"].contains($0.tag) || containsBlock($0)) }
    }

    private func block(for node: HTMLNode) -> [Block] {
        switch node.tag {
        case "p", "summary", "address", "dt", "dd", "figcaption":
            var inline = InlineAccumulator(baseURL: baseURL)
            var spill: [Block] = []
            var result: [Block] = []
            let style: InlineStyle = node.tag == "dt" || node.tag == "summary" ? .bold : (node.tag == "figcaption" ? .italic : [])
            for child in node.children {
                if child.isElement, ["ul", "ol", "table", "pre", "blockquote", "div", "figure"].contains(child.tag) {
                    let runs = inline.finish()
                    if !runs.plainText.trimmingCharacters(in: .whitespaces).isEmpty { result.append(.paragraph(runs: runs)) }
                    result += block(for: child)
                    continue
                }
                inline.append(child, style: style, link: nil, spill: &spill)
                if !spill.isEmpty {
                    let runs = inline.finish()
                    if !runs.plainText.trimmingCharacters(in: .whitespaces).isEmpty { result.append(.paragraph(runs: runs)) }
                    result += spill
                    spill.removeAll()
                }
            }
            let runs = inline.finish()
            if !runs.plainText.trimmingCharacters(in: .whitespaces).isEmpty { result.append(.paragraph(runs: runs)) }
            return result
        case "h1", "h2", "h3", "h4", "h5", "h6":
            var inline = InlineAccumulator(baseURL: baseURL)
            var spill: [Block] = []
            for child in node.children { inline.append(child, style: [], link: nil, spill: &spill) }
            let runs = inline.finish().map { InlineRun($0.text, style: $0.style.subtracting(.bold), link: $0.link) }
            guard !runs.plainText.isEmpty else { return spill }
            let level = Int(node.tag.dropFirst()) ?? 2
            return [.heading(level: min(max(level, 2), 4), runs: runs)] + spill
        case "blockquote":
            let inner = blocks(in: node)
            if inner.isEmpty || isNestedTooDeep(node) { return inner }
            return [.quote(blocks: inner)]
        case "ul", "ol":
            var items: [[Block]] = []
            for item in node.elementChildren {
                if item.tag == "li" {
                    let content = blocks(in: item)
                    if !content.isEmpty { items.append(content) }
                } else if item.tag == "ul" || item.tag == "ol", !items.isEmpty {
                    items[items.count - 1] += block(for: item)
                }
            }
            guard !items.isEmpty else { return [] }
            if isNestedTooDeep(node) { return items.flatMap { $0 } }
            let start = PageNumber.int(node.attribute("start"), in: -1_000_000...1_000_000) ?? 1
            return [.list(ordered: node.tag == "ol", start: start, items: items)]
        case "pre":
            var text = ""
            appendPreformatted(node, to: &text)
            text = text.trimmingCharacters(in: .newlines)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            return [.code(text: text, language: language(of: node))]
        case "figure", "picture":
            let images = node.elements("img")
            let captionNode = node.firstElement("figcaption")
            if images.isEmpty {
                var inner = blocks(in: node)
                if let captionNode, inner.isEmpty {
                    inner = block(for: captionNode)
                }
                return inner
            }
            var result: [Block] = []
            for (index, img) in images.enumerated() {
                guard var image = imageBlock(img, picture: img.parent?.tag == "picture" ? img.parent : nil) else { continue }
                if index == images.count - 1, let captionNode {
                    var inline = InlineAccumulator(baseURL: baseURL)
                    var spill: [Block] = []
                    for child in captionNode.children { inline.append(child, style: [], link: nil, spill: &spill) }
                    image.caption = inline.finish()
                }
                result.append(.image(image))
            }
            return result
        case "img":
            return imageBlock(node, picture: nil).map { [.image($0)] } ?? []
        case "table":
            if node.attributes["data-laterly-table"] == "data" {
                return table(node)
            }
            var result: [Block] = []
            for cell in node.elements(["td", "th"]) where !cell.hasAncestorTable(below: node) {
                result += blocks(in: cell)
            }
            return result
        case "hr":
            return [.rule]
        case "dl":
            var result: [Block] = []
            for child in node.elementChildren { result += block(for: child) }
            return result
        case "li", "tr", "td", "th", "tbody", "thead", "tfoot":
            return blocks(in: node)
        default:
            return blocks(in: node)
        }
    }

    /// Quotes and lists nested past any use keep their text and lose the nesting: the stored JSON can only be
    /// read back to a limited depth.
    private func isNestedTooDeep(_ node: HTMLNode) -> Bool {
        node.ancestors.count { ["blockquote", "ul", "ol"].contains($0.tag) } >= 16
    }

    private func table(_ node: HTMLNode) -> [Block] {
        var rows: [[TableCell]] = []
        for row in node.elements("tr") where !row.hasAncestorTable(below: node) {
            let inHead = row.hasAncestor("thead", maxDepth: 2)
            var cells: [TableCell] = []
            for cell in row.elementChildren where cell.tag == "td" || cell.tag == "th" {
                var inline = InlineAccumulator(baseURL: baseURL)
                var spill: [Block] = []
                for child in cell.children { inline.append(child, style: [], link: nil, spill: &spill) }
                let runs = inline.finish().map { InlineRun($0.text.replacingOccurrences(of: "\u{2028}", with: " "), style: $0.style, link: $0.link) }
                cells.append(TableCell(runs: runs, isHeader: cell.tag == "th" || inHead))
                if cells.count >= 12 { break }
            }
            if !cells.isEmpty { rows.append(cells) }
        }
        var result: [Block] = []
        if let caption = node.firstElement("caption")?.normalizedText, !caption.isEmpty {
            result.append(.paragraph(runs: [InlineRun(caption, style: .bold)]))
        }
        if !rows.isEmpty { result.append(.table(rows: rows)) }
        return result
    }

    private func appendPreformatted(_ node: HTMLNode, to text: inout String) {
        for child in node.children {
            if child.isText {
                text += child.text
            } else if child.tag == "br" {
                text += "\n"
            } else {
                appendPreformatted(child, to: &text)
                if ["div", "p", "li"].contains(child.tag), !text.hasSuffix("\n") { text += "\n" }
            }
        }
    }

    private func language(of node: HTMLNode) -> String? {
        let classes = (node.className + " " + (node.firstElement("code")?.className ?? "")).split(separator: " ")
        for item in classes {
            for prefix in ["language-", "lang-", "highlight-source-"] where item.hasPrefix(prefix) {
                return String(item.dropFirst(prefix.count))
            }
        }
        return node.attribute("data-lang") ?? node.attribute("data-language")
    }

    private func isInlineIcon(_ image: HTMLNode) -> Bool {
        let width = Int(image.attribute("width") ?? "") ?? 0
        let height = Int(image.attribute("height") ?? "") ?? 0
        return width > 0 && height > 0 && width <= 40 && height <= 40
    }

    func imageBlock(_ img: HTMLNode, picture: HTMLNode?) -> ArticleImage? {
        // The reader lays pictures out at this size until they load.
        let width = PageNumber.int(img.attribute("width")?.filter(\.isNumber), in: 0...20_000)
        let height = PageNumber.int(img.attribute("height")?.filter(\.isNumber), in: 0...20_000)
        if let width, let height, width <= 48, height <= 48 { return nil }
        var candidates: [(String, Int)] = []
        if let picture {
            for source in picture.elements("source") {
                if let type = source.attribute("type"), !(type.contains("jpeg") || type.contains("png") || type.contains("webp") || type.contains("avif") || type.contains("gif")) { continue }
                if let set = source.attribute("srcset") ?? source.attribute("data-srcset") { candidates += parseSrcset(set) }
            }
        }
        if let set = img.attribute("srcset") ?? img.attribute("data-srcset") { candidates += parseSrcset(set) }
        let chosen = candidates.filter { $0.1 <= 2400 }.max(by: { $0.1 < $1.1 })?.0 ?? candidates.first?.0
        var source = chosen
        if source == nil {
            for name in ["src", "data-src", "data-original", "data-lazy-src", "data-hi-res-src", "data-url", "data-full-src"] {
                if let value = img.attribute(name), !value.isEmpty, !value.hasPrefix("data:") {
                    source = value
                    break
                }
            }
        }
        guard let raw = source, let absolute = LinkResolver.absolute(raw, base: baseURL), !Patterns.trackingImage.matches(absolute) else { return nil }
        let alt = (img.attribute("alt") ?? img.attribute("title") ?? "").collapsingWhitespace()
        return ArticleImage(source: absolute, alt: alt, caption: [], width: width, height: height)
    }

    private func parseSrcset(_ value: String) -> [(String, Int)] {
        value.split(separator: ",").compactMap { part in
            let pieces = part.trimmingCharacters(in: .whitespaces).split(separator: " ")
            guard let url = pieces.first, !url.hasPrefix("data:") else { return nil }
            var weight = 1
            if pieces.count > 1 {
                let descriptor = pieces[1].lowercased()
                if descriptor.hasSuffix("w") { weight = Int(descriptor.dropLast()) ?? 1 }
                else if descriptor.hasSuffix("x") { weight = PageNumber.int((Double(descriptor.dropLast()) ?? 1) * 1000, max: 1_000_000) ?? 1 }
            }
            return (String(url), weight)
        }
    }
}

extension HTMLNode {
    /// Whether a table sits between this node and `outer` (so the node belongs to a nested table).
    func hasAncestorTable(below outer: HTMLNode) -> Bool {
        var node = parent
        while let current = node, current !== outer {
            if current.tag == "table" { return true }
            node = current.parent
        }
        return false
    }
}

/// Collects inline content into runs, collapsing whitespace the way a browser does.
struct InlineAccumulator {
    let baseURL: URL
    private var runs: [InlineRun] = []
    private var pendingSpace = false

    init(baseURL: URL) { self.baseURL = baseURL }

    mutating func append(_ node: HTMLNode, style: InlineStyle, link: String?, spill: inout [Block]) {
        if node.isText {
            appendText(node.text, style: style, link: link)
            return
        }
        var style = style
        var link = link
        switch node.tag {
        case "br":
            appendLiteral("\u{2028}", style: style, link: link)
            return
        case "img":
            let builder = BlockBuilder(baseURL: baseURL)
            if let image = builder.imageBlock(node, picture: nil) {
                let width = image.width ?? 999
                let height = image.height ?? 999
                if width > 40 || height > 40 { spill.append(.image(image)) }
            }
            return
        case "picture":
            let builder = BlockBuilder(baseURL: baseURL)
            if let img = node.firstElement("img"), let image = builder.imageBlock(img, picture: node) { spill.append(.image(image)) }
            return
        case "script", "style", "svg", "button", "input", "select", "textarea", "noscript", "iframe", "video", "audio", "object", "embed":
            return
        case "b", "strong": style.insert(.bold)
        case "i", "em", "cite", "dfn", "var": style.insert(.italic)
        case "code", "kbd", "samp", "tt": style.insert(.code)
        case "s", "del", "strike": style.insert(.strikethrough)
        case "sup": style.insert(.superscript)
        case "sub": style.insert(.subscript)
        case "a":
            if let href = node.attribute("href"), let absolute = LinkResolver.absolute(href, base: baseURL) {
                link = absolute
            }
        case "q":
            appendText("\u{201C}", style: style, link: link)
            for child in node.children { append(child, style: style, link: link, spill: &spill) }
            appendText("\u{201D}", style: style, link: link)
            return
        default:
            break
        }
        for child in node.children { append(child, style: style, link: link, spill: &spill) }
    }

    private mutating func appendText(_ text: String, style: InlineStyle, link: String?) {
        var output = ""
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace && scalar != "\u{00A0}" || scalar == "\u{200B}" || scalar == "\u{FEFF}" {
                pendingSpace = true
            } else {
                if pendingSpace, !(runs.isEmpty && output.isEmpty), !endsWithLineBreak(output) {
                    output.unicodeScalars.append(" ")
                }
                pendingSpace = false
                output.unicodeScalars.append(scalar == "\u{00A0}" ? " " : scalar)
            }
        }
        guard !output.isEmpty else { return }
        add(output, style: style, link: link)
    }

    private func endsWithLineBreak(_ pending: String) -> Bool {
        if let last = pending.last { return last == "\u{2028}" }
        return runs.last?.text.last == "\u{2028}"
    }

    private mutating func appendLiteral(_ text: String, style: InlineStyle, link: String?) {
        pendingSpace = false
        guard !runs.isEmpty else { return } // a leading line break means nothing
        add(text, style: style, link: link)
    }

    private mutating func add(_ text: String, style: InlineStyle, link: String?) {
        if let last = runs.last, last.style == style, last.link == link {
            runs[runs.count - 1].text += text
        } else {
            runs.append(InlineRun(text, style: style, link: link))
        }
    }

    mutating func finish() -> [InlineRun] {
        var result = runs
        runs = []
        pendingSpace = false
        // Trim line breaks and spaces at both ends.
        while let first = result.first {
            let trimmed = String(first.text.drop(while: { $0 == " " || $0 == "\u{2028}" }))
            if trimmed.isEmpty { result.removeFirst() } else { result[0].text = trimmed; break }
        }
        while let last = result.last {
            var text = last.text
            while let character = text.last, character == " " || character == "\u{2028}" { text.removeLast() }
            if text.isEmpty { result.removeLast() } else { result[result.count - 1].text = text; break }
        }
        return result
    }
}
