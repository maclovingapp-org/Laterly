import AppKit
import LaterlyCore
import LaterlyStore
import SwiftUI

// Shared controls: the top bar and its black pills, buttons, fields and sidebar rows.

// MARK: Window

/// An empty area that moves the window like a title bar does (double-click zooms). Only placed behind
/// non-interactive strips: the sidebar's top, the grip beside the first pill and empty top-bar space.
/// The window is never movable by its whole background, so drags inside content keep working.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: Top bar

/// The strip above the canvas: a pill at each end, the bare Save and Search controls in the middle.
struct TopBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: Metrics.barSpacing) { content }
            .padding(.trailing, Metrics.canvasMargin)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background(WindowDragArea())
    }
}

/// A capsule with a 1 pt edge, as two fills: stroking a capsule leaves marks where its caps meet its sides.
struct EdgedCapsule: View {
    let fill: Color
    let edge: Color

    var body: some View {
        Capsule().fill(edge).overlay(Capsule().fill(fill).padding(1))
    }
}

/// The black toolbar pill.
struct PillBackground: View {
    var body: some View {
        EdgedCapsule(fill: ColorRole.pill, edge: ColorRole.pillEdge)
            .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
    }
}

/// Related bar buttons in one black pill.
struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 4)
            .frame(height: Metrics.barControlHeight)
            .foregroundStyle(ColorRole.pillInk, ColorRole.pillIcon, ColorRole.pillIcon)
            .background(PillBackground())
    }
}

/// Six dots beside a pill. Drag them to move the window.
struct Grip: View {
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2, height: 2) } }
            }
        }
        .foregroundStyle(ColorRole.tertiaryLabel)
        .frame(width: 18, height: Metrics.barControlHeight)
        .background(WindowDragArea())
        .help("Drag to move the window")
        .accessibilityHidden(true)
    }
}

/// A symbol straight on the canvas, with no pill: Save Link.
struct BareIconButton: View {
    let glyph: Glyph
    let label: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            GlyphView(glyph, size: 17, weight: .medium)
                .foregroundStyle(ColorRole.ink)
                .frame(width: Metrics.barControlHeight, height: Metrics.barControlHeight)
                .background(Circle().fill(hovering ? ColorRole.hover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(label) (\(shortcut))")
        .accessibilityLabel(label)
    }
}

/// A button inside a pill: 28 pt tall, a lighter capsule under the pointer, symbol centred in its slot.
struct BarButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        BarButtonBody(configuration: configuration, isOn: isOn)
    }
}

private struct BarButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .lfont(.body, weight: .medium)
            .padding(.horizontal, 8)
            .frame(minWidth: 32, minHeight: Metrics.barControlHeight - 8)
            .opacity(isEnabled ? 1 : 0.35)
            .background {
                Capsule().fill(fill)
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }

    private var fill: Color {
        guard isEnabled else { return .clear }
        if configuration.isPressed || isOn { return ColorRole.pillHover.opacity(1.5) }
        if hovering { return ColorRole.pillHover }
        return .clear
    }
}

/// An icon-only bar button. Always has a spoken label and a tooltip (with its shortcut).
struct BarIconButton: View {
    let glyph: Glyph
    let label: String
    var shortcut: String?
    var isOn = false
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlyphView(glyph, size: 14)
                .foregroundStyle(tint ?? (isOn ? ColorRole.pillInk : ColorRole.pillIcon))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(BarButtonStyle(isOn: isOn))
        .help(shortcut.map { "\(label) (\($0))" } ?? label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A bar menu: a symbol plus a small chevron, in a bar group.
struct BarMenuLabel: View {
    let glyph: Glyph
    var text: String?

    var body: some View {
        HStack(spacing: 4) {
            GlyphView(glyph, size: 14)
            if let text { Text(text).lfont(.body, weight: .medium).lineLimit(1) }
            GlyphView(.chevronDown, size: 9, weight: .semibold)
        }
        .foregroundStyle(ColorRole.pillIcon)
    }
}

extension View {
    /// A menu in the top bar: the menu itself is the system's.
    func barMenuStyle() -> some View {
        menuStyle(.button).buttonStyle(BarButtonStyle()).menuIndicator(.hidden).fixedSize()
    }
}

/// The screen's search field: a bare magnifier and text on the canvas, on paper once it's in use. ⌘F focuses it through `focus`.
struct BarSearchField<Accessory: View>: View {
    @Binding var text: String
    let prompt: String
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}
    var onEscape: () -> Void = {}
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            GlyphView(.search, size: 15, weight: .medium).foregroundStyle(ColorRole.ink)
            TextField(text: $text, prompt: Text(prompt).foregroundStyle(ColorRole.secondaryLabel)) { Text("Search") }
                .textFieldStyle(.plain)
                .lfont(.body)
                .focused(focus)
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    text = ""
                    onEscape()
                    return .handled
                }
            if !text.isEmpty {
                accessory
                Button {
                    text = ""
                } label: {
                    GlyphView(.clear, size: 13).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Metrics.barControlHeight)
        .frame(minWidth: 150, idealWidth: 220, maxWidth: 240)
        .background { if focus.wrappedValue || !text.isEmpty { PaperBackground(radius: Metrics.barControlHeight / 2) } }
    }
}

