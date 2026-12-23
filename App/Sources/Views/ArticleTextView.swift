import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI

/// The reading page: an AppKit text view (selectable, never editable) showing the rendered article in a
/// centred column. Selection is reported for highlighting; clicking a highlight opens its controls.
struct ArticleTextView: NSViewRepresentable {
    let detail: LinkDetail
    let renderKey: String
    let style: ArticleRenderer.Style
    let header: (title: String, facts: String, notice: String?)
    let onSelection: (NSRange?, String) -> Void
    let onHighlightClick: (Int64) -> Void
    let onProgress: (Double) -> Void
    var focusHighlight: Int64?
    var onFocusedHighlight: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        // The window has a full-size content view with a hidden title bar; the reader sits below the
        // in-content top bar, so it must not inherit the title bar's automatic inset.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        let textView = ReaderTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.allowsUndo = false
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.delegate = context.coordinator
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.setAccessibilityLabel("Article")
        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: .focusReader, object: nil, queue: .main) { [weak textView] _ in
            MainActor.assumeIsolated {
                guard let textView else { return }
                textView.window?.makeFirstResponder(textView)
            }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }
        textView.columnWidth = style.columnWidth
        textView.pageColor = style.theme.page.nsColor
        let appearance = style.theme.appearanceName.map { NSAppearance(named: $0) } ?? nil
        scrollView.appearance = appearance
        scrollView.backgroundColor = style.theme.page.nsColor
        textView.backgroundColor = style.theme.page.nsColor
        textView.selectedTextAttributes = [.backgroundColor: ReaderInk.selection]

        let key = renderKey
        guard key != coordinator.renderedKey else {
            coordinator.focusIfNeeded()
            return
        }
        let sameArticle = coordinator.renderedLinkId == detail.summary.id
        let savedOffset = scrollView.contentView.bounds.origin.y
        let renderer = ArticleRenderer(style: style) { source in
            detail.images[source].map { AppModel.shared.imageURL($0) }
        }
        let output = renderer.render(title: header.title, facts: header.facts, notice: header.notice,
                                     content: detail.content ?? .empty, highlights: detail.highlights)
        coordinator.contentOffset = output.contentOffset
        coordinator.canonical = (output.text.string as NSString).substring(from: output.contentOffset)
        coordinator.renderedKey = key
        coordinator.renderedLinkId = detail.summary.id
        coordinator.ignoringSelection = true
        textView.textStorage?.setAttributedString(output.text)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.ignoringSelection = false
        textView.updateInsets()
        coordinator.loadImages(output.pendingImages)
        if sameArticle {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: savedOffset))
        } else {
            coordinator.restoreProgress(detail.summary.readingProgress)
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
        onSelection(nil, coordinator.canonical)
        coordinator.focusIfNeeded()
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.imageTask?.cancel()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ArticleTextView?
        weak var textView: ReaderTextView?
        weak var scrollView: NSScrollView?
        var renderedKey = ""
        var renderedLinkId: Int64?
        var contentOffset = 0
        var canonical = ""
        var ignoringSelection = false
        var imageTask: Task<Void, Never>?
        private var progressTask: Task<Void, Never>?

        func loadImages(_ pending: [(attachment: NSTextAttachment, url: URL, location: Int)]) {
            imageTask?.cancel()
            guard !pending.isEmpty else { return }
            imageTask = Task { [weak self] in
                for item in pending {
                    let url = item.url
                    let image: NSImage?
                    if let cached = ImageCache.shared.object(forKey: url as NSURL) {
                        image = cached
                    } else {
                        image = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
                        if let image { ImageCache.shared.setObject(image, forKey: url as NSURL) }
                    }
                    guard !Task.isCancelled, let self, let textView = self.textView, let storage = textView.textStorage else { return }
                    guard let image, item.location < storage.length else { continue }
                    let width = min(textView.columnWidth, image.size.width)
                    let scale = width / max(image.size.width, 1)
                    let size = CGSize(width: width, height: image.size.height * scale)
                    item.attachment.image = ArticleRenderer.rounded(image, size: size)
                    item.attachment.bounds = CGRect(origin: .zero, size: size)
                    let range = NSRange(location: item.location, length: 1)
                    textView.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                    textView.layoutManager?.invalidateDisplay(forCharacterRange: range)
                }
            }
        }

        func restoreProgress(_ progress: Double) {
            guard let scrollView, let document = scrollView.documentView else { return }
            // Before the first layout there is no page to measure: restore once the view has a size.
            guard scrollView.contentView.bounds.width > 0 else {
                let id = renderedLinkId
                textView?.onFirstSize = { [weak self] in
                    guard let self, self.renderedLinkId == id else { return }
                    self.restoreProgress(progress)
                }
                return
            }
            textView?.onFirstSize = nil
            document.layoutSubtreeIfNeeded()
            (document as? NSTextView)?.layoutManager?.ensureLayout(for: (document as! NSTextView).textContainer!)
            let maxY = max(0, document.frame.height - scrollView.contentView.bounds.height)
            let y = progress > 0.02 && progress < 0.98 ? maxY * progress : 0
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        }

        @objc func scrolled() {
            guard let scrollView, let document = scrollView.documentView, let id = renderedLinkId,
                  scrollView.contentView.bounds.width > 0 else { return }
            let maxY = max(1, document.frame.height - scrollView.contentView.bounds.height)
            let progress = min(1, max(0, scrollView.contentView.bounds.origin.y / maxY))
            progressTask?.cancel()
            progressTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, self?.renderedLinkId == id else { return }
                self?.parent?.onProgress(progress)
            }
        }

        func focusIfNeeded() {
            guard let id = parent?.focusHighlight, let textView, let storage = textView.textStorage else { return }
            guard (scrollView?.contentView.bounds.width ?? 0) > 0 else {
                // Opened straight from Highlights: wait for a size, then go to the highlight, not the last position.
                textView.onFirstSize = { [weak self] in self?.focusIfNeeded() }
                return
            }
            var found: NSRange?
            storage.enumerateAttribute(.laterlyHighlight, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                if (value as? Int64) == id {
                    found = range
                    stop.pointee = true
                }
            }
            guard let range = found else { return }
            textView.reveal(range)
            textView.showFindIndicator(for: range)
            parent?.onFocusedHighlight()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !ignoringSelection, let textView else { return }
            let selected = textView.selectedRange()
            guard selected.length > 0, NSMaxRange(selected) > contentOffset else {
                parent?.onSelection(nil, canonical)
                return
            }
            let start = max(selected.location, contentOffset) - contentOffset
            var length = NSMaxRange(selected) - contentOffset - start
            // Trim trailing newlines and spaces from a selection that runs to the end of a paragraph.
            let text = canonical as NSString
            while length > 0, let scalar = UnicodeScalar(text.character(at: start + length - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                length -= 1
            }
            parent?.onSelection(length > 0 ? NSRange(location: start, length: length) : nil, canonical)
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { NSWorkspace.shared.open(url) }
            return true
        }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            let selection = view.selectedRange()
            guard selection.length > 0 else { return menu }
            let highlightMenu = NSMenu()
            for color in HighlightColor.allCases {
                let item = NSMenuItem(title: "Highlight \(color.name)", action: #selector(highlightFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = color.rawValue
                highlightMenu.addItem(item)
            }
            let noteItem = NSMenuItem(title: "Highlight and Add Note", action: #selector(highlightWithNote(_:)), keyEquivalent: "")
            noteItem.target = self
            highlightMenu.addItem(noteItem)
            highlightMenu.addItem(.separator())
            for item in menu.items { highlightMenu.addItem(item.copy() as! NSMenuItem) }
            return highlightMenu
        }

        @objc func highlightFromMenu(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let color = HighlightColor(rawValue: raw) else { return }
            AppModel.shared.highlightSelection(color: color)
        }

        @objc func highlightWithNote(_ sender: NSMenuItem) {
            AppModel.shared.highlightSelection(withNote: true)
        }

        func clicked(at index: Int) {
            guard let storage = textView?.textStorage, index < storage.length,
                  let id = storage.attribute(.laterlyHighlight, at: index, effectiveRange: nil) as? Int64 else { return }
            parent?.onHighlightClick(id)
        }
    }
}

