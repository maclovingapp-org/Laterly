import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI

/// The library screen: its top bar, then the list of links as paper cards beside the article's sheet.
struct LibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.textScale) private var textScale
    @FocusState private var searchFocused: Bool
    @State private var savingSearch = false
    @State private var searchName = ""
    @State private var showingReaderSettings = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            TopBar {
                listGroup
                Grip()
                Spacer(minLength: 0)
                BareIconButton(glyph: .plus, label: "Save Link", shortcut: "\u{2318}N") { model.showingSaveLink = true }
                BarSearchField(text: $model.searchText, prompt: "Search", focus: $searchFocused,
                               onSubmit: { model.focusListToken += 1 },
                               onEscape: { model.focusListToken += 1 }) {
                    Button {
                        searchName = model.searchText
                        savingSearch = true
                    } label: {
                        GlyphView(.saveSearch, size: 13).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Save this search in the sidebar")
                    .accessibilityLabel("Save Search")
                }
                .accessibilityLabel("Search the library")
                .help("Search titles, sites, tags, highlights and the full text (\u{2318}F)")
                Spacer(minLength: 0)
                articleGroup
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    FolderHeader(kicker: subtitle, title: model.placeTitle)
                        .padding(.horizontal, Metrics.listInset)
                        .padding(.top, Space.s)
                        .padding(.bottom, Space.xs)
                    LinkList()
                }
                .frame(width: model.layout == .compact ? Metrics.listWidthCompact : Metrics.listWidth)
                ReaderPane()
                    .frame(minWidth: Metrics.readerMinWidth, maxWidth: .infinity)
                    .padding(.leading, Metrics.canvasMargin - Metrics.listInset)
                    .padding([.trailing, .bottom], Metrics.canvasMargin)
                    .padding(.top, Space.s)
            }
            .frame(maxHeight: .infinity)
        }
        .onChange(of: model.focusSearchToken) { _, _ in searchFocused = true }
        .alert("Save Search", isPresented: $savingSearch) {
            TextField("Name", text: $searchName)
            Button("Save") { model.saveCurrentSearch(named: searchName.isEmpty ? model.searchText : searchName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The search appears in the sidebar under Saved Searches.")
        }
    }

    private var subtitle: String {
        let count = model.items.count
        return count == 1 ? "1 link" : "\(count.formatted()) links"
    }

    // MARK: List controls

    private var listGroup: some View {
        BarGroup {
            Menu {
                Picker("Sort By", selection: Binding(get: { model.sort }, set: { model.sort = $0 })) {
                    ForEach(ListSort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle(model.sort == .length ? "Shortest First" : (model.sort == .site ? "Z to A" : "Oldest First"),
                       isOn: Binding(get: { model.ascending }, set: { model.ascending = $0 }))
            } label: {
                BarMenuLabel(glyph: .sort)
            }
            .barMenuStyle()
            .disabled(!model.searchText.isEmpty)
            .help(model.searchText.isEmpty ? "Sort by \(model.sort.title)" : "Search results are in order of best match. Clear the search to sort.")
            .accessibilityLabel(model.searchText.isEmpty ? "Sort by \(model.sort.title)" : "Sorted by best match")
            BarIconButton(glyph: model.layout == .compact ? .layoutRoomy : .layoutCompact,
                          label: model.layout == .compact ? "Roomy List" : "Compact List",
                          shortcut: model.layout == .compact ? "\u{2325}\u{2318}2" : "\u{2325}\u{2318}1") {
                model.layout = model.layout == .compact ? .roomy : .compact
            }
        }
    }

    // MARK: Article controls

    private var articleGroup: some View {
        let summary = model.detail?.summary
        let hasArticle = summary != nil
        return BarGroup {
            BarIconButton(glyph: summary?.isStarred == true ? .starFilled : .star, label: summary?.isStarred == true ? "Unstar" : "Star",
                          shortcut: "\u{2318}D", tint: summary?.isStarred == true ? ColorRole.pillStar : nil) {
                if let id = summary?.id { model.toggleStar(id) }
            }
            BarIconButton(glyph: summary?.isArchived == true ? .unarchive : .archive, label: summary?.isArchived == true ? "Move to Unread" : "Archive",
                          shortcut: "\u{2318}E") {
                if let id = summary?.id { model.toggleArchive(id) }
            }
            BarIconButton(glyph: .tag, label: "Edit Tags", shortcut: "\u{2318}T") {
                if let id = summary?.id { model.editingTagsFor = id }
            }
            BarIconButton(glyph: .textSize, label: "Reading Settings", isOn: showingReaderSettings) { showingReaderSettings.toggle() }
                .popover(isPresented: $showingReaderSettings, arrowEdge: .bottom) {
                    ReaderSettingsPanel().environment(model).environment(\.textScale, textScale)
                }
            BarIconButton(glyph: .openOriginal, label: "Open Original in Browser", shortcut: "\u{2318}O") {
                if let id = summary?.id { model.openOriginal(id) }
            }
            Menu {
                if let id = summary?.id { CardMenu(id: id) }
            } label: {
                BarMenuLabel(glyph: .more)
            }
            .barMenuStyle()
            .help("More")
            .accessibilityLabel("More")
        }
        .disabled(!hasArticle)
        // Nothing open, nothing to act on. The group keeps its width so the + and search stay put, and follows
        // the selection because `detail` is briefly nil between two articles.
        .opacity(model.selection == nil ? 0 : 1)
        .allowsHitTesting(model.selection != nil)
        .accessibilityHidden(model.selection == nil)
        .onChange(of: model.selection == nil) { _, isEmpty in if isEmpty { showingReaderSettings = false } }
    }
}

extension AppModel {
    /// The current place's name, as the top bar and VoiceOver say it.
    var placeTitle: String {
        switch place {
        case .scope(.unread): "Unread"
        case .scope(.starred): "Starred"
        case .scope(.all): "All Links"
        case .scope(.archive): "Archive"
        case .scope(.needsAttention): "Needs Attention"
        case let .tag(name): name
        case let .saved(id): savedSearches.first { $0.id == id }?.name ?? "Saved Search"
        case .highlights: "Highlights"
        }
    }
}

/// The list column: one paper card per link, keyboard navigation and the list's commands.
struct LinkList: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool

    var body: some View {
        ZStack {
            if !model.items.isEmpty {
                list
            } else if model.hasLoadedList || model.libraryProblem != nil {
                EmptyCatalogue()
            }
        }
        .frame(maxHeight: .infinity)
        .onChange(of: model.focusListToken) { _, _ in listFocused = true }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: model.layout == .compact ? 7 : 12) {
                    ForEach(model.items) { item in
                        LinkRow(item: item, layout: model.layout, isSelected: model.selection == item.id, listFocused: listFocused)
                            .id(item.id)
                            .onTapGesture {
                                model.selection = item.id
                                listFocused = true
                            }
                            .simultaneousGesture(TapGesture(count: 2).onEnded { model.openOriginal(item.id) })
                            // VoiceOver and other assistive apps press the card; a tap gesture alone ignores that.
                            .accessibilityAction {
                                model.selection = item.id
                                listFocused = true
                            }
                            .contextMenu { CardMenu(id: item.id) }
                            .draggable(String(item.id)) {
                                Text(item.title).lfont(.headline).padding(Space.s).background(ColorRole.paper)
                            }
                    }
                }
                .padding(.horizontal, Metrics.listInset)
                .padding(.top, Space.m)
                .padding(.bottom, Metrics.canvasMargin)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { model.selectNeighbour(1); return .handled }
            .onKeyPress(.upArrow) { model.selectNeighbour(-1); return .handled }
            .onKeyPress(.home) { jump(to: model.items.first?.id); return .handled }
            .onKeyPress(.end) { jump(to: model.items.last?.id); return .handled }
            .onKeyPress(characters: CharacterSet(charactersIn: "seotu"), phases: .down) { press in
                guard press.modifiers.isEmpty, let id = model.selection else { return .ignored }
                switch press.characters {
                case "s": model.toggleStar(id)
                case "e": model.toggleArchive(id)
                case "o": model.openOriginal(id)
                case "t": model.editingTagsFor = id
                case "u": model.toggleRead(id)
                default: return .ignored
                }
                return .handled
            }
            .onKeyPress(.return) {
                NotificationCenter.default.post(name: .focusReader, object: nil)
                return .handled
            }
            .onDeleteCommand { if let id = model.selection { model.delete(id) } }
            .onPasteCommand(of: [.url, .plainText]) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: String.self) { text, _ in
                        guard let text else { return }
                        Task { @MainActor in AppModel.shared.saveLinks(in: text, source: .paste) }
                    }
                }
            }
            .onCopyCommand {
                guard let id = model.selection, let summary = model.summary(id) else { return [] }
                return [NSItemProvider(object: summary.url as NSString)]
            }
            .onChange(of: model.selection) { _, id in
                guard let id else { return }
                withAnimation(Motion.quick) { proxy.scrollTo(id, anchor: nil) }
            }
            .onAppear { listFocused = true }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(model.placeTitle), \(model.items.count) links")
        }
    }

    private func jump(to id: Int64?) {
        guard let id else { return }
        model.selection = id
    }
}

