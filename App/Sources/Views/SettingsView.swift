import AppKit
import LaterlyCore
import MaclovingKit
import MaclovingOnboarding
import SwiftUI

/// Settings: a persistent category sidebar with a working search field on the canvas, and the chosen page's
/// native controls on a sheet of paper.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general = "General", saving = "Saving", reading = "Reading", library = "Library"
        var id: String { rawValue }
        var glyph: Glyph {
            switch self {
            case .general: .gear
            case .saving: .bookmark
            case .reading: .textSize
            case .library: .library
            }
        }
    }

    /// Every setting search can reach: its words, and the page it's on.
    struct SearchItem: Identifiable, Hashable {
        let title: String
        let section: Section
        var keywords: String = ""
        var id: String { section.rawValue + title }
    }

    static let searchItems: [SearchItem] = [
        SearchItem(title: "Show in the menu bar", section: .general, keywords: "menu bar icon status item drop"),
        SearchItem(title: "Open at login", section: .general, keywords: "login launch start startup"),
        SearchItem(title: "Text size", section: .general, keywords: "interface larger font scale"),
        SearchItem(title: "Show Welcome", section: .general, keywords: "onboarding introduction welcome"),
        SearchItem(title: "Save the front browser tab", section: .saving, keywords: "shortcut hot key keyboard safari chrome arc"),
        SearchItem(title: "Browser permission", section: .saving, keywords: "automation permission apple events privacy"),
        SearchItem(title: "Other ways to save", section: .saving, keywords: "share menu paste drop shortcuts laterly://"),
        SearchItem(title: "Typeface", section: .reading, keywords: "font bitter charter georgia assistant"),
        SearchItem(title: "Reader text size", section: .reading, keywords: "size bigger smaller points"),
        SearchItem(title: "Column width", section: .reading, keywords: "width narrow medium wide"),
        SearchItem(title: "Page colour", section: .reading, keywords: "theme paper manila night dark color"),
        SearchItem(title: "Picture storage limit", section: .library, keywords: "images cache pictures storage disk"),
        SearchItem(title: "Import and export", section: .library, keywords: "pocket instapaper raindrop bookmarks html markdown csv"),
        SearchItem(title: "Library location", section: .library, keywords: "folder finder where data"),
    ]

    @Environment(AppModel.self) private var model
    @State private var section: Section
    @State private var query = ""

    init(section: Section = .general) {
        _section = State(initialValue: section)
    }

    private var results: [SearchItem] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return [] }
        return Self.searchItems.filter { item in
            item.title.localizedCaseInsensitiveContains(words) || item.keywords.localizedCaseInsensitiveContains(words)
                || item.section.rawValue.localizedCaseInsensitiveContains(words)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
            VStack(alignment: .leading, spacing: 0) {
                Text(section.rawValue)
                    .lfont(.display)
                    .padding(.horizontal, Space.xl)
                    .padding(.top, Space.xl)
                    .accessibilityAddTraits(.isHeader)
                Form {
                    switch section {
                    case .general: GeneralSettings()
                    case .saving: SavingSettings()
                    case .reading: ReadingSettings()
                    case .library: LibrarySettings()
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .foregroundStyle(Color.primary) // System text levels inside the native form.
                .buttonStyle(.pill)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
            .background(PaperBackground(radius: Radius.sheet, spread: 0.7))
            .padding([.vertical, .trailing], Metrics.canvasMargin)
            .padding(.leading, Space.s)
        }
        .frame(width: 760)
        .frame(minHeight: 540, idealHeight: 540, maxHeight: .infinity)
        .canvasSurface()
        .ignoresSafeArea()
        .containerBackground(for: .window) { ColorRole.canvas }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            SettingsSearchField(text: $query, onSubmit: {
                if let first = results.first { section = first.section }
            })
            .padding(.horizontal, Metrics.sidebarSideInset)
            .padding(.top, 44)
            .padding(.bottom, Space.s)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(Section.allCases) { item in
                            SidebarRow(title: item.rawValue, isSelected: section == item) {
                                GlyphView(item.glyph, size: Metrics.sidebarIconSize, weight: .medium)
                            } action: {
                                section = item
                            }
                        }
                    } else if results.isEmpty {
                        Text("No Results for \u{201C}\(query)\u{201D}")
                            .lfont(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, Space.s)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(results) { item in
                            SidebarRow(title: item.title, isSelected: false) {
                                GlyphView(item.section.glyph, size: Metrics.sidebarIconSize, weight: .medium)
                            } action: {
                                section = item.section
                            }
                            .help("\(item.section.rawValue) \u{203A} \(item.title)")
                        }
                    }
                }
                .padding(.horizontal, Metrics.sidebarSideInset)
                .padding(.bottom, Space.m)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) { WindowDragArea().frame(height: 36) }
    }
}

/// The native search field under the traffic lights. Escape clears it (AppKit's behaviour); Return goes to
/// the first result.
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.setAccessibilityLabel("Search settings")
        field.controlSize = .regular
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SettingsSearchField
        init(parent: SettingsSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showMenuBarIcon") private var showMenuBarIcon = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginProblem: String?

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle(isOn: $showMenuBarIcon) {
                Text("Show Laterly in the menu bar")
                Text("Click the icon to save a link, or drop links onto it. With it on, Laterly keeps running when you close the window.")
            }
            Toggle("Open at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        try LaunchAtLogin.set(enabled)
                        loginProblem = LaunchAtLogin.needsApproval ? "Approve Laterly in System Settings \u{203A} General \u{203A} Login Items." : nil
                    } catch {
                        loginProblem = "macOS didn't allow it: \(error.localizedDescription)"
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                }
            if let loginProblem {
                Label { Text(loginProblem).lfont(.caption) } icon: { GlyphView(.warning, size: 11) }
                    .foregroundStyle(ColorRole.warning)
            }
        }
        Section {
            Picker(selection: $model.textScale) {
                Text("Default").tag(1.0)
                Text("Large").tag(1.12)
                Text("Larger").tag(1.25)
            } label: {
                Text("Text size")
                Text("Makes the list, sidebar and controls larger. The reader has its own size under Reading.")
            }
            .pickerStyle(.segmented)
        }
        Section {
            LabeledContent {
                Button("Show Welcome") { MaclovingOnboarding.show(style: Onboarding.style, pages: Onboarding.pages) }
            } label: {
                Text("Welcome")
                Text("See the short introduction to Laterly again.")
            }
        }
    }
}

