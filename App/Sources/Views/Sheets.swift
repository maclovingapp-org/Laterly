import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI
import UniformTypeIdentifiers

/// A sheet's layout: title, body, buttons on the right, on the canvas.
struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    var width: CGFloat = 460
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(title).lfont(.display).accessibilityAddTraits(.isHeader)
            content
            HStack(spacing: Space.s) {
                Spacer()
                buttons
            }
            .buttonStyle(.pill)
        }
        .padding(Space.xl + 4)
        .frame(width: width)
        .canvasSurface()
        .presentationBackground(ColorRole.canvas)
    }
}

// MARK: Save a link

struct SaveLinkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var tags = ""
    @State private var problem: String?

    var body: some View {
        SheetFrame(title: "Save a Link") {
            VStack(alignment: .leading, spacing: Space.m) {
                Labelled(label: "Address") {
                TextField("Address", text: $address, prompt: Text("https://"))
                    .onSubmit(save)
                    .paperField()
                    .accessibilityLabel("Web address")
                }
                Labelled(label: "Tags") {
                TextField("Tags", text: $tags, prompt: Text("Separated by commas (optional)"))
                    .onSubmit(save)
                    .paperField()
                    .accessibilityLabel("Tags")
                }
                if let problem {
                    Text(problem).lfont(.caption).foregroundStyle(ColorRole.danger)
                } else {
                    HelpText(text: "Laterly saves it at once and fetches a clean copy in the background.")
                }
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") { save() }.buttonStyle(.mainPill).keyboardShortcut(.defaultAction)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            if let clip = NSPasteboard.general.string(forType: .string), LinkCleaner.parse(clip) != nil { address = clip }
        }
    }

    private func save() {
        guard let url = LinkCleaner.parse(address) else {
            problem = "That isn't a web address. It should look like example.com/page."
            return
        }
        let tagList = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let outcome = model.save(url, tags: tagList, source: .window) {
            model.selection = outcome.id
            dismiss()
        }
    }
}

// MARK: Tags

struct TagEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let linkId: Int64
    @State private var tags: [String] = []
    @State private var entry = ""

    var body: some View {
        SheetFrame(title: "Tags", width: 440) {
            VStack(alignment: .leading, spacing: Space.m) {
                if let summary = model.summary(linkId) {
                    Text(summary.title).lfont(.body).foregroundStyle(.secondary).lineLimit(2)
                }
                FlowRow(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 5) {
                            TagSwatch(color: color(for: tag), size: 9)
                            Text(tag).lfont(.body).foregroundStyle(.primary)
                            Button { tags.removeAll { $0 == tag } } label: { GlyphView(.close, size: 9, weight: .semibold).foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                                .help("Remove \(tag)")
                                .accessibilityLabel("Remove \(tag)")
                        }
                        .padding(.horizontal, Space.s + 2)
                        .frame(height: 28)
                        .background(PaperBackground(radius: 8))
                    }
                }
                TextField("New tag", text: $entry, prompt: Text(tags.isEmpty ? "Add a tag" : "Add another tag"))
                    .onSubmit(add)
                    .paperField()
                    .accessibilityLabel("New tag")
                let suggestions = model.tags.map(\.tag.name).filter { name in
                    !tags.contains { $0.caseInsensitiveCompare(name) == .orderedSame } && (entry.isEmpty || name.localizedCaseInsensitiveContains(entry))
                }.prefix(8)
                if !suggestions.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(Array(suggestions), id: \.self) { name in
                            Button { tags.append(name); entry = "" } label: {
                                HStack(spacing: 4) {
                                    GlyphView(.plus, size: 9, weight: .semibold)
                                    TagSwatch(color: color(for: name), size: 9)
                                    Text(name)
                                }
                            }
                            .buttonStyle(.pill)
                            .accessibilityLabel("Add tag \(name)")
                        }
                    }
                }
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Done") {
                add()
                model.setTags(tags, for: linkId)
                dismiss()
            }
            .buttonStyle(.mainPill)
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { tags = model.summary(linkId)?.tags.map(\.name) ?? [] }
    }

    private func color(for name: String) -> TagColor {
        model.tags.first { $0.tag.name.caseInsensitiveCompare(name) == .orderedSame }?.tag.color ?? .next(after: model.tags.count)
    }

    private func add() {
        for part in entry.split(separator: ",") {
            let name = part.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !tags.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { tags.append(name) }
        }
        entry = ""
    }
}

/// Lays children out in rows that wrap.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: subviews.isEmpty ? 0 : y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: Import

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "Import Links", width: 500) {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Bring your saved links from another app. Links already in Laterly are merged, not doubled, and every page is fetched in the background.")
                    .lfont(.body).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: Space.s) {
                    source("Pocket", "The export Pocket sent you: the ZIP, its CSV files, or the older HTML file.")
                    source("Instapaper", "Settings \u{203A} Export \u{203A} CSV. Folders become tags; Archive and Starred are kept.")
                    source("Raindrop", "Settings \u{203A} Backups \u{203A} CSV or HTML.")
                    source("Browser bookmarks", "An HTML bookmarks file from Safari, Chrome, Firefox, Arc or Edge. Folders become tags.")
                    source("A list of links", "Any text file with web addresses in it.")
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PaperBackground(spread: 0.8))
                if let progress = model.importProgress {
                    HStack(spacing: Space.s) {
                        ProgressView().controlSize(.small)
                        Text(progress).lfont(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Choose File\u{2026}") { choose() }.buttonStyle(.mainPill).keyboardShortcut(.defaultAction)
        }
    }

    private func source(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).lfont(.headline)
            HelpText(text: detail)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.commaSeparatedText, .html, .zip, .plainText, .text, .data]
        panel.message = "Choose an export file from Pocket, Instapaper, Raindrop or a browser."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importFile(at: url)
        dismiss()
    }
}

