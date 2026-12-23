import Foundation

/// Cleans saved links: drops tracking parameters, and makes a key that treats the same page saved twice
/// (http and https, with and without `www.`, a trailing slash, reordered query) as one.
public enum LinkCleaner {
    /// Query parameters that only track where a click came from.
    static let trackingParameters: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
        "mc_cid", "mc_eid", "mkt_tok", "igshid", "igsh", "_hsenc", "_hsmi", "__hstc", "__hssc", "__hsfp", "hsctatracking",
        "ref_src", "ref_url", "s_cid", "s_kwcid", "cmpid", "ncid", "sr_share", "spm", "vero_conv", "vero_id", "oly_anon_id",
        "oly_enc_id", "rb_clickid", "wickedid", "trk", "trkcampaign", "scid", "ss_source", "ss_campaign_id", "si",
        "sc_cid", "cid_source", "pk_campaign", "pk_kwd", "pk_source", "pk_medium", "piwik_campaign", "piwik_kwd",
        "mtm_campaign", "mtm_source", "mtm_medium", "mtm_content", "_ga", "_gl", "ga_source", "ga_medium", "ga_campaign",
        "zanpid", "ranmid", "ranEAID", "ransiteid", "ito", "at_medium", "at_campaign", "at_custom1", "at_custom2",
        "fb_action_ids", "fb_action_types", "fb_source", "fb_ref", "action_object_map", "action_type_map", "action_ref_map",
        "smid", "smtyp", "cmp", "mbid", "rss", "utm",
    ]

    static func isTracking(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("utm_") || lower.hasPrefix("pk_") || lower.hasPrefix("mtm_") || trackingParameters.contains(lower)
            || lower.hasPrefix("__twitter") || lower.hasPrefix("_branch")
    }

    /// The link without tracking parameters. Returns nil for anything that is not a web address.
    public static func clean(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        components.scheme = scheme
        components.host = host.lowercased()
        if let items = components.queryItems {
            let kept = items.filter { !isTracking($0.name) }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        // A fragment that only carries tracking ("#utm_source=…", ":~:text=") goes too.
        if let fragment = components.fragment, fragment.lowercased().hasPrefix("utm_") || fragment.hasPrefix(":~:") {
            components.fragment = nil
        }
        if (scheme == "http" && components.port == 80) || (scheme == "https" && components.port == 443) {
            components.port = nil
        }
        return components.url
    }

    /// Parses what a person typed or pasted: adds https:// to "example.com/page".
    public static func parse(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'")))
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            guard scheme == "http" || scheme == "https" else { return nil }
            return url.host() == nil ? nil : url
        }
        // Bare domains: require a dot and a plausible top-level domain.
        let candidate = "https://" + trimmed
        guard let url = URL(string: candidate), let host = url.host(), host.contains("."),
              let tld = host.split(separator: ".").last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return nil }
        return url
    }

    /// Finds every web link in a piece of text (a pasted paragraph, a dragged selection).
    public static func links(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        var result: [URL] = []
        for match in detector.matches(in: text, range: range) {
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let cleaned = clean(url) else { continue }
            if seen.insert(dedupeKey(cleaned)).inserted { result.append(cleaned) }
        }
        return result
    }

    /// One key per page: lowercased host without `www.`, no scheme, no fragment, no trailing slash, sorted query.
    public static func dedupeKey(_ url: URL) -> String {
        let cleaned = clean(url) ?? url
        guard var components = URLComponents(url: cleaned, resolvingAgainstBaseURL: false) else { return cleaned.absoluteString.lowercased() }
        var host = components.host?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m."), host.split(separator: ".").count > 2 { host.removeFirst(2) }
        if host == "mobile.twitter.com" || host == "x.com" { host = "twitter.com" }
        var path = components.percentEncodedPath
        if path.isEmpty { path = "/" }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/index.html", "/index.htm", "/index.php"] where path.lowercased().hasSuffix(suffix) {
            path = String(path.dropLast(suffix.count))
            if path.isEmpty { path = "/" }
        }
        // AMP versions are the same article.
        if path.hasSuffix("/amp") { path = String(path.dropLast(4)) }
        if path.isEmpty { path = "/" }
        var key = host
        if let port = components.port { key += ":\(port)" }
        key += path
        if let items = components.queryItems?.filter({ !isTracking($0.name) && $0.name.lowercased() != "amp" }), !items.isEmpty {
            let sorted = items.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            components.queryItems = sorted
            key += "?" + (components.percentEncodedQuery ?? "")
        }
        // YouTube: the video id is the page.
        if host == "youtube.com", path == "/watch", let id = URLComponents(url: cleaned, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value {
            key = "youtube.com/watch?v=" + id
        } else if host == "youtu.be" {
            key = "youtube.com/watch?v=" + path.dropFirst()
        }
        return key
    }

    /// A short label for a site: "nytimes.com".
    public static func displayHost(_ url: URL) -> String {
        var host = url.host()?.lowercased() ?? url.absoluteString
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
}
