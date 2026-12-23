import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI

/// The menu bar panel: save a link fast, and see the last few saves.
struct QuickAddView: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void
    @State private var address = ""
    @State private var tags = ""
    @State private var problem: String?
    @State private var recent: [LinkSummary] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Save a Link").lfont(.display).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Space.s) {
                TextField("Address", text: $address, prompt: Text("Paste or type a web address"))
                    .onSubmit(save)
                    .paperField()
                    .accessibilityLabel("Web address")
                TextField("Tags", text: $tags, prompt: Text("Tags (optional)"))
                    .onSubmit(save)
                    .paperField()
                    .accessibilityLabel("Tags")
                if let problem { Text(problem).lfont(.caption).foregroundStyle(ColorRole.danger) }
            }
            HStack {
                Button("Open Laterly") {
                    close()
                    AppDelegate.shared?.showMainWindow()
                }
                Spacer()
                Button("Save") { save() }
                    .buttonStyle(.mainPill)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .buttonStyle(.pill)
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs + 2) {
                    Text("Recently Saved").lfont(.captionStrong).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                    ForEach(recent) { item in
                        HStack(spacing: Space.s) {
                            Text(item.title).lfont(.body).lineLimit(1)
                            Spacer(minLength: Space.xs)
                            Text(item.state == .ready ? item.displaySite : (item.state == .failed ? "Not fetched" : "Fetching"))
                                .lfont(.caption)
                                .foregroundStyle(item.state == .failed ? AnyShapeStyle(ColorRole.danger) : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Space.m)
                .background(PaperBackground(spread: 0.9))
                .padding(.top, Space.xs)
            }
        }
        .padding(Space.l)
        .frame(width: 360)
        .canvasSurface()
        .task {
            if let clip = NSPasteboard.general.string(forType: .string), LinkCleaner.parse(clip) != nil, address.isEmpty { address = clip }
            guard let store = model.store else { return }
            recent = await Task.detached { (try? store.summaries(filter: LibraryFilter(scope: .all), limit: 5)) ?? [] }.value
        }
    }

    private func save() {
        guard let url = LinkCleaner.parse(address) else {
            problem = "That isn't a web address."
            return
        }
        let list = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if model.save(url, tags: list, source: .menuBar, announce: false) != nil {
            HUD.show(text: "Saved to Laterly", glyph: .check)
            close()
        }
    }
}