// MARK: Export

struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat = .html
    @State private var onlyThisList = false
    @State private var running = false

    var body: some View {
        SheetFrame(title: "Export", width: 500) {
            VStack(alignment: .leading, spacing: Space.m) {
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(format.detail).lfont(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Only the links in the current list", isOn: $onlyThisList)
                    .toggleStyle(.checkbox)
                    .disabled(model.place == .highlights)
                if running {
                    HStack(spacing: Space.s) {
                        ProgressView().controlSize(.small)
                        Text("Exporting\u{2026}").lfont(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Export\u{2026}") { export() }.buttonStyle(.mainPill).keyboardShortcut(.defaultAction).disabled(running)
        }
    }

    private func export() {
        guard let store = model.store else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = format.defaultName
        panel.canCreateDirectories = true
        if let type = format.contentType { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let filter = onlyThisList ? (model.currentFilter ?? LibraryFilter(scope: .all)) : LibraryFilter(scope: .all)
        let format = format
        let images = model.paths.images
        running = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Exporter.export(store: store, filter: filter, format: format, to: destination, imagesRoot: images) }
            }.value
            running = false
            switch result {
            case let .success(count):
                model.post("Exported \(count) links.", kind: .success)
                NSWorkspace.shared.activateFileViewerSelecting([destination])
                dismiss()
            case let .failure(error):
                model.post("The export didn't finish: \(error.localizedDescription)", kind: .problem)
            }
        }
    }
}

enum ExportFormat: String, CaseIterable, Hashable, Sendable {
    case html, markdown, csv, bookmarks

    var title: String {
        switch self {
        case .html: "HTML"
        case .markdown: "Markdown"
        case .csv: "CSV"
        case .bookmarks: "Bookmarks"
        }
    }

    var detail: String {
        switch self {
        case .html: "A folder with a clean page for every article, its images, and an index that opens in any browser."
        case .markdown: "A folder with a Markdown file for every article (title, link, tags and highlights at the top) and its images."
        case .csv: "One spreadsheet row per link: address, title, site, author, dates, tags, status and reading time."
        case .bookmarks: "A bookmarks file that browsers and read-later apps can import, with tags."
        }
    }

    var defaultName: String {
        let date = Date().formatted(.iso8601.year().month().day())
        switch self {
        case .html: return "Laterly Export \(date)"
        case .markdown: return "Laterly Markdown \(date)"
        case .csv: return "Laterly \(date).csv"
        case .bookmarks: return "Laterly Bookmarks \(date).html"
        }
    }

    var contentType: UTType? {
        switch self {
        case .csv: .commaSeparatedText
        case .bookmarks: .html
        default: nil
        }
    }
}

/// Writes exports. Runs off the main thread.
enum Exporter {
    static func export(store: LibraryStore, filter: LibraryFilter, format: ExportFormat, to destination: URL, imagesRoot: URL) throws -> Int {
        let fm = FileManager.default
        switch format {
        case .csv:
            let items = try store.exportItems(filter: filter, includeContent: false)
            try ExportWriters.csv(items).write(to: destination, atomically: true, encoding: .utf8)
            return items.count
        case .bookmarks:
            let items = try store.exportItems(filter: filter, includeContent: false)
            try ExportWriters.bookmarksHTML(items).write(to: destination, atomically: true, encoding: .utf8)
            return items.count
        case .html, .markdown:
            let items = try store.exportItems(filter: filter, includeContent: true)
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            let articles = format == .html ? destination.appendingPathComponent("articles", isDirectory: true) : destination
            try fm.createDirectory(at: articles, withIntermediateDirectories: true)
            var index: [ExportItem] = []
            for item in items {
                let name = ExportWriters.fileName(for: item)
                let files = try store.imageFiles(for: item.id)
                var copied: [String: String] = [:]
                if !files.isEmpty {
                    let folder = articles.appendingPathComponent("images/\(item.id)", isDirectory: true)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    for (source, file) in files {
                        let from = imagesRoot.appendingPathComponent(file)
                        let to = folder.appendingPathComponent((file as NSString).lastPathComponent)
                        if fm.fileExists(atPath: from.path) {
                            try? fm.removeItem(at: to)
                            try fm.copyItem(at: from, to: to)
                            copied[source] = "images/\(item.id)/" + (file as NSString).lastPathComponent
                        }
                    }
                }
                let ext = format == .html ? "html" : "md"
                let text = format == .html ? ExportWriters.articleHTML(item) { copied[$0] } : ExportWriters.markdown(item) { copied[$0] }
                try text.write(to: articles.appendingPathComponent("\(name).\(ext)"), atomically: true, encoding: .utf8)
                var local = item
                if format == .html {
                    local.url = "articles/" + (("\(name).html").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)
                }
                index.append(local)
            }
            if format == .html {
                try ExportWriters.bookmarksHTML(index, title: "Laterly Export").write(to: destination.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            }
            return items.count
        }
    }
}