extension Notification.Name {
    static let focusReader = Notification.Name("LaterlyFocusReader")
}

/// The right-click menu on a link, and the top bar's More menu.
struct CardMenu: View {
    @Environment(AppModel.self) private var model
    let id: Int64

    var body: some View {
        let summary = model.summary(id)
        Button("Open Original in Browser", systemImage: Glyph.openOriginal.symbol) { model.openOriginal(id) }
        Button("Copy Link", systemImage: Glyph.copy.symbol) { model.copyLink(id) }
        Divider()
        Button(summary?.isStarred == true ? "Unstar" : "Star", systemImage: (summary?.isStarred == true ? Glyph.starFilled : Glyph.star).symbol) { model.toggleStar(id) }
        Button(summary?.isArchived == true ? "Move to Unread" : "Archive", systemImage: (summary?.isArchived == true ? Glyph.unarchive : Glyph.archive).symbol) { model.toggleArchive(id) }
        Button(summary?.isRead == true ? "Mark as New" : "Mark as Opened", systemImage: Glyph.dot.symbol) { model.toggleRead(id) }
        Button("Edit Tags\u{2026}", systemImage: Glyph.tag.symbol) { model.editingTagsFor = id }
        Divider()
        Button("Fetch Again", systemImage: Glyph.refresh.symbol) { model.refetch(id) }
        Divider()
        Button("Delete", systemImage: Glyph.trash.symbol) { model.delete(id) }
    }
}

