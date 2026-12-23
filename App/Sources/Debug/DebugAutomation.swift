#if DEBUG
import AppKit
import LaterlyCore
import LaterlyStore
import MaclovingOnboarding
import SwiftUI

/// Debug-only automation, driven by launch arguments and the local test server (script/fixture-server.py):
///
/// - `--journey http://127.0.0.1:47613`: runs the acceptance journeys in the real app against the test server
///   (every save route, the edge cases, highlights, export, a 2,000-link Pocket import) in a temporary
///   library, then posts a JSON report to the server and quits.
/// - `--snapshots http://127.0.0.1:47613`: with `--fixtures`, renders the main window, its states, Settings,
///   the sheets and every onboarding page in light and dark, uploads the PNGs to the server and quits.
///
/// Results travel over HTTP because the app is sandboxed and can't write into the repository.
@MainActor
enum DebugAutomation {
    static func startIfRequested() {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--journey"), index + 1 < arguments.count, let server = URL(string: arguments[index + 1]) {
            Task {
                var journey = Journey(server: server)
                await journey.run()
            }
        }
        if let index = arguments.firstIndex(of: "--snapshots"), index + 1 < arguments.count, let server = URL(string: arguments[index + 1]) {
            Task { await Snapshots(server: server).run() }
        }
    }

    static func upload(_ data: Data, name: String, to server: URL) async {
        var request = URLRequest(url: server.appendingPathComponent("upload").appending(queryItems: [URLQueryItem(name: "name", value: name)]))
        request.httpMethod = "PUT"
        request.httpBody = data
        _ = try? await URLSession.shared.data(for: request)
    }

    static func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

// MARK: - Journeys

@MainActor
struct Journey {
    let server: URL
    var report: [String: Any] = [:]

    func page(_ path: String) -> String { server.appendingPathComponent(path).absoluteString }

