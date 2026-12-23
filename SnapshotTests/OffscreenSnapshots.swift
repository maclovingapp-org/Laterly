import AppKit
import LaterlyCore
import LaterlyStore
import MaclovingOnboarding
import SwiftUI
import Testing

/// Renders onboarding and the main window to PNGs without showing a window: every window here is created
/// and drawn with `cacheDisplay`, but never ordered on screen, and the process never activates. Run by
/// `./script/snapshots.sh`, which sets LATERLY_OFFSCREEN (a throwaway sample library) and LATERLY_SNAPSHOTS_OUT.
@MainActor
@Suite("Offscreen snapshots", .enabled(if: ProcessInfo.processInfo.environment["LATERLY_SNAPSHOTS_OUT"] != nil))
struct OffscreenSnapshots {
    let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LATERLY_SNAPSHOTS_OUT"] ?? NSTemporaryDirectory())
    /// script/snapshots.sh runs three processes side by side, each with its own sample library: "pages"
    /// (onboarding and listing), "light" and "dark" (the screens). Without a part, everything runs.
    nonisolated static let part = ProcessInfo.processInfo.environment["LATERLY_SNAPSHOT_PART"]
    static let appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
    static var screenAppearances: [(String, NSAppearance.Name)] { appearances.filter { part == nil || part == $0.0 } }

    init() {
        _ = NSApplication.shared
        Typeface.registerBundledFonts()
        // Onboarding shows the app's real icon: read it from the built app, never a copy.
        if let app = ProcessInfo.processInfo.environment["LATERLY_APP"] {
            NSApp.applicationIconImage = NSWorkspace.shared.icon(forFile: app)
        }
        MaclovingOnboarding.previewAppName = "Laterly"
    }

    @Test("Every onboarding page, light and dark", .enabled(if: part == nil || part == "pages"))
    func onboarding() async throws {
        let folder = out.appendingPathComponent("onboarding")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pages = Onboarding.pages()
        #expect(!pages.isEmpty)
        for index in pages.indices {
            for (label, appearance) in Self.appearances {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                                      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isReleasedWhenClosed = false
                window.standardWindowButton(.miniaturizeButton)?.isHidden = true
                window.standardWindowButton(.zoomButton)?.isHidden = true
                window.appearance = NSAppearance(named: appearance)
                let flow = OnboardingFlow(pages: Onboarding.pages(), startAt: index)
                window.contentView = NSHostingView(rootView: MaclovingOnboardingView(flow: flow, style: Onboarding.style))
                await settle(1.6)
                try write(window.contentView!.superview!, to: folder.appendingPathComponent("\(index + 1)-\(label).png"))
            }
        }
    }

    @Test("Listing screenshots of the main window with the sample library", .enabled(if: part == nil || part == "pages"))
    func listing() async throws {
        let folder = out.appendingPathComponent("listing")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel.shared
        model.startFixtureLibrary()
        for _ in 0..<40 where model.items.isEmpty { await settle(0.25) }
        #expect(!model.items.isEmpty)
        let shots: [(String, NSAppearance.Name, () -> Void)] = [
            ("1-library-and-reader", .aqua, {
                model.place = .scope(.unread); model.layout = .roomy; model.readerTheme = .automatic
                model.selection = model.items.first?.id
            }),
            ("2-highlights", .aqua, { model.place = .highlights }),
            ("3-dark-mode", .darkAqua, {
                model.place = .scope(.unread); model.layout = .roomy
            }),
        ]
        for (name, appearance, setUp) in shots {
            setUp()
            await settle(1)
            if name.hasPrefix("3-") {
                // Selected after the list has reloaded, which clears the selection.
                model.selection = model.items.dropFirst(1).first?.id
                await settle(1)
            }
            let hosting = NSHostingView(rootView: MainWindow()
                .environment(model)
                .environment(\.textScale, 1)
                .frame(width: 1280, height: 820))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = hosting
            await settle(2.5)
            try write(window.contentView!.superview!, to: folder.appendingPathComponent(name + ".png"))
        }
    }

