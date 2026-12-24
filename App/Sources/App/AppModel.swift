import AppKit
import LaterlyCore
import LaterlyFetch
import LaterlyServices
import LaterlyStore
import Observation
import os
import SwiftUI

let log = Logger(subsystem: "com.macloving.laterly", category: "app")

/// Where Laterly keeps things. Everything lives in the app's own container.
struct LibraryPaths: Sendable {
    let root: URL
    var database: URL { root.appendingPathComponent("Library.sqlite") }
    var images: URL { root.appendingPathComponent("Images", isDirectory: true) }
    var documents: URL { root.appendingPathComponent("Documents", isDirectory: true) }
    let queue: URL

    static func standard() -> LibraryPaths {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = support.appendingPathComponent("Laterly", isDirectory: true)
        let group = (Bundle.main.object(forInfoDictionaryKey: "LaterlyAppGroup") as? String) ?? "group.com.macloving.laterly"
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        return LibraryPaths(root: root, queue: (shared ?? root).appendingPathComponent("Queue", isDirectory: true))
    }

    static func temporary(_ name: String) -> LibraryPaths {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        return LibraryPaths(root: root, queue: root.appendingPathComponent("Queue", isDirectory: true))
    }
}

/// Where the list is looking.
enum Place: Hashable {
    case scope(LibraryFilter.Scope)
    case tag(String)
    case saved(Int64)
    case highlights
}

enum CardLayout: String, CaseIterable, Identifiable {
    case compact, roomy
    var id: String { rawValue }
    var title: String { self == .compact ? "Compact" : "Roomy" }
}

struct Notice: Identifiable, Equatable {
    enum Kind { case info, success, problem }
    let id = UUID()
    var kind: Kind
    var text: String
    var action: String?
}

enum LibraryProblem: Equatable {
    case newerFormat
    case damaged(movedTo: String)
    case unavailable(String)