    mutating func run() async {
        let model = AppModel.shared
        // A temporary library, so journeys never touch real data.
        guard let store = model.store else { return finish(error: "no library") }
        var timings: [String: Double] = [:]

        // 1. Every save route.
        var start = Date()
        model.saveLinks(in: page("pages/news-article-tag.html"), source: .paste)
        timings["savePasteMs"] = Date().timeIntervalSince(start) * 1000
        start = Date()
        AppDelegate.shared?.handle(url: URL(string: "laterly://save?url=\(page("pages/wordpress-classic.html").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")&tags=work,bikes")!)
        timings["saveURLSchemeMs"] = Date().timeIntervalSince(start) * 1000
        try? SaveQueue(directory: model.paths.queue).enqueue(QueuedSave(url: page("pages/medium-post.html"), title: "Shared from a browser", tags: ["shared"], source: .share))
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(SaveQueue.darwinNotification as CFString), nil, nil, true)
        let intent = SaveLinkIntent()
        intent.url = URL(string: page("pages/docs-reference.html"))!
        intent.tags = "docs"
        start = Date()
        _ = try? await intent.perform()
        timings["saveShortcutMs"] = Date().timeIntervalSince(start) * 1000
        model.saveLinks(in: "Dropped text with a link \(page("pages/github-readme.html")) in it", source: .drop)
        // 2. Edge cases: a dead link, a paywalled page, a PDF, a video, an article with pictures.
        for path in ["dead", "paid", "report.pdf", "watch", "photo-article"] {
            model.saveLinks(in: page(path), source: .paste)
        }
        await DebugAutomation.wait(1.5)
        await waitForFetches(store, timeout: 90)

        var routes: [String: String] = [:]
        for (name, path) in [("paste", "news-article-tag"), ("urlScheme", "wordpress-classic"), ("share", "medium-post"), ("shortcut", "docs-reference"), ("drop", "github-readme")] {
            let match = (try? store.summaries(filter: LibraryFilter(scope: .all)))?.first { $0.url.contains(path) }
            routes[name] = match.map { "\($0.state.rawValue)/\($0.completeness?.rawValue ?? "-")/\($0.readingMinutes ?? 0)min/tags:\($0.tags.map(\.name).joined(separator: ","))" } ?? "missing"
        }
        report["routes"] = routes
        var edges: [String: String] = [:]
        for path in ["dead", "paid", "report.pdf", "watch", "photo-article"] {
            let match = (try? store.summaries(filter: LibraryFilter(scope: .all)))?.first { $0.url.hasSuffix("/" + path) }
            edges[path] = match.map { "\($0.state.rawValue)/\($0.kind.rawValue)/\($0.completeness?.rawValue ?? "-")/\($0.failureReason ?? "")" } ?? "missing"
        }
        report["edgeCases"] = edges

        // 3. Read it, highlight, annotate, export highlights. Then stop the server and read again offline.
        if let photo = (try? store.summaries(filter: LibraryFilter(scope: .all)))?.first(where: { $0.url.hasSuffix("/photo-article") }) {
            model.selection = photo.id
            await DebugAutomation.wait(1)
            if let detail = try? store.detail(id: photo.id), let text = detail.content?.canonicalText {
                report["photoImagesStored"] = detail.images.count
                report["photoImageFilesOnDisk"] = detail.images.values.filter { FileManager.default.fileExists(atPath: model.imageURL($0).path) }.count
                let range = (text as NSString).range(of: "routine is a kind of infrastructure")
                model.readerCanonicalText = text
                model.readerSelection = range.location == NSNotFound ? nil : range
                model.highlightSelection(color: .green)
                if let highlight = try? store.detail(id: photo.id)?.highlights.first {
                    model.setHighlightNote(highlight, "Checked by the journey")
                }
                let items = (try? store.exportItems(includeContent: false, onlyHighlighted: true)) ?? []
                let markdown = ExportWriters.highlightsMarkdown(items)
                report["highlightExportHasQuote"] = markdown.contains("routine is a kind of infrastructure")
                report["highlightExportHasNote"] = markdown.contains("Checked by the journey")
            }
        }

        // 4. Export everything.
        let exportRoot = FileManager.default.temporaryDirectory.appendingPathComponent("LaterlyJourneyExport-\(UUID().uuidString)")
        var exports: [String: Int] = [:]
        for format in ExportFormat.allCases {
            let target = exportRoot.appendingPathComponent(format.defaultName)
            exports[format.rawValue] = (try? Exporter.export(store: store, filter: LibraryFilter(scope: .all), format: format, to: target, imagesRoot: model.paths.images)) ?? -1
        }
        if let files = FileManager.default.enumerator(atPath: exportRoot.path)?.allObjects as? [String] {
            report["exportFiles"] = files.count
            report["exportImages"] = files.filter { $0.contains("/images/") && ($0.hasSuffix(".jpg") || $0.hasSuffix(".png")) }.count
        }
        report["exports"] = exports

        // 5. Import a 2,000-link Pocket export while watching the main thread.
        let watchdog = MainThreadWatchdog()
        watchdog.start()
        if let (data, _) = try? await URLSession.shared.data(from: server.appendingPathComponent("pocket-export-2000.csv")) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-export.csv")
            try? data.write(to: file)
            let importStart = Date()
            model.importFile(at: file)
            while model.importProgress != nil { await DebugAutomation.wait(0.05) }
            timings["import2000Ms"] = Date().timeIntervalSince(importStart) * 1000
            report["afterImportCounts"] = countsDictionary(try? store.counts())
            let fetchStart = Date()
            await waitForFetches(store, timeout: 600)
            timings["fetchAllImportedSeconds"] = Date().timeIntervalSince(fetchStart)
        }
        watchdog.stop()
        report["mainThreadLongestStallMs"] = Int(watchdog.longestStall * 1000)
        report["mainThreadStallsOver100ms"] = watchdog.stallsOver100ms
        report["afterFetchCounts"] = countsDictionary(try? store.counts())