/// What the list shows when it has no links.
struct EmptyCatalogue: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title)
                .lfont(.title3)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .lfont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if isFirstRun {
                VStack(alignment: .leading, spacing: Space.s) {
                    hint(keys: ["\u{2318}", "V"], "Paste a link here")
                    hint(keys: Preferences.saveTabShortcut?.keys ?? ["\u{2303}", "\u{2325}", "L"], "Save the front browser tab")
                    hint(keys: ["\u{2318}", "N"], "Type a link to save")
                }
                .padding(.top, Space.s)
                Button("Import from Pocket, Instapaper or Raindrop\u{2026}") { model.showingImport = true }
                    .buttonStyle(.pill)
                    .padding(.top, Space.s)
            }
            if model.place == .scope(.needsAttention) && model.counts.needsAttention > 0 {
                Button("Try Them All Again") { model.retryAllFailed() }
                    .buttonStyle(.pill)
                    .padding(.top, Space.xs)
            }
            if !model.searchText.isEmpty {
                Button("Clear Search") { model.searchText = "" }
                    .buttonStyle(.pill)
                    .padding(.top, Space.xs)
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaperBackground(spread: 1.4))
        .padding(.horizontal, Metrics.listInset)
        .padding(.top, Space.l)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var isFirstRun: Bool { model.counts.all == 0 && model.searchText.isEmpty && model.libraryProblem == nil }

    private func hint(keys: [String], _ text: String) -> some View {
        HStack(spacing: Space.s) {
            KeyCaps(keys: keys)
            Text(text).lfont(.body).foregroundStyle(.primary)
        }
    }

    private var title: String {
        if model.libraryProblem != nil { return "The library isn't open" }
        if !model.searchText.isEmpty { return "No links match \u{201C}\(model.searchText)\u{201D}" }
        if isFirstRun { return "Nothing saved yet" }
        switch model.place {
        case .scope(.unread): return "All caught up"
        case .scope(.starred): return "No starred links"
        case .scope(.archive): return "The archive is empty"
        case .scope(.needsAttention): return "Nothing needs attention"
        case .tag: return "No links with this tag"
        case .saved: return "No links match this search"
        default: return "No links"
        }
    }

    private var message: String {
        if let problem = model.libraryProblem { return problem.message }
        if !model.searchText.isEmpty { return "Laterly searched titles, sites, tags, highlights and the full text of every saved article." }
        if isFirstRun { return "Save a link from the Share menu in any browser, with the shortcut, or by pasting it here. Laterly keeps a clean copy you can read offline." }
        switch model.place {
        case .scope(.unread): return "Everything you've saved is read or archived. Archived links are under Archive."
        case .scope(.starred): return "Star a link with \u{2318}D, or press S in the list, to keep it here."
        case .scope(.archive): return "Press E in the list, or \u{2318}E, to move a link here once you've read it."
        case .scope(.needsAttention): return "Every saved page fetched cleanly."
        case .tag: return "Add this tag to a link with \u{2318}T."
        case .saved: return "When links match, they appear here."
        default: return ""
        }
    }
}
