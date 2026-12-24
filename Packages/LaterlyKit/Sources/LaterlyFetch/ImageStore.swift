import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Downloads an article's images, scales them to a sensible size and keeps them on disk, so articles read
/// offline with their pictures. Each article's images live in their own folder.
public struct ImageStore: Sendable {
    public let root: URL
    let session: URLSession
    /// Longest side kept, in pixels (enough for a Retina reading column).
    public static let maxPixelSize = 1800
    static let maxDownloadBytes = 25 * 1024 * 1024
    static let maxPixels = 200_000_000.0

    public init(root: URL, session: URLSession = PageFetcher.makeSession()) {
        self.root = root
        self.session = session
    }

    public struct Saved: Sendable, Equatable {
        public var source: String
        /// Relative to `root`.
        public var file: String
        public var bytes: Int
    }

    public func url(for file: String) -> URL { root.appendingPathComponent(file) }

    /// Downloads up to `limit` images for an article, a few at a time. Failures are skipped: the reader shows
    /// the image's description instead.
    public func store(_ sources: [String], linkId: Int64, limit: Int = 60, referer: URL? = nil) async -> [Saved] {
        let unique = Array(NSOrderedSet(array: sources).array.compactMap { $0 as? String }.prefix(limit))
        guard !unique.isEmpty else { return [] }
        let folder = root.appendingPathComponent(String(linkId), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var results: [Saved] = []
        await withTaskGroup(of: Saved?.self) { group in
            var iterator = unique.makeIterator()
            func addNext() -> Bool {
                guard let source = iterator.next() else { return false }
                group.addTask { await self.storeOne(source, folder: folder, linkId: linkId, referer: referer) }
                return true
            }
            for _ in 0..<4 { if !addNext() { break } }
            while let result = await group.next() {
                if let result { results.append(result) }
                _ = addNext()
            }
        }
        return results
    }

    func storeOne(_ source: String, folder: URL, linkId: Int64, referer: URL?) async -> Saved? {
        guard !Task.isCancelled, let data = await download(source, referer: referer) else { return nil }
        guard let encoded = Self.downsample(data) else { return nil }
        let name = Self.fileName(for: source) + "." + encoded.fileExtension
        let target = folder.appendingPathComponent(name)
        do {
            try encoded.data.write(to: target, options: .atomic)
        } catch {
            return nil
        }
        return Saved(source: source, file: "\(linkId)/\(name)", bytes: encoded.data.count)
    }

    private func download(_ source: String, referer: URL?) async -> Data? {
        guard let url = URL(string: source), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        var request = URLRequest(url: url)
        request.setValue("image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8", forHTTPHeaderField: "Accept")
        if let value = referer.flatMap({ Self.refererValue(page: $0, image: url) }) { request.setValue(value, forHTTPHeaderField: "Referer") }
        guard let (data, response) = try? await LimitedLoader.load(request, session: session, limit: { _ in Self.maxDownloadBytes }),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
        return data
    }

    /// What a browser sends by default: the page's address to its own site, only its origin to other sites, and
    /// nothing from a secure page to an insecure one. A saved address can hold a private token.
    static func refererValue(page: URL, image: URL) -> String? {
        guard var parts = URLComponents(url: page, resolvingAgainstBaseURL: true), let scheme = parts.scheme?.lowercased() else { return nil }
        if scheme == "https", image.scheme?.lowercased() != "https" { return nil }
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        if scheme != image.scheme?.lowercased() || page.host()?.lowercased() != image.host()?.lowercased() || page.port != image.port {
            parts.percentEncodedPath = "/"
            parts.percentEncodedQuery = nil
        }
        return parts.string
    }

    static func fileName(for source: String) -> String {
        SHA256.hash(data: Data(source.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    struct Encoded {
        var data: Data
        var fileExtension: String
    }

    /// Scales an image down (never up) and re-encodes it: JPEG for photos, PNG when it has transparency,
    /// GIF animations kept as they are when small.
    static func downsample(_ data: Data, maxPixelSize: Int = ImageStore.maxPixelSize, keepAnimation: Bool = true) -> Encoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let type = CGImageSourceGetType(source) as String? ?? ""
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        // Tracking pixels and spacers.
        if width > 0, height > 0, width <= 4 || height <= 4 { return nil }
        // A small file can claim dimensions that need gigabytes of memory to decode.
        guard Double(width) * Double(height) <= Self.maxPixels else { return nil }
        if keepAnimation, type == UTType.gif.identifier, max(width, height) <= 4096, CGImageSourceGetCount(source) > 1, data.count < 3 * 1024 * 1024 {
            return Encoded(data: data, fileExtension: "gif")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixelSize, max(width, height, 1)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let hasAlpha: Bool = switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: (properties[kCGImagePropertyHasAlpha] as? Bool) ?? true
        }
        let outputType = hasAlpha ? UTType.png : UTType.jpeg
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, outputType.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Encoded(data: output as Data, fileExtension: hasAlpha ? "png" : "jpg")
    }

    /// A small picture for the card (480 px), kept apart from the article images and never evicted.
    public func storeThumbnail(_ source: String, linkId: Int64, referer: URL? = nil) async -> String? {
        guard let data = await download(source, referer: referer),
              let encoded = Self.downsample(data, maxPixelSize: 480, keepAnimation: false) else { return nil }
        let folder = root.appendingPathComponent("thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "thumbs/\(linkId).\(encoded.fileExtension)"
        do { try encoded.data.write(to: root.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }

    public func remove(file: String) {
        try? FileManager.default.removeItem(at: url(for: file))
    }

    public func removeFolder(linkId: Int64) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(String(linkId), isDirectory: true))
    }
}