/// The text view: keeps the article in a centred column, draws quote bars, and turns Space into paging.
final class ReaderTextView: NSTextView {
    var columnWidth: CGFloat = 680 { didSet { if oldValue != columnWidth { updateInsets() } } }
    var pageColor: NSColor = .textBackgroundColor

    /// Runs once, after the view first gets a real size.
    var onFirstSize: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
        if newSize.width > 0, onFirstSize != nil {
            DispatchQueue.main.async { [weak self] in
                let restore = self?.onFirstSize
                self?.onFirstSize = nil
                restore?()
            }
        }
    }

    /// AppKit keeps the insertion point in view when a text view changes size. The reader shows no insertion
    /// point, so that would only scroll the article's header away: follow real selections and `reveal` alone.
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        guard isRevealing || selectedRange().length > 0 else { return false }
        return super.scrollToVisible(rect)
    }

    private var isRevealing = false

    func reveal(_ range: NSRange) {
        isRevealing = true
        defer { isRevealing = false }
        scrollRangeToVisible(range)
    }

    /// The page always starts at the top of the scroll view. Growing from an empty frame would otherwise leave
    /// it above the top edge, hiding the header.
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(.zero)
    }

    func updateInsets() {
        let horizontal = max(28, (bounds.width - columnWidth) / 2)
        let inset = NSSize(width: horizontal.rounded(), height: 36)
        if textContainerInset != inset { textContainerInset = inset }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layoutManager, let container = textContainer else { return }
        let visible = layoutManager.glyphRange(forBoundingRect: rect, in: container)
        let characters = layoutManager.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
        storage.enumerateAttribute(.laterlyQuote, in: characters) { value, range, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var bounds = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            bounds.origin.x += textContainerOrigin.x
            bounds.origin.y += textContainerOrigin.y
            let base = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 18
            ReaderInk.quoteBar.setFill()
            for level in 0..<depth {
                let x = textContainerOrigin.x + CGFloat(level) * base * 1.3 + 2
                NSRect(x: x, y: bounds.minY, width: 3, height: bounds.height - base * 0.6).fill()
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.charactersIgnoringModifiers == " " && flags.subtracting(.shift).isEmpty {
            if flags.contains(.shift) { pageUp(nil) } else { pageDown(nil) }
            return
        }
        if flags.isEmpty, let characters = event.charactersIgnoringModifiers, characters.count == 1,
           let id = AppModel.shared.selection {
            switch characters {
            case "s": AppModel.shared.toggleStar(id); return
            case "e": AppModel.shared.toggleArchive(id); return
            case "o": AppModel.shared.openOriginal(id); return
            case "t": AppModel.shared.editingTagsFor = id; return
            case "h": if AppModel.shared.readerSelection != nil { AppModel.shared.highlightSelection(); return }
            default: break
            }
        }
        if event.keyCode == 53 { // Escape: back to the list
            AppModel.shared.focusListToken += 1
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard selectedRange().length == 0 else { return }
        guard let layoutManager, let container = textContainer else { return }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let index = layoutManager.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        (delegate as? ArticleTextView.Coordinator)?.clicked(at: index)
    }
}
