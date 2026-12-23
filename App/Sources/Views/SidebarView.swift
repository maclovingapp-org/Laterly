import LaterlyCore
import LaterlyStore
import SwiftUI

/// The fixed, always-visible sidebar: places, tags and saved searches, straight on the canvas.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renamingTag: TagRef?
    @State private var renamingSearch: SavedSearch?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                row(.scope(.unread), "Unread", .inbox, model.counts.unread)
                row(.scope(.starred), "Starred", .star, model.counts.starred)
                row(.scope(.all), "All Links", .stack, model.counts.all)
                row(.scope(.archive), "Archive", .archive, model.counts.archive)
                row(.highlights, "Highlights", .highlighter, model.counts.highlights)
                if model.counts.needsAttention > 0 || model.place == .scope(.needsAttention) {
                    row(.scope(.needsAttention), "Needs Attention", .warning, model.counts.needsAttention, tint: ColorRole.warning)
                }

                SidebarHeading(text: "Tags")
                if model.tags.isEmpty {
                    hint("Tags you add to links appear here.")
                }
                ForEach(model.tags) { info in
                    tagRow(info)
                }

                SidebarHeading(text: "Saved Searches")
                if model.savedSearches.isEmpty {
                    hint("Search, then save the search to keep it here.")
                }
                ForEach(model.savedSearches) { search in
                    savedRow(search)
                }
            }
            .padding(.horizontal, Metrics.sidebarSideInset)
            .padding(.top, Metrics.sidebarTopInset)
            .padding(.bottom, Space.m)
        }
        .scrollIndicators(.automatic)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FetchStatusLine()
        }
        .overlay(alignment: .top) {
            // The strip under the traffic lights moves the window, like a title bar.
            WindowDragArea().frame(height: Metrics.sidebarTopInset - 8)
        }
        .alert("Rename Tag", isPresented: Binding(get: { renamingTag != nil }, set: { if !$0 { renamingTag = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let tag = renamingTag { model.renameTag(tag, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Renaming onto an existing tag merges the two.")
        }
        .alert("Rename Saved Search", isPresented: Binding(get: { renamingSearch != nil }, set: { if !$0 { renamingSearch = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let search = renamingSearch { model.renameSavedSearch(search, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .lfont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }

    private func row(_ place: Place, _ title: String, _ glyph: Glyph, _ count: Int, tint: Color? = nil) -> some View {
        SidebarRow(title: title, count: count, isSelected: model.place == place) {
            GlyphView(glyph, size: Metrics.sidebarIconSize, weight: .medium)
                .foregroundStyle(model.place == place ? AnyShapeStyle(ColorRole.pillInk) : AnyShapeStyle(tint ?? ColorRole.ink))
        } action: {
            model.place = place
        }
    }

    private func tagRow(_ info: TagInfo) -> some View {
        SidebarRow(title: info.tag.name, count: info.count, isSelected: model.place == .tag(info.tag.name)) {
            TagSwatch(color: info.tag.color)
        } action: {
            model.place = .tag(info.tag.name)
        }
        .contextMenu {
            Picker("Colour", selection: Binding(get: { info.tag.color }, set: { model.setTagColor(info.tag, $0) })) {
                ForEach(TagColor.allCases, id: \.self) { color in
                    Text(color.displayName).tag(color)
                }
            }
            Button("Rename\u{2026}") {
                newName = info.tag.name
                renamingTag = info.tag
            }
            Divider()
            Button("Delete Tag") { model.deleteTag(info.tag) }
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(Int64.init) else { return false }
            model.setTags((model.summary(id)?.tags.map(\.name) ?? []) + [info.tag.name], for: id)
            return true
        }
    }

    private func savedRow(_ search: SavedSearch) -> some View {
        SidebarRow(title: search.name, count: nil, isSelected: model.place == .saved(search.id)) {
            GlyphView(.savedSearch, size: Metrics.sidebarIconSize, weight: .medium)
        } action: {
            model.place = .saved(search.id)
        }
        .contextMenu {
            Button("Rename\u{2026}") {
                newName = search.name
                renamingSearch = search
            }
            Button("Delete Saved Search") { model.deleteSavedSearch(search) }
        }
    }
}

/// "Fetching 3 · 120 waiting" or "Offline: saved links fetch when you're back online", pinned to the
/// sidebar's bottom so the list scrolls behind it and its last row stays reachable.
struct FetchStatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.queueStatus
        Group {
            if let progress = model.importProgress {
                line(.importTray, progress, busy: true)
            } else if !status.isOnline && status.waiting > 0 {
                line(.offline, "Offline. \(status.waiting) waiting to fetch.", busy: false)
            } else if status.active > 0 || status.waiting > 0 {
                line(.refresh, status.waiting > status.active ? "Fetching \u{00B7} \(status.waiting.formatted()) waiting" : "Fetching \(status.waiting) \(status.waiting == 1 ? "page" : "pages")", busy: true)
            }
        }
    }

    private func line(_ glyph: Glyph, _ text: String, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs + 2) {
            HStack(spacing: 8) {
                GlyphView(glyph, size: 12).frame(width: Metrics.sidebarIconColumn)
                Text(text).lfont(.caption).lineLimit(2)
            }
            .foregroundStyle(.secondary)
            if busy {
                ProgressView().progressViewStyle(.linear).controlSize(.small).tint(ColorRole.accent)
            }
        }
        .padding(.horizontal, Metrics.sidebarSideInset + 8)
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ColorRole.canvas)
        .overlay(alignment: .top) { ColorRole.separator.frame(height: 1).padding(.horizontal, Metrics.sidebarSideInset) }
        .accessibilityElement(children: .combine)
    }
}
