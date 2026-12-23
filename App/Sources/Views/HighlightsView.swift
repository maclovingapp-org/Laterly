import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI
import UniformTypeIdentifiers

/// Every highlight in one place, grouped by article, searchable, exportable.
struct HighlightsView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [HighlightEntry] = []
    @State private var query = ""
    @State private var color: HighlightColor?
    @State private var loaded = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                BarGroup {
                    Menu {
                        Button("Markdown\u{2026}") { export(.markdown) }
                        Button("CSV\u{2026}") { export(.csv) }
                    } label: {
                        BarMenuLabel(glyph: .exportTray, text: "Export")
                    }
                    .barMenuStyle()
                    .disabled(entries.isEmpty)
                    .help(entries.isEmpty ? "There are no highlights to export yet." : "Export highlights")
                    .accessibilityLabel("Export highlights")
                }
                Grip()
                Spacer(minLength: 0)
                BarSearchField(text: $query, prompt: "Search highlights", focus: $searchFocused)
                    .accessibilityLabel("Search highlights and notes")
                    .help("Search highlights and notes (\u{2318}F)")
                Spacer(minLength: 0)
                colourFilter
            }
            FolderHeader(kicker: entries.count == 1 ? "1 highlight" : "\(entries.count.formatted()) highlights", title: "Highlights")
                .frame(width: Metrics.listWidth - Metrics.listInset * 2)
                .padding(.horizontal, Metrics.listInset)
                .padding(.vertical, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            if entries.isEmpty && loaded {
                VStack(spacing: Space.s) {
                    GlyphView(.highlighter, size: 28).foregroundStyle(.secondary).padding(.bottom, Space.xs)
                    Text(query.isEmpty && color == nil ? "No highlights yet" : "No highlights match").lfont(.display)
                    Text(query.isEmpty && color == nil
                         ? "Select text in an article and choose a colour, or press \u{21E7}\u{2318}H. Highlights from every article gather here."
                         : "Try another word, or show every colour.")
                        .lfont(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if !query.isEmpty || color != nil {
                        Button("Show All Highlights") { query = ""; color = nil }
                            .buttonStyle(.pill)
                            .padding(.top, Space.xs)
                    }
                }
                .frame(maxWidth: 360)
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xxl) {
                        ForEach(groups, id: \.linkId) { group in
                            HighlightGroup(title: group.title, site: group.site, entries: group.entries)
                        }
                    }
                    .padding(.leading, Metrics.listInset + Space.xs)
                    .padding(.trailing, Metrics.canvasMargin)
                    .padding(.vertical, Space.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onChange(of: model.focusSearchToken) { _, _ in searchFocused = true }
        .task(id: "\(query)|\(color?.rawValue ?? "")|\(model.counts.highlights)") { await reload() }
    }

    private var colourFilter: some View {
        BarGroup {
            ForEach(HighlightColor.allCases, id: \.self) { option in
                Button {
                    color = color == option ? nil : option
                } label: {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Sticky.color(option)).frame(width: 14, height: 14)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary, lineWidth: color == option ? 1.5 : 0).padding(-3))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(BarButtonStyle(isOn: color == option))
                .help(color == option ? "Show every colour" : "Only \(option.name.lowercased()) highlights")
                .accessibilityLabel("\(option.name) highlights")
                .accessibilityAddTraits(color == option ? .isSelected : [])
            }
        }
    }

    private struct Group { let linkId: Int64; let title: String; let site: String?; let entries: [HighlightEntry] }

    private var groups: [Group] {
        var order: [Int64] = []
        var byLink: [Int64: [HighlightEntry]] = [:]
        for entry in entries {
            if byLink[entry.highlight.linkId] == nil { order.append(entry.highlight.linkId) }
            byLink[entry.highlight.linkId, default: []].append(entry)
        }
        return order.compactMap { id in
            guard let items = byLink[id], let first = items.first else { return nil }
            return Group(linkId: id, title: first.linkTitle, site: first.siteName ?? URL(string: first.linkURL).map(LinkCleaner.displayHost),
                         entries: items.sorted { $0.highlight.anchor.start < $1.highlight.anchor.start })
        }
    }

    private func reload() async {
        guard let store = model.store else { return }
        let query = query
        let color = color
        let result = await Task.detached { (try? store.allHighlights(matching: query, color: color)) ?? [] }.value
        entries = result
        loaded = true
    }

    private enum Format { case markdown, csv }

    private func export(_ format: Format) {
        guard let store = model.store else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Laterly Highlights." + (format == .markdown ? "md" : "csv")
        panel.allowedContentTypes = [format == .markdown ? UTType(filenameExtension: "md") ?? .plainText : .commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let result = await Task.detached { () -> Result<Int, Error> in
                do {
                    let items = try store.exportItems(includeContent: false, onlyHighlighted: true)
                    let text = format == .markdown ? ExportWriters.highlightsMarkdown(items) : ExportWriters.highlightsCSV(items)
                    try text.write(to: url, atomically: true, encoding: .utf8)
                    return .success(items.reduce(0) { $0 + $1.highlights.count })
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case let .success(count): model.post("Exported \(count) highlights.", kind: .success)
            case let .failure(error): model.post("The highlights couldn't be exported: \(error.localizedDescription)", kind: .problem)
            }
        }
    }
}

private struct HighlightGroup: View {
    @Environment(AppModel.self) private var model
    let title: String
    let site: String?
    let entries: [HighlightEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: 0) {
                if let site { Text(site).lfont(.title3, weight: .regular).foregroundStyle(ColorRole.secondaryLabel) }
                Text(title).lfont(.title3).foregroundStyle(ColorRole.ink).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 290), spacing: Space.xl, alignment: .top)], alignment: .leading, spacing: Space.xl) {
                ForEach(entries) { entry in
                    HighlightNote(entry: entry)
                }
            }
        }
    }
}

/// One highlight as a sticky note in its colour, with the quote and any note written under it.
private struct HighlightNote: View {
    @Environment(AppModel.self) private var model
    let entry: HighlightEntry
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            model.show(highlight: entry)
        } label: {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(entry.highlight.anchor.quote)
                    .lfont(.title3, weight: .medium)
                    .lineSpacing(1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let note = entry.highlight.note {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs + 1) {
                        GlyphView(.note, size: 11)
                        Text(note).lfont(.body).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(0.78)
                }
            }
            .foregroundStyle(Sticky.writing)
            .padding(Space.l)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background(PaperBackground(radius: 5, fill: Sticky.color(entry.highlight.color), lifted: hovering))
            .contentShape(Rectangle())
            .rotationEffect(.degrees(hovering ? 0 : Sticky.tilt(entry.highlight.id)))
            .animation(Motion.animation(Motion.quick, reduceMotion: reduceMotion), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(entry.highlight.color.name) highlight: \(entry.highlight.anchor.quote)\(entry.highlight.note.map { ". Note: \($0)" } ?? "")")
        .accessibilityHint("Opens the article at this highlight")
        .contextMenu {
            Button("Show in Article", systemImage: Glyph.reader.symbol) { model.show(highlight: entry) }
            Button("Copy Quote", systemImage: Glyph.copy.symbol) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.highlight.anchor.quote, forType: .string)
            }
            Divider()
            Button("Remove Highlight", systemImage: Glyph.trash.symbol) { model.deleteHighlight(entry.highlight) }
        }
    }
}