struct SavingSettings: View {
    @State private var shortcut = Preferences.saveTabShortcut
    @State private var recording = false
    @State private var permission: [String: BrowserTab.Permission] = [:]

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: Space.s) {
                    if let shortcut { KeyCaps(keys: shortcut.keys) } else { Text("Off").foregroundStyle(.secondary) }
                    ShortcutRecorder(shortcut: $shortcut, recording: $recording)
                    if shortcut != nil {
                        Button("Turn Off") { shortcut = nil; Preferences.saveTabShortcut = nil }
                    }
                }
            } label: {
                Text("Save the front browser tab")
                Text("Works from any app in Safari, Chrome, Arc, Brave, Edge, Vivaldi, Opera or Orion. Firefox doesn't share its tabs: use its Share menu instead.")
            }
        }
        Section {
            ForEach(BrowserTab.browsers.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }, id: \.bundleID) { browser in
                LabeledContent(browser.name) { status(permission[browser.bundleID] ?? .notAsked) }
            }
            LabeledContent {
                Button("Open Automation Settings") { NSWorkspace.shared.open(BrowserTab.automationSettingsURL) }
            } label: {
                Text("Privacy & Security")
                Text("Change a browser's permission in System Settings.")
            }
        } header: {
            Text("Permission to ask your browser")
        } footer: {
            HelpText(text: "The first time you use the shortcut in a browser, macOS asks whether Laterly may ask that browser for its tab's address. Laterly reads nothing else.")
        }
        .task {
            // Live status, refreshed while the page is open.
            while !Task.isCancelled {
                var result: [String: BrowserTab.Permission] = [:]
                for browser in BrowserTab.browsers { result[browser.bundleID] = BrowserTab.permission(for: browser.bundleID) }
                permission = result
                try? await Task.sleep(for: .seconds(2))
            }
        }
        Section("Other ways to save") {
            Text("Share \u{203A} Laterly in any browser or app. Paste or drop links on the window or the menu bar icon. Shortcuts has a Save Link to Laterly action, and laterly://save?url=\u{2026} links work from anywhere.")
                .lfont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func status(_ value: BrowserTab.Permission) -> some View {
        switch value {
        case .granted: Label { Text("Allowed") } icon: { GlyphView(.check, size: 11, weight: .semibold) }.foregroundStyle(ColorRole.success)
        case .denied: Label { Text("Not allowed") } icon: { GlyphView(.close, size: 11, weight: .semibold) }.foregroundStyle(ColorRole.danger)
        case .notAsked: Text("Not asked yet").foregroundStyle(.secondary)
        case .notRunning: Text("Open it to check").foregroundStyle(.secondary)
        }
    }
}

/// Records a new shortcut: click, then press the keys.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @Binding var recording: Bool
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press the keys\u{2026}" : "Change\u{2026}") {
            recording ? stop() : start()
        }
        .buttonStyle(recording ? .mainPill : .pill)
        .onDisappear { stop() }
        .accessibilityHint("Then press a key with Command, Control or Option")
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            if let new = Shortcut(event: event) {
                shortcut = new
                Preferences.saveTabShortcut = new
                stop()
                return nil
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

struct ReadingSettings: View {
    var body: some View {
        Section {
            ReaderControls()
        } footer: {
            HelpText(text: "These also change from the Reading Settings button above any article, and with \u{2318}+ and \u{2318}\u{2212}.")
        }
    }
}

struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @State private var imageBytes: Int?

    var body: some View {
        @Bindable var model = model
        Section {
            Picker(selection: $model.imageCacheLimitMB) {
                Text("500 MB").tag(500)
                Text("1 GB").tag(1024)
                Text("2 GB").tag(2048)
                Text("5 GB").tag(5120)
            } label: {
                Text("Picture storage limit")
                Text(imageBytes.map { "Using \(ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)). Over the limit, Laterly removes pictures from archived articles first, then the ones you read longest ago. The text always stays." }
                     ?? "Over the limit, Laterly removes pictures from archived articles first. The text always stays.")
            }
        }
        .task(id: model.imageCacheLimitMB) {
            guard let store = model.store else { return }
            imageBytes = await Task.detached { try? store.totalImageBytes() }.value
        }
        Section {
            LabeledContent {
                HStack(spacing: Space.s) {
                    Button("Import\u{2026}") { model.showingImport = true; NSApp.keyWindow?.close() }
                    Button("Export\u{2026}") { model.showingExport = true; NSApp.keyWindow?.close() }
                }
            } label: {
                Text("Import and export")
                Text("From Pocket, Instapaper, Raindrop and browser bookmarks; to HTML, Markdown, CSV and bookmarks.")
            }
        }
        Section {
            LabeledContent {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.paths.root]) }
            } label: {
                Text("Library location")
                Text(model.paths.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .textSelection(.enabled)
                    .truncationMode(.middle)
                    .help(model.paths.root.path)
            }
        } footer: {
            HelpText(text: "Everything stays on this Mac. Laterly only connects to the pages you save, and to macloving.app for updates.")
        }
    }
}
