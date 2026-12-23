import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut: a key code and modifiers, shown as key caps.
struct Shortcut: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier flags
    var key: String

    static let defaultSaveTab = Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey), key: "L")

    var keys: [String] {
        var result: [String] = []
        if modifiers & UInt32(controlKey) != 0 { result.append("\u{2303}") }
        if modifiers & UInt32(optionKey) != 0 { result.append("\u{2325}") }
        if modifiers & UInt32(shiftKey) != 0 { result.append("\u{21E7}") }
        if modifiers & UInt32(cmdKey) != 0 { result.append("\u{2318}") }
        result.append(key)
        return result
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// From a key press in the shortcut recorder. Needs at least one of ⌘, ⌃ or ⌥.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        guard carbon & UInt32(cmdKey | controlKey | optionKey) != 0 else { return nil }
        let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard let first = characters.first, !characters.isEmpty else { return nil }
        let name: String = switch Int(event.keyCode) {
        case kVK_Space: "Space"
        case kVK_Return: "\u{21A9}"
        case kVK_Tab: "\u{21E5}"
        default: String(first)
        }
        self.init(keyCode: UInt32(event.keyCode), modifiers: carbon, key: name)
    }
}

/// A system-wide shortcut through the Carbon hot key API: it needs no Accessibility or Input Monitoring
/// permission, and macOS only tells Laterly when this exact combination is pressed.
final class HotKey {
    let shortcut: Shortcut
    private var reference: EventHotKeyRef?
    private let handler: @Sendable () -> Void
    nonisolated(unsafe) private static var handlers: [UInt32: @Sendable () -> Void] = [:]
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static var nextID: UInt32 = 1
    private let id: UInt32

    init?(shortcut: Shortcut, handler: @escaping @Sendable () -> Void) {
        self.shortcut = shortcut
        self.handler = handler
        id = HotKey.nextID
        HotKey.nextID += 1
        HotKey.installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C_54_52_59), id: id) // 'LTRY'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        reference = ref
        HotKey.handlers[id] = handler
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        HotKey.handlers[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            HotKey.handlers[hotKeyID.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }
}
