import AppKit
import LaterlyCore
import SwiftUI

/// Every command in the menu bar, with its shortcut.
struct LaterlyCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = captureOpenWindow()
        CommandGroup(before: .windowList) {
            Button("Laterly") { openWindow(id: "main") }
                .keyboardShortcut("l", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("Save Link\u{2026}") { model.showingSaveLink = true }
                .keyboardShortcut("n")
            Button("Save Current Browser Tab") { Task { await BrowserTab.saveFrontTab() } }
            Divider()
            Button("Import\u{2026}") { model.showingImport = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Export\u{2026}") { model.showingExport = true }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandGroup(after: .textEditing) {
            Button("Find in Laterly") { model.focusSearchToken += 1 }
                .keyboardShortcut("f")
        }

        // The sidebar is always visible: no Show/Hide Sidebar item.
        CommandGroup(replacing: .sidebar) {}

        CommandGroup(after: .sidebar) {
            Picker("List", selection: Binding(get: { model.layout }, set: { model.layout = $0 })) {
                Text("Compact").tag(CardLayout.compact).keyboardShortcut("1", modifiers: [.option, .command])
                Text("Roomy").tag(CardLayout.roomy).keyboardShortcut("2", modifiers: [.option, .command])
            }
            Picker("Sort By", selection: Binding(get: { model.sort }, set: { model.sort = $0 })) {
                ForEach(ListSort.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Oldest or Shortest First", isOn: Binding(get: { model.ascending }, set: { model.ascending = $0 }))
            Divider()
            Button("Bigger Text") { model.readerSize = min(30, model.readerSize + 1) }
                .keyboardShortcut("+")
            Button("Smaller Text") { model.readerSize = max(13, model.readerSize - 1) }
                .keyboardShortcut("-")
            Button("Default Text Size") { model.readerSize = 18 }
                .keyboardShortcut("0")
            Picker("Reader Theme", selection: Binding(get: { model.readerTheme }, set: { model.readerTheme = $0 })) {
                ForEach(ReaderTheme.allCases) { Text($0.title).tag($0) }
            }
            Picker("Reader Width", selection: Binding(get: { model.readerWidth }, set: { model.readerWidth = $0 })) {
                ForEach(ReaderWidth.allCases) { Text($0.title).tag($0) }
            }
            Picker("Typeface", selection: Binding(get: { model.readerTypeface }, set: { model.readerTypeface = $0 })) {
                ForEach(ReaderTypeface.allCases) { Text($0.title).tag($0) }
            }
            Divider()
        }

        CommandMenu("Go") {
            Button("Unread") { model.place = .scope(.unread) }.keyboardShortcut("1")
            Button("Starred") { model.place = .scope(.starred) }.keyboardShortcut("2")
            Button("All Links") { model.place = .scope(.all) }.keyboardShortcut("3")
            Button("Archive") { model.place = .scope(.archive) }.keyboardShortcut("4")
            Button("Highlights") { model.place = .highlights }.keyboardShortcut("5")
            Button("Needs Attention") { model.place = .scope(.needsAttention) }.keyboardShortcut("6")
            Divider()
            Button("Next Link") { model.selectNeighbour(1) }.keyboardShortcut("]")
            Button("Previous Link") { model.selectNeighbour(-1) }.keyboardShortcut("[")
            Button("Back to the List") { model.focusListToken += 1 }.keyboardShortcut("l", modifiers: [.command, .option])
        }

        CommandMenu("Link") {
            let id = model.selection
            let summary = id.flatMap { model.summary($0) }
            Button("Open Original in Browser") { if let id { model.openOriginal(id) } }
                .keyboardShortcut("o")
                .disabled(id == nil)
            Button("Copy Link") { if let id { model.copyLink(id) } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(id == nil)
            Divider()
            Button(summary?.isStarred == true ? "Unstar" : "Star") { if let id { model.toggleStar(id) } }
                .keyboardShortcut("d")
                .disabled(id == nil)
            Button(summary?.isArchived == true ? "Move to Unread" : "Archive") { if let id { model.toggleArchive(id) } }
                .keyboardShortcut("e")
                .disabled(id == nil)
            Button(summary?.isRead == true ? "Mark as New" : "Mark as Opened") { if let id { model.toggleRead(id) } }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(id == nil)
            Button("Edit Tags\u{2026}") { model.editingTagsFor = id }
                .keyboardShortcut("t")
                .disabled(id == nil)
            Divider()
            Menu("Highlight Selection") {
                ForEach(HighlightColor.allCases, id: \.self) { color in
                    Button(color.name) { model.highlightSelection(color: color) }
                }
            }
            .disabled(model.readerSelection == nil)
            Button("Highlight Selection") { model.highlightSelection() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(model.readerSelection == nil)
            Button("Highlight and Add Note") { model.highlightSelection(withNote: true) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.readerSelection == nil)
            Divider()
            Button("Fetch Again") { if let id { model.refetch(id) } }
                .keyboardShortcut("r")
                .disabled(id == nil)
            Button("Try All Failed Links Again") { model.retryAllFailed() }
                .disabled(model.counts.needsAttention == 0)
            Divider()
            Button("Delete") { if let id { model.delete(id) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(id == nil)
        }
    }
}

extension LaterlyCommands {
    private func captureOpenWindow() {
        let action = openWindow
        model.openMainWindow = { action(id: "main") }
    }
}

extension AppModel {
    func selectNeighbour(_ step: Int) {
        guard !items.isEmpty else { return }
        guard let current = selection, let index = items.firstIndex(where: { $0.id == current }) else {
            selection = items.first?.id
            return
        }
        let next = min(max(index + step, 0), items.count - 1)
        selection = items[next].id
    }
}
