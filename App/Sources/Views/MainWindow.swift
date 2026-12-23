import AppKit
import LaterlyCore
import LaterlyStore
import MaclovingKit
import SwiftUI
import UniformTypeIdentifiers

/// The main window: one flat canvas with the sidebar's places on the left and the current screen (the library
/// with its reader, or Highlights) lying beside it as paper.
struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: Metrics.sidebarWidth)
            VStack(spacing: 0) {
                Group {
                    if model.place == .highlights {
                        HighlightsView()
                    } else {
                        LibraryScreen()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottom) { NoticeBanner() }
            .overlay { if dropTargeted { DropTargetOverlay() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .canvasSurface()
        .ignoresSafeArea()
        .containerBackground(for: .window) { ColorRole.canvas }
        .onDrop(of: [.url, .plainText, .text], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .sheet(isPresented: $model.showingSaveLink) { SaveLinkSheet() }
        .sheet(isPresented: $model.showingImport) { ImportSheet() }
        .sheet(isPresented: $model.showingExport) { ExportSheet() }
        .sheet(item: Binding(get: { model.editingTagsFor.map(IdentifiedID.init) }, set: { model.editingTagsFor = $0?.id })) { item in
            TagEditorSheet(linkId: item.id)
        }
        .alert("Laterly's library", isPresented: Binding(get: { model.libraryProblem != nil }, set: { if !$0 { model.libraryProblem = nil } })) {
            Button("OK") { model.libraryProblem = nil }
        } message: {
            Text(model.libraryProblem?.message ?? "")
        }
        .onAppear { model.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in model.undoManager = manager }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if url.isFileURL, url.pathExtension.lowercased() == "webloc" || url.pathExtension.lowercased() == "url" {
                            if let link = WeblocReader.link(in: url) { AppModel.shared.save(link, source: .drop) }
                        } else if url.isFileURL {
                            AppModel.shared.importFile(at: url)
                        } else {
                            AppModel.shared.saveLinks(in: url.absoluteString, source: .drop)
                        }
                    }
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                handled = true
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in AppModel.shared.saveLinks(in: text, source: .drop) }
                }
            }
        }
        return handled
    }
}

/// Shown over the screen while links are dragged over the window.
private struct DropTargetOverlay: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous)
            .strokeBorder(ColorRole.ink, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .padding(Space.s)
            .overlay {
                Label { Text("Drop to save").lfont(.headline) } icon: { GlyphView(.plus, size: 13, weight: .medium) }
                    .floatingPill()
            }
            .allowsHitTesting(false)
    }
}

struct IdentifiedID: Identifiable {
    let id: Int64
}

/// Reads the address from a .webloc or .url file dropped on the window.
enum WeblocReader {
    static func link(in file: URL) -> URL? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let string = plist["URL"] as? String {
            return URL(string: string)
        }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("URL=") {
            return URL(string: String(line.dropFirst(4)))
        }
        return nil
    }
}

/// Short confirmations and problems, floating at the bottom of the window.
struct NoticeBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = model.notice {
                HStack(spacing: Space.s) {
                    GlyphView(notice.kind == .problem ? .warning : (notice.kind == .success ? .check : .dot),
                              size: notice.kind == .info ? 7 : 13, weight: .semibold)
                        .foregroundStyle(notice.kind == .problem ? ColorRole.warning : (notice.kind == .success ? ColorRole.success : ColorRole.accent))
                    Text(notice.text)
                        .lfont(.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        model.notice = nil
                    } label: {
                        GlyphView(.close, size: 10, weight: .semibold).foregroundStyle(.secondary).frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss")
                }
                .padding(.vertical, Space.s)
                .floatingPill()
                .frame(maxWidth: 520)
                .padding(.bottom, Space.xl)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .id(notice.id)
            }
        }
        .animation(Motion.animation(Motion.standard, reduceMotion: reduceMotion), value: model.notice)
    }
}
