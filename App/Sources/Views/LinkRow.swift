import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI

/// One saved link as a paper card: a grey line (site, time, date), the title, and (roomy) the excerpt, picture
/// and tags. The selected card is the top sheet of a small stack with an ink edge.
struct LinkRow: View {
    let item: LinkSummary
    let layout: CardLayout
    let isSelected: Bool
    var listFocused = true
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: layout == .compact ? 2 : 4) {
            kicker
            Text(item.title)
                .lfont(layout == .compact ? .headline : .title3, weight: .semibold)
                .foregroundStyle(ColorRole.ink)
                .lineLimit(layout == .compact ? 1 : 3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if layout == .roomy {
                if hasExcerpt || item.leadImageFile != nil {
                    HStack(alignment: .top, spacing: Space.m) {
                        if hasExcerpt, let excerpt = item.excerpt {
                            Text(excerpt)
                                .lfont(.caption)
                                .foregroundStyle(ColorRole.secondaryLabel)
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Spacer(minLength: 0)
                        }
                        if let file = item.leadImageFile {
                            Thumbnail(url: model.imageURL(file))
                                .frame(width: 66, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                    .padding(.top, 2)
                }
                if !item.tags.isEmpty { tags }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, layout == .compact ? 8 : 12)
        .background {
            PaperBackground(spread: isSelected ? (layout == .compact ? 0.9 : 1.5) : 0, lifted: isSelected || hovering)
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(listFocused ? ColorRole.ink : ColorRole.tertiaryLabel, lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: item.isStarred ? "Unstar" : "Star") { model.toggleStar(item.id) }
        .accessibilityAction(named: item.isArchived ? "Move to Unread" : "Archive") { model.toggleArchive(item.id) }
        .accessibilityAction(named: "Open Original in Browser") { model.openOriginal(item.id) }
        .accessibilityAction(named: "Edit Tags") { model.editingTagsFor = item.id }
    }

    private var hasExcerpt: Bool { !(item.excerpt ?? "").isEmpty && item.state == .ready }

    private var tags: some View {
        HStack(spacing: Space.s) {
            ForEach(item.tags.prefix(3)) { tag in TagChip(tag: tag) }
            if item.tags.count > 3 {
                Text("+\(item.tags.count - 3)").lfont(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private var kicker: some View {
        HStack(spacing: Space.xs + 1) {
            if !item.isRead {
                Circle().fill(ColorRole.ink).frame(width: 6, height: 6).padding(.trailing, 2)
            }
            if hasStatusMark {
                statusMark
                Text("\u{00B7}").lfont(.caption)
            }
            Text(item.displaySite)
                .lfont(.caption)
                .lineLimit(1)
            if let minutes = item.readingMinutes, item.kind != .video {
                Text("\u{00B7} \(minutes) min")
                    .lfont(.caption)
                        .fixedSize()
            }
            if item.highlightCount > 0 {
                HStack(spacing: 2) {
                    GlyphView(.highlighter, size: 10)
                    Text("\(item.highlightCount)").lfont(.caption).monospacedDigit()
                }
                .accessibilityLabel("\(item.highlightCount) highlights")
            }
            Spacer(minLength: 0)
            if item.isStarred {
                GlyphView(.starFilled, size: 10).foregroundStyle(ColorRole.star)
                    .accessibilityLabel("Starred")
            }
            Text(DateText.short(for: item.savedAt)).lfont(.caption).monospacedDigit().fixedSize()
        }
        .foregroundStyle(ColorRole.kicker)
    }

    private var hasStatusMark: Bool {
        switch item.state {
        case .ready: item.kind == .video || item.kind == .pdf || item.completeness == .titleOnly || item.completeness == .partial
        default: true
        }
    }

    @ViewBuilder private var statusMark: some View {
        switch item.state {
        case .pending, .fetching:
            Text("Fetching").lfont(.captionStrong).foregroundStyle(ColorRole.accent)
        case .failed:
            HStack(spacing: 2) { GlyphView(.warning, size: 10); Text("Not fetched").lfont(.captionStrong) }
                .foregroundStyle(ColorRole.danger)
        case .gone:
            HStack(spacing: 2) { GlyphView(.warning, size: 10); Text("Page gone").lfont(.captionStrong) }
                .foregroundStyle(ColorRole.danger)
        case .ready:
            switch (item.kind, item.completeness) {
            case (.video, _): HStack(spacing: 2) { GlyphView(.play, size: 9); Text("Video").lfont(.captionStrong) }
            case (.pdf, _): HStack(spacing: 2) { GlyphView(.document, size: 10); Text("PDF").lfont(.captionStrong) }
            case (_, .titleOnly?): Text("Link only").lfont(.captionStrong).foregroundStyle(ColorRole.warning)
            case (_, .partial?): Text("Opening only").lfont(.captionStrong).foregroundStyle(ColorRole.warning)
            default: EmptyView()
            }
        }
    }

    private var accessibilityText: String {
        var parts = [item.title, item.displaySite]
        if let minutes = item.readingMinutes { parts.append("\(minutes) minutes") }
        parts.append("saved \(item.savedAt.formatted(date: .abbreviated, time: .omitted))")
        if !item.isRead { parts.append("new") }
        if item.isStarred { parts.append("starred") }
        if !item.tags.isEmpty { parts.append("tags " + item.tags.map(\.name).joined(separator: ", ")) }
        switch item.state {
        case .pending, .fetching: parts.append("fetching")
        case .failed: parts.append("not fetched")
        case .gone: parts.append("page gone")
        case .ready:
            if item.completeness == .titleOnly { parts.append("link only") }
            if item.completeness == .partial { parts.append("opening only") }
        }
        return parts.joined(separator: ", ")
    }
}

/// A card's small picture, loaded off the main thread and cached.
struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            ColorRole.hover
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .task(id: url) {
            if let cached = ImageCache.shared.object(forKey: url as NSURL) {
                image = cached
                return
            }
            let loaded = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
            if let loaded { ImageCache.shared.setObject(loaded, forKey: url as NSURL) }
            image = loaded
        }
        .accessibilityHidden(true)
    }
}

enum ImageCache {
    nonisolated(unsafe) static let shared: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 400
        return cache
    }()
}
