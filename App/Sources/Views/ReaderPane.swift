import AppKit
import LaterlyCore
import LaterlyStore
import PDFKit
import SwiftUI

/// The right column: the article, as the top sheet of a loose stack.
struct ReaderPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.textScale) private var textScale
    @State private var activeHighlight: Int64?
    @State private var noteDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.readerSelection != nil {
                    SelectionBar()
                        .padding(.bottom, Space.xl)
                        .transition(.opacity)
                } else if let id = activeHighlight, let highlight = model.detail?.highlights.first(where: { $0.id == id }) {
                    HighlightBar(highlight: highlight, onNote: { beginNote(highlight) }, onClose: { activeHighlight = nil })
                        .padding(.bottom, Space.xl)
                        .transition(.opacity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .background(PaperBackground(radius: Radius.sheet, fill: model.readerTheme.page.color, spread: 0.7))
        .modifier(OptionalColorScheme(scheme: scheme))
        .onChange(of: model.selection) { _, _ in activeHighlight = nil }
        .onChange(of: model.editingNoteFor) { _, id in
            if let id, let highlight = model.detail?.highlights.first(where: { $0.id == id }) { beginNote(highlight) }
        }
        .sheet(item: Binding(get: { model.editingNoteFor.map(IdentifiedID.init) }, set: { model.editingNoteFor = $0?.id })) { item in
            NoteSheet(text: $noteDraft) {
                if let highlight = model.detail?.highlights.first(where: { $0.id == item.id }) {
                    model.setHighlightNote(highlight, noteDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                model.editingNoteFor = nil
            } cancel: {
                model.editingNoteFor = nil
            }
        }
    }

    private var scheme: ColorScheme? {
        switch model.readerTheme {
        case .automatic: nil
        case .paper, .manila: .light
        case .night: .dark
        }
    }

    private func beginNote(_ highlight: Highlight) {
        noteDraft = highlight.note ?? ""
        if model.editingNoteFor != highlight.id { model.editingNoteFor = highlight.id }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let detail = model.detail {
            switch (detail.summary.state, detail.summary.kind) {
            case (.pending, _), (.fetching, _):
                StatePage(detail: detail, title: "Fetching the page", message: "Laterly is downloading a clean copy. It's usually ready in a few seconds.",
                          busy: true, actions: [])
            case (.failed, _):
                StatePage(detail: detail, title: "This page wasn't fetched",
                          message: (detail.summary.failureReason ?? "The fetch failed.") + " The link is saved, and Laterly tries again later.",
                          actions: [.tryAgain, .openOriginal])
            case (.gone, _):
                StatePage(detail: detail, title: "The page is gone",
                          message: (detail.summary.failureReason ?? "The site says the page no longer exists.") + " Laterly keeps the link.",
                          actions: [.openOriginal, .tryAgain])
            case (.ready, .pdf):
                if let file = detail.documentFile {
                    PDFReader(url: model.documentURL(file))
                } else {
                    StatePage(detail: detail, title: "The PDF isn't stored", message: "Fetch it again to keep a copy.", actions: [.tryAgain, .openOriginal])
                }
            case (.ready, .video):
                VideoPage(detail: detail)
            default:
                if let problem = detail.contentProblem {
                    StatePage(detail: detail, title: problem == .damaged ? "The stored copy is damaged" : "Saved by a newer Laterly",
                              message: problem == .damaged ? "Fetch the page again to replace it. Highlights are kept." : "Update Laterly to read this article. Nothing was changed.",
                              actions: problem == .damaged ? [.tryAgain, .openOriginal] : [.openOriginal])
                } else if detail.summary.completeness == .titleOnly || (detail.content?.isEmpty ?? true) {
                    StatePage(detail: detail, title: "Only the title and link were kept",
                              message: "This page had no article Laterly could keep. It may need you to sign in, or it isn't an article. Open the original to read it.",
                              actions: [.openOriginal, .tryAgain], excerpt: detail.summary.excerpt)
                } else {
                    article(detail)
                }
            }
        } else if model.selection != nil {
            Color.clear
        } else {
            NothingSelected()
        }
    }

    private func article(_ detail: LinkDetail) -> some View {
        let style = ArticleRenderer.Style(typeface: model.readerTypeface, size: CGFloat(model.readerSize) * textScale,
                                          theme: model.readerTheme, columnWidth: model.readerWidth.points * CGFloat(model.readerSize) / 18 * textScale)
        let summary = detail.summary
        var facts: [String] = []
        if let author = summary.author { facts.append(author) }
        facts.append(summary.displaySite)
        if let published = summary.publishedAt { facts.append(published.formatted(date: .abbreviated, time: .omitted)) }
        if let minutes = summary.readingMinutes { facts.append("\(minutes) min read") }
        let notice: String? = summary.completeness == .partial
            ? "This is only the opening. The rest of the page is behind a sign-in or a subscription, so Laterly couldn't keep it."
            : nil
        let key = [String(summary.id), summary.title, String(detail.highlights.hashValue), String(detail.images.count),
                   model.readerTypeface.rawValue, String(model.readerSize), model.readerTheme.rawValue, model.readerWidth.rawValue,
                   String(Double(textScale)), String(summary.completeness?.rawValue ?? "")].joined(separator: "|")
        return ArticleTextView(
            detail: detail, renderKey: key, style: style, header: (summary.title, facts.joined(separator: "  \u{00B7}  "), notice),
            onSelection: { range, text in
                model.readerCanonicalText = text
                if model.readerSelection != range { model.readerSelection = range }
                if range != nil { activeHighlight = nil }
            },
            onHighlightClick: { id in activeHighlight = id },
            onProgress: { progress in model.setProgress(summary.id, progress) },
            focusHighlight: model.pendingHighlightFocus,
            onFocusedHighlight: { model.pendingHighlightFocus = nil }
        )
        .accessibilityLabel("Article: \(summary.title)")
    }
}

/// Shown when no link is selected: centred in the reader pane.
struct NothingSelected: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Space.s) {
            GlyphView(.reader, size: 28)
                .foregroundStyle(.secondary)
                .padding(.bottom, Space.xs)
            Text(model.items.isEmpty ? "Nothing to read yet" : "Choose a link to read it")
                .lfont(.display)
                .foregroundStyle(model.readerTheme.ink.color)
            Text(model.items.isEmpty ? "Saved articles open here, clean and readable offline." : "Use \u{2191} and \u{2193} to move through the list, Return to start reading, and Escape to come back.")
                .lfont(.body)
                .foregroundStyle(model.readerTheme.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 320)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Fetching, failed, gone, link-only and other states, with the actions that make sense.
struct StatePage: View {
    enum Action { case tryAgain, openOriginal }

    @Environment(AppModel.self) private var model
    let detail: LinkDetail
    let title: String
    let message: String
    var busy = false
    let actions: [Action]
    var excerpt: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text(detail.summary.title)
                    .font(Font(model.readerTypeface.font(size: 30, weight: 700)))
                    .tracking(model.readerTypeface.titleTracking(size: 30))
                    .foregroundStyle(model.readerTheme.ink.color)
                    .textSelection(.enabled)
                Text(detail.summary.url)
                    .lfont(.body)
                    .foregroundStyle(model.readerTheme.ink2.color)
                    .textSelection(.enabled)
                    .lineLimit(2)
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        GlyphView(busy ? .refresh : .warning, size: 14, weight: .medium)
                            .foregroundStyle(busy ? ColorRole.accent : ColorRole.warning)
                        Text(title).lfont(.headline).foregroundStyle(model.readerTheme.ink.color)
                    }
                    Text(message)
                        .lfont(.body)
                        .foregroundStyle(model.readerTheme.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if busy {
                        ProgressView().progressViewStyle(.linear).frame(maxWidth: 240).padding(.top, Space.xs)
                    }
                    HStack(spacing: Space.s) {
                        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                            switch action {
                            case .tryAgain:
                                Button("Try Again") { model.refetch(detail.summary.id) }
                            case .openOriginal:
                                Button("Open Original in Browser") { model.openOriginal(detail.summary.id) }
                            }
                        }
                    }
                    .buttonStyle(.pill)
                    .padding(.top, actions.isEmpty ? 0 : Space.xs)
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ColorRole.panel, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                if let excerpt, !excerpt.isEmpty {
                    Text(excerpt)
                        .font(Font(model.readerTypeface.font(size: 17)))
                        .foregroundStyle(model.readerTheme.ink.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A saved video: its picture, description and a button to watch it in the browser.
struct VideoPage: View {
    @Environment(AppModel.self) private var model
    let detail: LinkDetail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text(detail.summary.title)
                    .font(Font(model.readerTypeface.font(size: 30, weight: 700)))
                    .tracking(model.readerTypeface.titleTracking(size: 30))
                    .foregroundStyle(model.readerTheme.ink.color)
                    .textSelection(.enabled)
                HStack(spacing: Space.s) {
                    Text([detail.summary.author, detail.summary.displaySite].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    if let seconds = detail.videoDuration {
                        Text("\u{00B7} " + Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    }
                }
                .lfont(.body)
                .foregroundStyle(model.readerTheme.ink2.color)
                Button {
                    model.openOriginal(detail.summary.id)
                } label: {
                    ZStack {
                        if let file = detail.summary.leadImageFile {
                            Thumbnail(url: model.imageURL(file)).aspectRatio(16 / 9, contentMode: .fit)
                        } else {
                            ColorRole.hover.aspectRatio(16 / 9, contentMode: .fit)
                        }
                        GlyphView(.play, size: 44)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.4), radius: 6)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Watch in browser")
                if let excerpt = detail.content?.plainText.nilIfBlank ?? detail.summary.excerpt {
                    Text(excerpt)
                        .font(Font(model.readerTypeface.font(size: 17)))
                        .foregroundStyle(model.readerTheme.ink.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Watch in Browser") { model.openOriginal(detail.summary.id) }
                    .buttonStyle(.pill)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}

/// A stored PDF, shown with PDFKit.
struct PDFReader: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = ReaderTheme.automatic.page.nsColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
}

/// One colour button in the floating highlight bars.
private struct SwatchButton: View {
    let color: HighlightColor
    let isCurrent: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Sticky.color(color))
                .frame(width: 16, height: 16)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary, lineWidth: isCurrent ? 2 : 0).padding(-4))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// Floats over the page while text is selected: one click highlights in a colour.
struct SelectionBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("Highlight").lfont(.body, weight: .medium).foregroundStyle(.primary).padding(.trailing, Space.xs)
            ForEach(HighlightColor.allCases, id: \.self) { color in
                SwatchButton(color: color, isCurrent: color == model.lastHighlightColor, label: "Highlight \(color.name)") {
                    model.highlightSelection(color: color)
                }
            }
            Divider().frame(height: 18).padding(.horizontal, Space.xs)
            Button {
                model.highlightSelection(withNote: true)
            } label: {
                Label { Text("Add Note") } icon: { GlyphView(.note, size: 13, weight: .medium) }
            }
            .buttonStyle(BarButtonStyle())
            .help("Highlight and add a note (\u{21E7}\u{2318}N)")
        }
        .floatingPill()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Highlight the selection")
    }
}

/// Floats over the page after clicking a highlight: change its colour, edit its note, remove it.
struct HighlightBar: View {
    @Environment(AppModel.self) private var model
    let highlight: Highlight
    let onNote: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(HighlightColor.allCases, id: \.self) { color in
                SwatchButton(color: color, isCurrent: color == highlight.color, label: color.name) {
                    model.setHighlightColor(highlight, color)
                }
            }
            Divider().frame(height: 18).padding(.horizontal, Space.xs)
            Button(highlight.note == nil ? "Add Note" : "Edit Note", action: onNote)
                .buttonStyle(BarButtonStyle())
            Button("Remove") {
                model.deleteHighlight(highlight)
                onClose()
            }
            .buttonStyle(BarButtonStyle())
            Button(action: onClose) {
                GlyphView(.close, size: 11, weight: .semibold).foregroundStyle(.secondary).frame(width: 14, height: 14)
            }
            .buttonStyle(BarButtonStyle())
            .help("Close")
            .accessibilityLabel("Close")
        }
        .floatingPill()
        .onKeyPress(.escape) { onClose(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Highlight")
    }
}

struct NoteSheet: View {
    @Binding var text: String
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        SheetFrame(title: "Note", width: 420) {
            VStack(alignment: .leading, spacing: Space.s) {
                // A peach sticky note to write on.
                TextEditor(text: $text)
                    .lfont(.title3, weight: .medium)
                    .foregroundStyle(Sticky.writing)
                    .scrollContentBackground(.hidden)
                    .padding(Space.m)
                    .frame(height: 150)
                    .background(PaperBackground(radius: 8, fill: Sticky.color(.pink), lifted: true))
                    .environment(\.colorScheme, .light)
                    .focused($focused)
                    .accessibilityLabel("Note")
                HelpText(text: "Notes are searchable and exported with the highlight.")
            }
        } buttons: {
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            Button("Save", action: save).buttonStyle(.mainPill).keyboardShortcut(.defaultAction)
        }
        .onAppear { focused = true }
    }
}

/// Typeface, size, width and theme for the reader, with native controls. Used in the top bar's popover
/// and in Settings › Reading.
struct ReaderControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("Typeface", selection: $model.readerTypeface) {
            ForEach(ReaderTypeface.allCases) { Text($0.title).tag($0) }
        }
        LabeledContent("Size") {
            HStack(spacing: Space.s) {
                Slider(value: $model.readerSize, in: 13...30, step: 1) { Text("Size") }
                    .labelsHidden()
                    .frame(minWidth: 120)
                Text("\(Int(model.readerSize)) pt")
                    .lfont(.body)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
                Stepper("Size", value: $model.readerSize, in: 13...30, step: 1).labelsHidden()
            }
        }
        .accessibilityValue("\(Int(model.readerSize)) points")
        Picker("Width", selection: $model.readerWidth) {
            ForEach(ReaderWidth.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        Picker("Page", selection: $model.readerTheme) {
            ForEach(ReaderTheme.allCases) { Text($0 == .automatic ? "Auto" : $0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// The reading settings popover.
struct ReaderSettingsPanel: View {
    var body: some View {
        Form {
            ReaderControls()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .foregroundStyle(Color.primary)
        .tint(ColorRole.accent)
        .presentationBackground(ColorRole.paper)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Applies a colour scheme only when the reader theme fixes one.
struct OptionalColorScheme: ViewModifier {
    let scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}
