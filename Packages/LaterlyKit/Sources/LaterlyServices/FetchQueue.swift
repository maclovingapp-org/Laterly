import Foundation
import LaterlyCore
import LaterlyFetch
import LaterlyStore
import Network

/// Fetches saved links in the background: a few at a time, never two at once from the same site, at
/// least a second apart per site, paused while offline, retried later when a fetch fails. Saving never
/// waits for it.
public actor FetchQueue {
    public struct Status: Sendable, Equatable {
        public var active: Int
        public var waiting: Int
        public var isOnline: Bool
        public var isPaused: Bool

        public init(active: Int, waiting: Int, isOnline: Bool, isPaused: Bool) {
            self.active = active
            self.waiting = waiting
            self.isOnline = isOnline
            self.isPaused = isPaused
        }
    }

    let store: LibraryStore
    let fetcher: PageFetcher
    let images: ImageStore
    let documentsFolder: URL
    let maxConcurrent: Int
    let perHostSpacing: TimeInterval
    /// How long to wait before looking again after a fetch said there's no connection.
    let offlineRecheck: TimeInterval

    private var running: [Int64: (host: String, task: Task<Void, Never>)] = [:]
    private var lastRequest: [String: Date] = [:]
    private var isOnline = true
    private var isPaused = false
    private var started = false
    private var wakeTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var statusHandler: (@Sendable (Status) -> Void)?
    /// Cache limit for article images, in bytes. Thumbnails and PDFs don't count.
    private var imageCacheLimit: Int

    public init(store: LibraryStore, fetcher: PageFetcher = PageFetcher(), images: ImageStore, documentsFolder: URL,
                maxConcurrent: Int = 3, perHostSpacing: TimeInterval = 1.0, offlineRecheck: TimeInterval = 30, imageCacheLimit: Int = 2 * 1024 * 1024 * 1024) {
        self.store = store
        self.fetcher = fetcher
        self.images = images
        self.documentsFolder = documentsFolder
        self.maxConcurrent = maxConcurrent
        self.perHostSpacing = perHostSpacing
        self.offlineRecheck = offlineRecheck
        self.imageCacheLimit = imageCacheLimit
    }

    public func setStatusHandler(_ handler: @escaping @Sendable (Status) -> Void) {
        statusHandler = handler
    }

    public func setImageCacheLimit(_ bytes: Int) async {
        imageCacheLimit = bytes
        await trimImageCache()
    }

    /// Starts the queue: recovers fetches a force quit interrupted, watches the network and begins work.
    public func start(watchNetwork: Bool = true) {
        guard !started else { return }
        started = true
        try? store.resetInterruptedFetches()
        if watchNetwork {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let online = path.status == .satisfied
                Task { await self?.setOnline(online) }
            }
            monitor.start(queue: DispatchQueue(label: "com.macloving.laterly.network"))
            pathMonitor = monitor
        }
        pump()
    }

    public func stop() {
        pathMonitor?.cancel()
        pathMonitor = nil
        wakeTask?.cancel()
        for (_, entry) in running { entry.task.cancel() }
        running.removeAll()
        started = false
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        if !paused { pump() }
        reportStatus()
    }

    func setOnline(_ online: Bool) {
        let cameBack = online && !isOnline
        isOnline = online
        if cameBack {
            // Links that failed only because we were offline go straight back to the queue.
            pump()
        }
        reportStatus()
    }

    /// Call after saving or importing so new links are fetched promptly.
    public func kick() {
        pump()
    }

    /// Fetches one link now (the reader's "Fetch Again").
    public func refetch(_ id: Int64) {
        try? store.retry([id])
        pump()
    }

    /// Waits until nothing is running or waiting (tests and the Debug fixture mode).
    public func waitUntilIdle(timeout: TimeInterval = 120) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let waiting = (try? store.nextJobs(limit: 1, excluding: Set(running.keys)).count) ?? 0
            if running.isEmpty && waiting == 0 { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func pump() {
        guard started, !isPaused, isOnline else {
            reportStatus()
            return
        }
        let free = maxConcurrent - running.count
        guard free > 0 else { return }
        let candidates = (try? store.nextJobs(limit: free * 6, excluding: Set(running.keys))) ?? []
        var busyHosts = Set(running.values.map(\.host))
        var scheduled = 0
        var soonestHostWait: TimeInterval?
        for job in candidates where scheduled < free {
            let host = URL(string: job.url)?.host()?.lowercased() ?? job.url
            guard !busyHosts.contains(host) || host == "127.0.0.1" || host == "localhost" else { continue }
            // Politeness is for other people's servers; the local test server doesn't need it.
            let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
            if !isLoopback, let last = lastRequest[host] {
                let wait = perHostSpacing - Date().timeIntervalSince(last)
                if wait > 0 {
                    soonestHostWait = min(soonestHostWait ?? wait, wait)
                    continue
                }
            }
            busyHosts.insert(host)
            lastRequest[host] = Date()
            scheduled += 1
            let task = Task { [weak self] in
                await self?.process(job)
                await self?.finished(job.id)
            }
            running[job.id] = (host, task)
        }
        if let wait = soonestHostWait, running.count < maxConcurrent {
            scheduleWake(after: wait)
        } else if running.isEmpty, candidates.isEmpty {
            scheduleRetryWake()
        }
        reportStatus()
    }

    private func finished(_ id: Int64) {
        running[id] = nil
        pump()
    }

    private func scheduleWake(after seconds: TimeInterval) {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(seconds, 0.05)))
            guard !Task.isCancelled else { return }
            await self?.kick()
        }
    }

    private func scheduleRetryWake() {
        guard let next = try? store.nextRetryDate() else { return }
        scheduleWake(after: max(next.timeIntervalSinceNow, 1))
    }

    /// A fetch found no connection. The network watcher only speaks up when something changes, so without a
    /// second look a brief drop it never noticed would stop the queue until the next launch.
    private func wentOffline() {
        guard isOnline else { return }
        isOnline = false
        Task { [weak self, offlineRecheck] in
            try? await Task.sleep(for: .seconds(offlineRecheck))
            await self?.checkConnection()
        }
    }

    private func checkConnection() {
        guard started, !isOnline, pathMonitor?.currentPath.status ?? .satisfied == .satisfied else { return }
        setOnline(true)
    }

    private func reportStatus() {
        guard let statusHandler else { return }
        let waiting = (try? store.counts().waiting) ?? 0
        statusHandler(Status(active: running.count, waiting: waiting, isOnline: isOnline, isPaused: isPaused))
    }

    // MARK: One link

    private func process(_ job: FetchJob) async {
        guard let url = URL(string: job.url) else {
            try? store.markFailed(job.id, reason: FetchFailure.notWeb.reason, gone: true)
            return
        }
        try? store.markFetching(job.id)
        do {
            let outcome = try await fetcher.fetch(url)
            try Task.checkCancellation()
            try await store(outcome, for: job.id)
        } catch let failure as FetchFailure {
            if failure == .offline {
                try? store.retry([job.id])
                wentOffline()
            } else {
                try? store.markFailed(job.id, reason: failure.reason, gone: failure.isGone)
            }
        } catch is CancellationError {
            try? store.retry([job.id])
        } catch {
            try? store.markFailed(job.id, reason: "The page couldn't be saved.", gone: false)
        }
    }

    private func store(_ outcome: FetchOutcome, for id: Int64) async throws {
        switch outcome {
        case let .article(article, finalURL):
            let page = StoredPage(
                finalURL: finalURL.absoluteString, title: article.title, author: article.author, siteName: article.siteName,
                publishedAt: article.publishedAt, excerpt: article.excerpt, leadImageURL: article.leadImage, kind: article.kind,
                completeness: article.completeness, content: article.content, plainText: article.content.plainText,
                wordCount: article.kind == .video ? nil : article.wordCount, videoDuration: article.videoDuration)
            try store.storePage(page, for: id)
            // Text first, so the article reads right away; then its pictures.
            if let lead = article.leadImage, let thumb = await images.storeThumbnail(lead, linkId: id, referer: finalURL) {
                try? store.setLeadImageFile(id, file: thumb)
            }
            let sources = article.content.images.map(\.source)
            if !sources.isEmpty {
                let saved = await images.store(sources, linkId: id, referer: finalURL)
                for image in saved {
                    try? store.recordImage(linkId: id, source: image.source, file: image.file, bytes: image.bytes)
                }
                // Touch the link so open readers redraw with the pictures.
                try? store.setLeadImageFile(id, file: try? store.summary(id: id)?.leadImageFile)
                await trimImageCache()
            }
        case let .pdf(data, title, author, text, _, finalURL):
            try FileManager.default.createDirectory(at: documentsFolder, withIntermediateDirectories: true)
            let file = "\(id).pdf"
            try data.write(to: documentsFolder.appendingPathComponent(file), options: .atomic)
            let words = text.split(whereSeparator: \.isWhitespace).count
            let excerpt = text.collapsingWhitespace().prefix(240)
            try store.storePage(StoredPage(
                finalURL: finalURL.absoluteString, title: title, author: author, siteName: LinkCleaner.displayHost(finalURL),
                excerpt: excerpt.isEmpty ? nil : String(excerpt), kind: .pdf, completeness: words > 0 ? .full : .titleOnly,
                plainText: text, wordCount: words > 0 ? words : nil, documentFile: file), for: id)
        case let .image(finalURL, _):
            let content = ArticleContent(blocks: [.image(ArticleImage(source: finalURL.absoluteString))])
            try store.storePage(StoredPage(finalURL: finalURL.absoluteString, title: finalURL.lastPathComponent,
                                           siteName: LinkCleaner.displayHost(finalURL), kind: .image, completeness: .full,
                                           content: content, plainText: ""), for: id)
            let saved = await images.store([finalURL.absoluteString], linkId: id)
            for image in saved { try? store.recordImage(linkId: id, source: image.source, file: image.file, bytes: image.bytes) }
            if let thumb = await images.storeThumbnail(finalURL.absoluteString, linkId: id) { try? store.setLeadImageFile(id, file: thumb) }
        case let .other(contentType, finalURL):
            try store.storePage(StoredPage(finalURL: finalURL.absoluteString, siteName: LinkCleaner.displayHost(finalURL),
                                           excerpt: "A \(contentType.isEmpty ? "file" : contentType) file. Laterly keeps the link; open it in your browser.",
                                           kind: .other, completeness: .titleOnly), for: id)
        }
    }

    private func trimImageCache() async {
        guard let total = try? store.totalImageBytes(), total > imageCacheLimit else { return }
        // Free a little more than needed so we don't trim after every article.
        let target = total - Int(Double(imageCacheLimit) * 0.9)
        guard let victims = try? store.imagesToEvict(toFree: target) else { return }
        for image in victims { images.remove(file: image.file) }
        try? store.forgetImages(victims.map(\.id))
    }
}
