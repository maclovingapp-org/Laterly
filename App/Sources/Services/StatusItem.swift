import AppKit
import LaterlyCore
import SwiftUI

/// The menu bar icon: click for the quick-add panel, drop links on it to save them.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let item: NSStatusItem
    private let popover = NSPopover()

    override init() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        if let button = item.button {
            button.image = Glyph.menuBarImage()
            button.target = self
            button.action = #selector(toggle(_:))
            button.setAccessibilityLabel("Laterly")
            button.toolTip = "Laterly: save a link"
            let dropView = StatusDropView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            button.addSubview(dropView)
        }
        popover.behavior = .transient
        popover.hasFullSizeContent = true // The canvas colour reaches into the arrow.
        popover.delegate = self
        popover.contentSize = NSSize(width: 360, height: 300)
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }

    @objc private func toggle(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = item.button else { return }
        let content = QuickAddView(close: { [weak self] in self?.popover.performClose(nil) })
            .environment(AppModel.shared)
            .environment(\.textScale, CGFloat(AppModel.shared.textScale))
        popover.contentViewController = NSHostingController(rootView: content)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate()
    }
}

/// Accepts links dragged onto the menu bar icon.
final class StatusDropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.URL, .string, NSPasteboard.PasteboardType("public.url")])
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil } // clicks go to the button

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        let text: String
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            text = urls.map(\.absoluteString).joined(separator: "\n")
        } else if let string = pasteboard.string(forType: .string) {
            text = string
        } else {
            return false
        }
        MainActor.assumeIsolated {
            let saved = AppModel.shared.saveLinks(in: text, source: .drop)
            if saved > 0 { HUD.show(text: saved == 1 ? "Saved to Laterly" : "Saved \(saved) links", glyph: .check) }
        }
        return true
    }
}

/// A brief confirmation near the top of the screen, for saves made while Laterly is in the background.
@MainActor
enum HUD {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(text: String, glyph: Glyph) {
        let content = HStack(spacing: Space.s) {
            GlyphView(glyph, size: 14, weight: .semibold)
            Text(text).lfont(.headline)
        }
        .foregroundStyle(ColorRole.pillInk)
        .padding(.horizontal, Space.l)
        .frame(height: Metrics.barControlHeight + 4)
        .background(EdgedCapsule(fill: ColorRole.pill, edge: ColorRole.pillEdge))
        .environment(\.textScale, CGFloat(AppModel.shared.textScale))
        let hosting = NSHostingView(rootView: content)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let panel = self.panel ?? NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = hosting
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 24, width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text])
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}