extension BarSearchField where Accessory == EmptyView {
    init(text: Binding<String>, prompt: String, focus: FocusState<Bool>.Binding, onSubmit: @escaping () -> Void = {}, onEscape: @escaping () -> Void = {}) {
        self.init(text: text, prompt: prompt, focus: focus, onSubmit: onSubmit, onEscape: onEscape) { EmptyView() }
    }
}

// MARK: Sidebar rows

/// One row of the sidebar, straight on the canvas. The current one is a black pill. Shared by the main window and Settings.
struct SidebarRow<Icon: View>: View {
    let title: String
    var count: Int?
    let isSelected: Bool
    var subtitle: String?
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                    .font(.system(size: Metrics.sidebarIconSize))
                    .frame(width: Metrics.sidebarIconColumn, alignment: .center)
                Text(title)
                    .lfont(.body, weight: .medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let subtitle {
                    Text(subtitle)
                        .lfont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text(count.formatted())
                        .lfont(.captionStrong)
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? ColorRole.pillIcon : ColorRole.secondaryLabel)
                }
            }
            .foregroundStyle(isSelected ? ColorRole.pillInk : ColorRole.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: Metrics.sidebarRowHeight)
            .background {
                if isSelected { PillBackground() } else if hovering { Capsule().fill(ColorRole.hover) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        // Keep the button's own accessibility element: replacing it would drop its press action.
        .accessibilityLabel(title)
        .accessibilityValue(count.map { "\($0)" } ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A sidebar section heading: 11 pt semibold, secondary.
struct SidebarHeading: View {
    let text: String
    var body: some View {
        Text(text)
            .lfont(.captionStrong)
            .foregroundStyle(ColorRole.secondaryLabel)
            .padding(.horizontal, 10)
            .padding(.top, 18)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Content pieces

/// A tag on a card: its colour as a small paper square (paired with its name, so colour is never the only signal).
struct TagChip: View {
    let tag: TagRef

    var body: some View {
        HStack(spacing: 4) {
            TagSwatch(color: tag.color, size: 8)
            Text(tag.name).lfont(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tag \(tag.name)")
    }
}

struct TagSwatch: View {
    let color: TagColor
    var size: CGFloat = 12

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(color.color)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(-5))
            .shadow(color: .black.opacity(0.18), radius: 0.8, y: 0.5)
            .accessibilityHidden(true)
    }
}

/// "Today", "Yesterday", "13 Nov", "13 Nov 2025".
enum DateText {
    static func short(for date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Key caps for shortcuts shown in the interface.
struct KeyCaps: View {
    let keys: [String]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .lfont(.body, weight: .medium)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(PaperBackground(radius: 6))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

/// Explanatory text under a setting or in a sheet: 11 pt, secondary, wraps.
struct HelpText: View {
    let text: String
    var body: some View {
        Text(text).lfont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A small floating control over content (the highlight bars, notices): a black pill.
struct FloatingPill: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(ColorRole.pillInk, ColorRole.pillIcon, ColorRole.pillIcon)
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, Space.m)
            .frame(minHeight: Metrics.barControlHeight + 2)
            .background(PillBackground())
    }
}

extension View {
    func floatingPill() -> some View { modifier(FloatingPill()) }
}

// MARK: Buttons and fields

/// Text buttons: the main one is a black pill, the others are paper.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case main, paper }
    var kind: Kind = .paper

    func makeBody(configuration: Configuration) -> some View { PillButtonBody(configuration: configuration, kind: kind) }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PillButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .lfont(.headline)
            .lineLimit(1)
            .foregroundStyle(kind == .main ? ColorRole.pillInk : ColorRole.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 30)
            .background {
                if kind == .main {
                    PillBackground()
                } else {
                    EdgedCapsule(fill: ColorRole.paper, edge: ColorRole.separator)
                        .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                }
            }
            .overlay { Capsule().fill(hovering || configuration.isPressed ? (kind == .main ? ColorRole.pillHover : ColorRole.hover) : .clear).allowsHitTesting(false) }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .onHover { hovering = isEnabled && $0 }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var mainPill: PillButtonStyle { PillButtonStyle(kind: .main) }
}

/// A text field on a slip of paper.
struct PaperField: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
        content
            .textFieldStyle(.plain)
            .lfont(.body)
            .focused($focused)
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background(ColorRole.paper, in: shape)
            .overlay(shape.strokeBorder(focused ? ColorRole.accent : ColorRole.separator, lineWidth: focused ? 2 : 1))
    }
}

extension View {
    func paperField() -> some View { modifier(PaperField()) }
}

/// A field's permanent label above it.
struct Labelled<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).lfont(.captionStrong).foregroundStyle(ColorRole.secondaryLabel).accessibilityHidden(true)
            content
        }
    }
}