    var message: String {
        switch self {
        case .newerFormat: "This library was saved by a newer version of Laterly. Laterly leaves it untouched. Update Laterly to open it."
        case let .damaged(name): "Laterly's library file was damaged, so it was set aside as \u{201C}\(name)\u{201D} and a new library was started. Nothing was deleted."
        case let .unavailable(reason): "Laterly couldn't open its library: \(reason)"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // MARK: Infrastructure

    private(set) var paths: LibraryPaths
    @ObservationIgnored private(set) var store: LibraryStore?
    @ObservationIgnored private(set) var queue: FetchQueue?
    @ObservationIgnored private(set) var images: ImageStore?
    @ObservationIgnored private var observation: LibraryObservation?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored var undoManager: UndoManager?
    /// SwiftUI's action that reopens the main window (captured by the menu commands).
    @ObservationIgnored var openMainWindow: (() -> Void)?
    var libraryProblem: LibraryProblem?
    private(set) var isFixtureLibrary = false

    // MARK: Navigation and list

    var place: Place = .scope(.unread) {
        didSet {
            guard place != oldValue else { return }
            reloadList()
        }
    }
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            reloadList(debounce: true)
        }
    }
    var sort: ListSort = ListSort(rawValue: UserDefaults.standard.string(forKey: "sort") ?? "") ?? .dateSaved {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "sort"); reloadList() }
    }
    var ascending = UserDefaults.standard.bool(forKey: "sortAscending") {
        didSet { UserDefaults.standard.set(ascending, forKey: "sortAscending"); reloadList() }
    }
    var layout: CardLayout = CardLayout(rawValue: UserDefaults.standard.string(forKey: "layout") ?? "") ?? .roomy {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "layout") }
    }
    var drawerVisible = true
    var focusSearchToken = 0
    var focusListToken = 0

    private(set) var items: [LinkSummary] = []
    private(set) var hasLoadedList = false
    private(set) var counts = LibraryCounts()
    private(set) var tags: [TagInfo] = []
    private(set) var savedSearches: [SavedSearch] = []
    private(set) var queueStatus = FetchQueue.Status(active: 0, waiting: 0, isOnline: true, isPaused: false)

    // MARK: Selection and reader

    var selection: Int64? {
        didSet {
            guard selection != oldValue else { return }
            loadDetail()
        }
    }
    private(set) var detail: LinkDetail?
    /// Set to scroll the reader to a highlight once it loads.
    var pendingHighlightFocus: Int64?
    /// The reader's current text selection, in the article's canonical text (nil when nothing is selected).
    var readerSelection: NSRange?
    @ObservationIgnored var readerCanonicalText = ""
    var lastHighlightColor = HighlightColor(rawValue: UserDefaults.standard.string(forKey: "lastHighlightColor") ?? "") ?? .yellow {
        didSet { UserDefaults.standard.set(lastHighlightColor.rawValue, forKey: "lastHighlightColor") }
    }
    /// Opens the note editor for a highlight in the reader.
    var editingNoteFor: Int64?

    // Reader preferences
    var readerTypeface = ReaderTypeface(rawValue: UserDefaults.standard.string(forKey: "readerTypeface") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(readerTypeface.rawValue, forKey: "readerTypeface") }
    }
    var readerSize: Double = UserDefaults.standard.object(forKey: "readerSize") as? Double ?? 18 {
        didSet { UserDefaults.standard.set(readerSize, forKey: "readerSize") }
    }
    var readerWidth = ReaderWidth(rawValue: UserDefaults.standard.string(forKey: "readerWidth") ?? "") ?? .medium {
        didSet { UserDefaults.standard.set(readerWidth.rawValue, forKey: "readerWidth") }
    }
    var readerTheme = ReaderTheme(rawValue: UserDefaults.standard.string(forKey: "readerTheme") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(readerTheme.rawValue, forKey: "readerTheme") }
    }
    var textScale: Double = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(textScale, forKey: "textScale") }
    }
    var imageCacheLimitMB: Int = UserDefaults.standard.object(forKey: "imageCacheLimitMB") as? Int ?? 2048 {
        didSet {
            UserDefaults.standard.set(imageCacheLimitMB, forKey: "imageCacheLimitMB")
            let bytes = imageCacheLimitMB * 1024 * 1024
            if let queue { Task { await queue.setImageCacheLimit(bytes) } }
        }
    }

    // MARK: Sheets and notices

    var showingImport = false
    var showingExport = false
    var showingSaveLink = false
    var editingTagsFor: Int64?
    var notice: Notice?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    var importProgress: String?

    private init() {
        #if DEBUG
        // The offscreen snapshot tests (SnapshotTests) never touch the real library or the App Group.
        if ProcessInfo.processInfo.environment["LATERLY_OFFSCREEN"] != nil {
            paths = .temporary("LaterlyOffscreen-\(ProcessInfo.processInfo.processIdentifier)")
            return
        }
        #endif
        paths = .standard()
    }

    // MARK: Start

    func start() {
        #if DEBUG
        if CommandLine.arguments.contains("--fixtures") {
            startFixtureLibrary()
            return
        }
        if CommandLine.arguments.contains("--journey") {
            // Journeys run in a throwaway library.
            let journeyPaths = LibraryPaths.temporary("LaterlyJourney-\(ProcessInfo.processInfo.processIdentifier)")
            try? FileManager.default.removeItem(at: journeyPaths.root)
            isFixtureLibrary = true
            open(paths: journeyPaths)
            queue?.startDetached()
            return
        }
        #endif
        open(paths: paths)
        queue?.startDetached()
    }

    private func open(paths: LibraryPaths) {
        self.paths = paths
        do {
            store = try LibraryStore(url: paths.database)
        } catch LibraryStore.StoreError.newerFormat {
            libraryProblem = .newerFormat
            return
        } catch LibraryStore.StoreError.damaged {
            let fm = FileManager.default
            let day = Date().formatted(.iso8601.year().month().day())
            var name = "Library (damaged \(day)).sqlite"
            // A second one on the same day must not be blocked by the first.
            var number = 2
            while fm.fileExists(atPath: paths.root.appendingPathComponent(name).path) {
                name = "Library (damaged \(day) \(number)).sqlite"
                number += 1
            }
            for suffix in ["", "-wal", "-shm"] {
                let source = URL(fileURLWithPath: paths.database.path + suffix)
                if fm.fileExists(atPath: source.path) {
                    try? fm.moveItem(at: source, to: paths.root.appendingPathComponent(name + suffix))
                }
            }
            libraryProblem = .damaged(movedTo: name)
            store = try? LibraryStore(url: paths.database)
        } catch {
            libraryProblem = .unavailable(error.localizedDescription)
            return
        }
        guard let store else { return }
        let images = ImageStore(root: paths.images)
        self.images = images
        let queue = FetchQueue(store: store, images: images, documentsFolder: paths.documents,
                               imageCacheLimit: imageCacheLimitMB * 1024 * 1024)
        self.queue = queue
        Task {
            await queue.setStatusHandler { status in
                Task { @MainActor in AppModel.shared.queueStatus = status }
            }
        }
        observation = store.observeChanges { [weak self] in
            Task { @MainActor in self?.libraryChanged() }
        }
        reloadAll()
    }

    #if DEBUG
    func startFixtureLibrary() {
        let fixturePaths = LibraryPaths.temporary("LaterlyFixtures-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(at: fixturePaths.root)
        isFixtureLibrary = true
        open(paths: fixturePaths)
        if let store, let images {
            FixtureLibrary.populate(store: store, images: images, paths: fixturePaths)
        }
        reloadAll()
    }
    #endif

    func shutDown() {
        if let store {
            // Deleted links leave for good when Laterly quits (until then Undo brings them back).
            if let files = try? store.purgeDeleted() {
                for file in files.images + files.leadImages { images?.remove(file: file) }
                for file in files.documents { try? FileManager.default.removeItem(at: paths.documents.appendingPathComponent(file)) }
            }
        }
        if let queue { Task { await queue.stop() } }
    }

    // MARK: Loading

    private var debounceTask: Task<Void, Never>?

    private func libraryChanged() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.reloadAll()
        }
    }

    func reloadAll() {
        reloadList()
        reloadSidebar()
        if selection != nil { loadDetail(keepCurrent: true) }
    }

    var currentFilter: LibraryFilter? {
        var filter: LibraryFilter
        switch place {
        case let .scope(scope): filter = LibraryFilter(scope: scope)
        case let .tag(name): filter = LibraryFilter(scope: .all, tag: name)
        case let .saved(id):
            guard let saved = savedSearches.first(where: { $0.id == id }) else { return nil }
            filter = saved.filter
        case .highlights: return nil
        }
        let typed = searchText.trimmingCharacters(in: .whitespaces)
        filter.text = [filter.text, typed].filter { !$0.isEmpty }.joined(separator: " ")
        return filter
    }

    func reloadList(debounce: Bool = false) {
        guard let store, let filter = currentFilter else {
            items = []
            return
        }
        generation += 1
        let current = generation
        let sort = sort
        let ascending = ascending
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            if debounce { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try? store.summaries(filter: filter, sort: sort, ascending: ascending)
            }.value
            guard let self, current == self.generation, let result else { return }
            self.items = result
            self.hasLoadedList = true
        }
    }

    private func reloadSidebar() {
        guard let store else { return }
        Task { [weak self] in
            let (counts, tags, saved) = await Task.detached(priority: .userInitiated) {
                ((try? store.counts()) ?? LibraryCounts(), (try? store.tags()) ?? [], (try? store.savedSearches()) ?? [])
            }.value
            guard let self else { return }
            self.counts = counts
            self.tags = tags
            self.savedSearches = saved
        }
    }

    private func loadDetail(keepCurrent: Bool = false) {
        detailTask?.cancel()
        guard let store, let id = selection else {
            detail = nil
            return
        }
        if !keepCurrent, detail?.summary.id != id { detail = nil }
        detailTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { try? store.detail(id: id) }.value
            guard let self, !Task.isCancelled, self.selection == id else { return }
            self.detail = loaded
            if let loaded, !loaded.summary.isRead, loaded.summary.state == .ready {
                try? store.setRead([id], true)
            }
            if loaded != nil { Task.detached { try? store.touchImages(linkId: id) } }
        }
    }

    // MARK: Notices

    func post(_ text: String, kind: Notice.Kind = .info) {
        let notice = Notice(kind: kind, text: text)
        self.notice = notice
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(kind == .problem ? 6 : 3))
            guard !Task.isCancelled, self?.notice?.id == notice.id else { return }
            self?.notice = nil
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: Saving

    /// Saves a link. Returns at once; the fetch queue does the rest.
    @discardableResult
    func save(_ url: URL, title: String? = nil, tags: [String] = [], source: SaveSource, announce: Bool = true) -> SaveOutcome? {
        guard let store else {
            post("Laterly's library isn't open, so the link wasn't saved.", kind: .problem)
            return nil
        }
        guard let cleaned = LinkCleaner.clean(url) else {
            post("Only web addresses (http and https) can be saved.", kind: .problem)
            return nil
        }
        do {
            let outcome = try store.save(url: cleaned, title: title, tags: tags, source: source)
            if announce {
                post(outcome.isNew ? "Saved \(LinkCleaner.displayHost(cleaned))" : "Already saved. It's back in Unread.", kind: .success)
            }
            if let queue { Task { await queue.kick() } }
            return outcome
        } catch {
            post("The link couldn't be saved: \(error.localizedDescription)", kind: .problem)
            return nil
        }
    }

    /// Saves every link in a piece of text (a paste, a drop). Returns how many were saved.
    @discardableResult
    func saveLinks(in text: String, source: SaveSource) -> Int {
        var urls = LinkCleaner.links(in: text)
        if urls.isEmpty, let single = LinkCleaner.parse(text) { urls = [single] }
        guard !urls.isEmpty else {
            post("There's no web address to save there.", kind: .problem)
            return 0
        }
        if urls.count == 1 {
            let outcome = save(urls[0], source: source)
            if let outcome { selectAfterSave(outcome.id) }
            return outcome == nil ? 0 : 1
        }
        var saved = 0
        for url in urls where save(url, source: source, announce: false) != nil { saved += 1 }
        post("Saved \(saved) links", kind: .success)
        return saved
    }

    private func selectAfterSave(_ id: Int64) {
        if case .scope(.unread) = place {} else if case .scope(.all) = place {} else { place = .scope(.unread) }
        selection = id
    }

    /// Drains the Share extension's queue.
    func drainShareQueue() {
        // Without an open library the links wait in the queue; they're saved once it opens.
        guard store != nil else { return }
        let queue = SaveQueue(directory: paths.queue)
        let pending = queue.pending()
        guard !pending.isEmpty else { return }
        var saved = 0
        for (file, item) in pending {
            if let url = URL(string: item.url), let link = LinkCleaner.clean(url) {
                // A link that couldn't be stored (a full disk, say) stays in the queue for the next try.
                guard save(link, title: item.title, tags: item.tags, source: item.source, announce: false) != nil else { continue }
                saved += 1
            }
            queue.remove(file)
        }
        if saved > 0 { post(saved == 1 ? "Saved from the Share menu" : "Saved \(saved) links from the Share menu", kind: .success) }
    }

    // MARK: Editing

    private func perform(_ name: String, _ change: @escaping (LibraryStore) throws -> Void, undo: ((LibraryStore) throws -> Void)? = nil) {
        guard let store else { return }
        do {
            try change(store)
            if let undo {
                undoManager?.registerUndo(withTarget: self) { model in
                    model.perform(name, undo, undo: change)
                }
                undoManager?.setActionName(name)
            }
        } catch {
            post("\(name) didn't work: \(error.localizedDescription)", kind: .problem)
        }
    }

    func summary(_ id: Int64) -> LinkSummary? {
        items.first { $0.id == id } ?? (detail?.summary.id == id ? detail?.summary : nil)
    }

    func toggleStar(_ id: Int64) {
        let starred = !(summary(id)?.isStarred ?? false)
        perform(starred ? "Star" : "Unstar", { try $0.setStarred([id], starred) }, undo: { try $0.setStarred([id], !starred) })
    }

    func toggleArchive(_ id: Int64) {
        let archive = !(summary(id)?.isArchived ?? false)
        moveSelectionIfLeaving(id, leaving: archive ? place == .scope(.unread) : place == .scope(.archive))
        perform(archive ? "Archive" : "Move to Unread", { try $0.setArchived([id], archive) }, undo: { try $0.setArchived([id], !archive) })
        post(archive ? "Archived" : "Moved to Unread")
    }

    func toggleRead(_ id: Int64) {
        let read = !(summary(id)?.isRead ?? false)
        perform(read ? "Mark as Opened" : "Mark as New", { try $0.setRead([id], read) }, undo: { try $0.setRead([id], !read) })
    }

    func delete(_ id: Int64) {
        moveSelectionIfLeaving(id, leaving: true)
        perform("Delete", { try $0.setDeleted([id], true) }, undo: { try $0.setDeleted([id], false) })
        post("Deleted. Edit › Undo brings it back.")
    }

    /// When the selected card leaves the list, select its neighbour.
    private func moveSelectionIfLeaving(_ id: Int64, leaving: Bool) {
        guard leaving, selection == id, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let neighbour = index + 1 < items.count ? items[index + 1].id : (index > 0 ? items[index - 1].id : nil)
        selection = neighbour
    }

    func setTags(_ names: [String], for id: Int64) {
        let previous = summary(id)?.tags.map(\.name) ?? []
        perform("Edit Tags", { try $0.setTags(names, for: id) }, undo: { try $0.setTags(previous, for: id) })
    }

    func rename(_ id: Int64, to title: String) {
        let previous = summary(id)?.title ?? ""
        perform("Rename", { try $0.setTitle(id, title) }, undo: { try $0.setTitle(id, previous) })
    }

    func refetch(_ id: Int64) {
        guard let queue else { return }
        Task { await queue.refetch(id) }
        post("Fetching again")
    }

    func retryAllFailed() {
        guard let store else { return }
        let ids = items.filter { $0.state == .failed || $0.state == .gone }.map(\.id)
        try? store.retry(ids)
        if let queue { Task { await queue.kick() } }
        post("Trying \(ids.count) links again")
    }

    func openOriginal(_ id: Int64) {
        guard let summary = summary(id), let url = URL(string: summary.url) else { return }
        NSWorkspace.shared.open(url)
    }

    func copyLink(_ id: Int64) {
        guard let summary = summary(id) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary.url, forType: .string)
        post("Link copied")
    }

    func setProgress(_ id: Int64, _ progress: Double) {
        guard let store else { return }
        Task.detached { try? store.setProgress(id, progress) }
    }

    // MARK: Tags and saved searches

    func renameTag(_ tag: TagRef, to name: String) {
        let old = tag.name
        perform("Rename Tag", { try $0.renameTag(tag.id, to: name) }, undo: nil)
        if place == .tag(old) { place = .tag(name) }
    }

    func setTagColor(_ tag: TagRef, _ color: TagColor) {
        let old = tag.color
        perform("Tag Colour", { try $0.setTagColor(tag.id, color) }, undo: { try $0.setTagColor(tag.id, old) })
    }

    func deleteTag(_ tag: TagRef) {
        perform("Delete Tag", { try $0.deleteTag(tag.id) }, undo: nil)
        if place == .tag(tag.name) { place = .scope(.unread) }
        post("Deleted the tag \u{201C}\(tag.name)\u{201D}. The links keep their other tags.")
    }

    func saveCurrentSearch(named name: String) {
        guard let store, let filter = currentFilter else { return }
        if let id = try? store.addSavedSearch(name: name, filter: filter) {
            searchText = ""
            place = .saved(id)
        }
    }

    func renameSavedSearch(_ search: SavedSearch, to name: String) {
        perform("Rename Search", { try $0.renameSavedSearch(search.id, to: name) }, undo: nil)
    }

    func deleteSavedSearch(_ search: SavedSearch) {
        perform("Delete Search", { try $0.deleteSavedSearch(search.id) }, undo: nil)
        if place == .saved(search.id) { place = .scope(.unread) }
    }

    // MARK: Highlights

    @discardableResult
    func addHighlight(range: NSRange, in text: String, color: HighlightColor, note: String? = nil) -> Highlight? {
        guard let store, let id = detail?.summary.id, let anchor = HighlightAnchor.make(range: range, in: text) else { return nil }
        do {
            let highlight = try store.addHighlight(linkId: id, anchor: anchor, color: color, note: note)
            undoManager?.registerUndo(withTarget: self) { model in model.deleteHighlight(highlight, registerUndo: false) }
            undoManager?.setActionName("Highlight")
            return highlight
        } catch {
            post("The highlight couldn't be saved.", kind: .problem)
            return nil
        }
    }

    /// Highlights the reader's selection (Link › Highlight Selection, the floating bar).
    func highlightSelection(color: HighlightColor? = nil, withNote: Bool = false) {
        guard let range = readerSelection else { return }
        let color = color ?? lastHighlightColor
        lastHighlightColor = color
        if let highlight = addHighlight(range: range, in: readerCanonicalText, color: color) {
            readerSelection = nil
            if withNote { editingNoteFor = highlight.id }
        }
    }

    func deleteHighlight(_ highlight: Highlight, registerUndo: Bool = true) {
        perform("Remove Highlight", { try $0.deleteHighlight(highlight.id) }, undo: registerUndo ? { try $0.restoreHighlight(highlight) } : nil)
    }

    func setHighlightColor(_ highlight: Highlight, _ color: HighlightColor) {
        let old = highlight.color
        perform("Highlight Colour", { try $0.updateHighlight(highlight.id, color: color) }, undo: { try $0.updateHighlight(highlight.id, color: old) })
    }

    func setHighlightNote(_ highlight: Highlight, _ note: String?) {
        let old = highlight.note
        perform("Note", { try $0.updateHighlight(highlight.id, note: .some(note)) }, undo: { try $0.updateHighlight(highlight.id, note: .some(old)) })
    }

    func show(highlight: HighlightEntry) {
        place = .scope(.all)
        searchText = ""
        pendingHighlightFocus = highlight.highlight.id
        selection = highlight.highlight.linkId
    }

    // MARK: Files

    func imageURL(_ file: String) -> URL { paths.images.appendingPathComponent(file) }
    func documentURL(_ file: String) -> URL { paths.documents.appendingPathComponent(file) }

    /// Imports an export file from another service. Parsing runs off the main thread; links are added in
    /// batches and fetched in the background.
    func importFile(at url: URL) {
        guard let store else { return }
        importProgress = "Reading \(url.lastPathComponent)\u{2026}"
        Task { [weak self] in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let outcome: Result<(ImportFormat, ImportSummary), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let result = try Importer.read(fileAt: url)
                    let summary = try store.importLinks(result.links, skipped: result.skipped)
                    return .success((result.format, summary))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            self.importProgress = nil
            switch outcome {
            case let .success((format, summary)):
                var text = "Imported \(summary.added) links from \(format.title)"
                if summary.merged > 0 { text += ", merged \(summary.merged) already saved" }
                if summary.skipped > 0 { text += ", skipped \(summary.skipped) without a web address" }
                self.post(text + ".", kind: .success)
                if let queue = self.queue { await queue.kick() }
            case let .failure(error):
                self.post((error as? LocalizedError)?.errorDescription ?? "The file couldn't be imported.", kind: .problem)
            }
        }
    }
}

extension FetchQueue {
    /// Starts the queue from the main actor without waiting.
    nonisolated func startDetached() {
        Task { await self.start() }
    }
}