        // 6. Search speed on the imported library.
        var searchTimes: [Double] = []
        for query in ["harbour", "ferry timetable", "soup", "routine"] {
            let begin = Date()
            _ = try? store.summaries(filter: LibraryFilter(scope: .all, text: query))
            searchTimes.append(Date().timeIntervalSince(begin) * 1000)
        }
        report["searchMs"] = searchTimes.map { Int($0) }
        let listStart = Date()
        _ = try? store.summaries(filter: LibraryFilter(scope: .all))
        timings["listAllMs"] = Date().timeIntervalSince(listStart) * 1000

        // 7. Offline: the server stops answering; the stored article still reads with its pictures.
        _ = try? await URLSession.shared.data(for: { var r = URLRequest(url: server.appendingPathComponent("offline")); r.httpMethod = "POST"; return r }())
        if let photo = (try? store.summaries(filter: LibraryFilter(scope: .all)))?.first(where: { $0.url.hasSuffix("/photo-article") }),
           let detail = try? store.detail(id: photo.id) {
            let renderer = ArticleRenderer(style: .init(typeface: .bitter, size: 18, theme: .paper, columnWidth: 680)) { source in
                detail.images[source].map { model.imageURL($0) }
            }
            let output = renderer.render(title: photo.title, facts: "", notice: nil, content: detail.content ?? .empty, highlights: detail.highlights)
            report["offlineRenderCharacters"] = output.text.length
            report["offlineImagesLoadable"] = output.pendingImages.filter { NSImage(contentsOf: $0.url) != nil }.count
            report["offlineHighlightsRendered"] = detail.highlights.count
        }
        report["timings"] = timings.mapValues { Int($0) }
        await post()
        NSApp.terminate(nil)
    }

    func countsDictionary(_ counts: LibraryCounts?) -> [String: Int] {
        guard let counts else { return [:] }
        return ["all": counts.all, "unread": counts.unread, "archive": counts.archive, "waiting": counts.waiting, "needsAttention": counts.needsAttention]
    }

    func waitForFetches(_ store: LibraryStore, timeout: Double) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? store.counts().waiting) == 0 { return }
            await DebugAutomation.wait(0.5)
        }
    }

    mutating func finish(error: String) {
        report["error"] = error
    }

    func post() async {
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return }
        await DebugAutomation.upload(data, name: "journey-report.json", to: server)
    }
}

/// Measures how long the main thread goes without running a 10 ms timer.
@MainActor
final class MainThreadWatchdog {
    private var timer: Timer?
    private var last = Date()
    private(set) var longestStall: TimeInterval = 0
    private(set) var stallsOver100ms = 0

    func start() {
        last = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let gap = Date().timeIntervalSince(self.last) - 0.01
                if gap > self.longestStall { self.longestStall = gap }
                if gap > 0.1 { self.stallsOver100ms += 1 }
                self.last = Date()
            }
        }
    }

    func stop() {
        timer?.invalidate()
    }
}

// MARK: - Snapshots

@MainActor
struct Snapshots {
    let server: URL