    @Test("Every main screen, Settings, the sheets and the menu bar panel", .enabled(if: part != "pages"))
    func screens() async throws {
        let folder = out.appendingPathComponent("screens")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel.shared
        model.startFixtureLibrary()
        for _ in 0..<40 where model.items.isEmpty { await settle(0.25) }
        #expect(!model.items.isEmpty)
        model.readerTheme = .automatic
        model.layout = .roomy

        let screens: [(String, CGSize, () async -> Void)] = [
            ("library", CGSize(width: 1280, height: 820), {
                model.searchText = ""; model.place = .scope(.unread)
                await settle(1)
                model.selection = model.items.dropFirst().first?.id
            }),
            ("library-nothing-open", CGSize(width: 1280, height: 820), {
                model.searchText = ""; model.place = .scope(.unread); model.selection = nil
            }),
            ("library-compact-narrow", Metrics.minimumWindow, {
                model.searchText = ""; model.place = .scope(.all); model.layout = .compact
                await settle(1)
                model.selection = model.items.first?.id
            }),
            ("highlights", CGSize(width: 1280, height: 820), {
                model.layout = .roomy; model.searchText = ""; model.place = .highlights
            }),
            ("search-empty", CGSize(width: 1280, height: 820), {
                model.place = .scope(.all); model.searchText = "qqzx nothing matches"
            }),
        ]
        for (name, size, setUp) in screens {
            for (label, appearance) in Self.screenAppearances {
                await setUp()
                await settle(1.2)
                let root = MainWindow()
                    .environment(model)
                    .environment(\.textScale, 1)
                    .background(ColorRole.canvas)
                try await renderWindow(root, size: size, appearance: appearance, to: folder.appendingPathComponent("\(name)-\(label).png"))
            }
        }
        model.searchText = ""

        for section in SettingsView.Section.allCases {
            for (label, appearance) in Self.screenAppearances {
                let root = SettingsView(section: section).environment(model).environment(\.textScale, 1).background(ColorRole.canvas)
                try await renderWindow(root, size: CGSize(width: 760, height: 560), appearance: appearance,
                                       to: folder.appendingPathComponent("settings-\(section.rawValue.lowercased())-\(label).png"))
            }
        }
        // Sheets and popovers, as views of their own size.
        let link = try #require(model.items.first?.id)
        let highlight = Highlight(id: 1, linkId: link, anchor: try #require(HighlightAnchor.make(range: NSRange(location: 0, length: 5), in: "Quote me")),
                                  color: .green, note: "n", createdAt: Date())
        let pieces: [(String, AnyView)] = [
            ("sheet-save", AnyView(SaveLinkSheet())), ("sheet-tags", AnyView(TagEditorSheet(linkId: link))),
            ("sheet-import", AnyView(ImportSheet())), ("sheet-export", AnyView(ExportSheet())),
            ("sheet-note", AnyView(NoteSheet(text: .constant("Make a collection out of this one"), save: {}, cancel: {}))),
            ("reader-settings", AnyView(ReaderSettingsPanel().background(ColorRole.paper))),
            ("pills", AnyView(VStack(spacing: 16) { SelectionBar(); HighlightBar(highlight: highlight, onNote: {}, onClose: {}) }.padding(24).canvasSurface())),
        ]
        for (name, view) in pieces {
            for (label, appearance) in Self.screenAppearances {
                let root = view.environment(model).environment(\.textScale, 1)
                let size = NSHostingView(rootView: root).fittingSize
                try await renderWindow(root, size: size, appearance: appearance, titled: false, to: folder.appendingPathComponent("\(name)-\(label).png"))
            }
        }
        for (label, appearance) in Self.screenAppearances {
            let root = QuickAddView(close: {}).environment(model).environment(\.textScale, 1)
                .background(ColorRole.canvas)
            try await renderWindow(root, size: CGSize(width: 360, height: 400), appearance: appearance, titled: false,
                                   to: folder.appendingPathComponent("quickadd-\(label).png"))
        }
    }

    @Test("A new article opens at its header, and a highlight opens at the highlight", .enabled(if: part == nil || part == "pages"))
    func readerPosition() async throws {
        let model = AppModel.shared
        model.startFixtureLibrary()
        for _ in 0..<40 where model.items.isEmpty { await settle(0.25) }
        model.searchText = ""; model.readerTheme = .automatic; model.place = .scope(.unread)
        await settle(0.5)

        func open() async throws -> (NSWindow, ReaderTextView) {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ReaderPane().environment(model).environment(\.textScale, 1))
            window.contentView?.layoutSubtreeIfNeeded()
            await settle(1)
            func find(_ view: NSView) -> ReaderTextView? { (view as? ReaderTextView) ?? view.subviews.lazy.compactMap(find).first }
            return (window, try #require(find(window.contentView!)))
        }

        let store = try #require(model.store)
        let entry = try #require(try store.allHighlights(matching: "", color: nil).max { $0.highlight.anchor.start < $1.highlight.anchor.start })
        model.selection = entry.highlight.linkId
        await settle(0.5)
        let (window, text) = try await open()
        #expect(text.visibleRect.minY == 0)
        window.setContentSize(NSSize(width: 480, height: 420))
        window.contentView?.layoutSubtreeIfNeeded()
        await settle(0.3)
        #expect(text.visibleRect.minY == 0, "Resizing must not scroll the header away")

        window.contentView = nil // Otherwise this reader answers the request below.
        model.show(highlight: entry)
        await settle(0.5)
        let (_, focused) = try await open()
        let storage = try #require(focused.textStorage)
        var rect = NSRect.zero
        storage.enumerateAttribute(.laterlyHighlight, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value as? Int64 == entry.highlight.id, let manager = focused.layoutManager, let container = focused.textContainer else { return }
            rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
                .offsetBy(dx: focused.textContainerOrigin.x, dy: focused.textContainerOrigin.y)
        }
        #expect(!rect.isEmpty && focused.visibleRect.intersects(rect), "\(rect) isn't in \(focused.visibleRect)")
    }

    /// Draws a view in a never-shown window (traffic lights included when titled) and writes it as a PNG.
    private func renderWindow(_ root: some View, size: CGSize, appearance: NSAppearance.Name, titled: Bool = true, to url: URL) async throws {
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = NSHostingView(rootView: root)
        // The frame is the given size, title bar included, as with a hidden-title-bar window.
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        await settle(1)
        window.contentView?.needsLayout = true
        window.contentView?.layoutSubtreeIfNeeded()
        await settle(1)
        try write(titled ? window.contentView!.superview! : window.contentView!, to: url)
    }

    /// Waits without holding the main actor, so the model's tasks and SwiftUI's updates can run.
    private func settle(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func write(_ view: NSView, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