    func run() async {
        let model = AppModel.shared
        var found: NSWindow?
        for _ in 0..<40 {
            await DebugAutomation.wait(0.5)
            if found == nil { AppModel.shared.openMainWindow?() }
            found = NSApp.windows.first(where: { $0.isVisible && ($0.title == "Laterly" || $0.identifier?.rawValue.contains("main") == true) })
            if found != nil { break }
        }
        await DebugAutomation.wait(1.5)
        NSApp.activate()
        guard let window = found else {
            await DebugAutomation.upload(Data("no main window".utf8), name: "snapshot-error.txt", to: server)
            NSApp.terminate(nil)
            return
        }
        for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for size in [CGSize(width: 1280, height: 820), CGSize(width: 980, height: 600)] {
                window.setContentSize(size)
                model.place = .scope(.unread)
                model.layout = .roomy
                model.selection = model.items.first?.id
                await DebugAutomation.wait(1.5)
                await capture(window, "main-\(label)-\(Int(size.width))x\(Int(size.height))")
            }
            window.setContentSize(CGSize(width: 1280, height: 820))
            model.layout = .compact
            model.selection = model.items.dropFirst(1).first?.id
            await DebugAutomation.wait(1.2)
            await capture(window, "compact-\(label)")
            model.layout = .roomy
            for (name, place, index) in [("partial", Place.scope(.all), 5), ("video", .scope(.all), 6), ("link-only", .scope(.all), 8), ("failed", .scope(.needsAttention), 0), ("archive", .scope(.archive), 0)] {
                model.place = place
                await DebugAutomation.wait(0.6)
                let items = model.items
                model.selection = index < items.count ? items[index].id : items.first?.id
                await DebugAutomation.wait(1.2)
                await capture(window, "state-\(name)-\(label)")
            }
            model.place = .highlights
            await DebugAutomation.wait(1.2)
            await capture(window, "highlights-\(label)")
            model.place = .scope(.starred)
            model.searchText = "zeppelin"
            await DebugAutomation.wait(1)
            await capture(window, "empty-search-\(label)")
            model.searchText = ""
            model.place = .scope(.unread)
            model.selection = model.items.first?.id
            await DebugAutomation.wait(1)
            model.readerTheme = .manila
            await DebugAutomation.wait(1)
            await capture(window, "reader-manila-\(label)")
            model.readerTheme = .automatic
            // Sheets
            model.showingImport = true
            await DebugAutomation.wait(1.2)
            if let sheet = window.attachedSheet { await capture(sheet, "sheet-import-\(label)") }
            model.showingImport = false
            await DebugAutomation.wait(0.6)
            model.editingTagsFor = model.items.first?.id
            await DebugAutomation.wait(1.2)
            if let sheet = window.attachedSheet { await capture(sheet, "sheet-tags-\(label)") }
            model.editingTagsFor = nil
            await DebugAutomation.wait(0.6)
            // Quick add panel, rendered on its own.
            await render(QuickAddView(close: {}).environment(model), name: "menubar-quickadd-\(label)", appearance: appearance)
            await render(ReaderSettingsPanel().environment(model), name: "reader-settings-\(label)", appearance: appearance)
            // Settings, every section, rendered on their own.
            await render(SettingsView().environment(model), name: "settings-\(label)", appearance: appearance)
            await render(SettingsView(section: .saving).environment(model), name: "settings-saving-\(label)", appearance: appearance)
            await render(SettingsView(section: .library).environment(model), name: "settings-library-\(label)", appearance: appearance)
        }
        NSApp.appearance = nil
        // Onboarding pages (the kit renders light and dark itself).
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LaterlyOnboarding-\(UUID().uuidString)")
        if let files = try? MaclovingOnboarding.writeSnapshots(style: Onboarding.style, to: folder, pages: Onboarding.pages) {
            for file in files {
                if let data = try? Data(contentsOf: file) { await DebugAutomation.upload(data, name: "onboarding-" + file.lastPathComponent, to: server) }
            }
        }
        await DebugAutomation.upload(Data("done".utf8), name: "snapshots-done.txt", to: server)
        NSApp.terminate(nil)
    }

    func capture(_ window: NSWindow, _ name: String) async {
        guard let view = window.contentView?.superview else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            await DebugAutomation.upload(data, name: name + ".png", to: server)
        }
    }

    func render<Content: View>(_ content: Content, name: String, appearance: NSAppearance.Name) async {
        let hosting = NSHostingView(rootView: content.environment(\.textScale, 1))
        hosting.appearance = NSAppearance(named: appearance)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: appearance)
        window.alphaValue = 0.01
        window.orderFront(nil)
        await DebugAutomation.wait(0.8)
        hosting.layoutSubtreeIfNeeded()
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) { await DebugAutomation.upload(data, name: name + ".png", to: server) }
        }
        window.orderOut(nil)
    }
}
#endif
