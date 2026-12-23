import AppKit
import Carbon.HIToolbox

/// A key combination, stored as "keyCode:modifiers" (Carbon modifier bits), or "off".
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey | cmdKey))

    var stored: String { "\(keyCode):\(modifiers)" }

    init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

    /// Nil means off. A missing or unreadable value is the standard shortcut.
    static func load(_ raw: String?) -> Shortcut? {
        if raw == "off" { return nil }
        let p = (raw ?? "").split(separator: ":").compactMap { UInt32($0) }
        return p.count == 2 ? Shortcut(keyCode: p[0], modifiers: p[1]) : .standard
    }

    /// From a key press. Needs ⌘, ⌃ or ⌥: a bare key would be taken away from every other app.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        guard !f.intersection([.command, .control, .option]).isEmpty else { return nil }
        var m = 0
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(m))
    }

    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    private static func keyName(_ code: UInt32) -> String {
        let named: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
                                    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        if let n = named[Int(code)] { return n }
        // The character on the current keyboard layout.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, chars = [UniChar](repeating: 0, count: 4), n = 0
        let ok = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return ok == noErr && !s.isEmpty ? s : "key \(code)"
    }
}

/// One system-wide shortcut. Uses the hot key API, which needs no Accessibility permission.
@MainActor
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: Shortcut?
    /// Off while Settings records a new one, so pressing the current shortcut can be recorded too.
    var paused = false { didSet { if paused != oldValue { apply() } } }
    /// False when another app already has the shortcut.
    private(set) var works = true
    private let action: () -> Void

    init(action: @escaping () -> Void) { self.action = action }

    func set(_ shortcut: Shortcut?) {
        guard shortcut != current else { return }
        current = shortcut
        apply()
    }

    private func apply() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        works = true
        guard let current, !paused else { return }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
                let key = Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue()
                MainActor.assumeIsolated { key.action() }
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let status = RegisterEventHotKey(current.keyCode, current.modifiers, EventHotKeyID(signature: 0x54524947, id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        works = status == noErr
        TriageLog.write("shortcut \(current.label): \(works ? "on" : "unavailable (\(status))")")
    }
}

/// What a key does in the open card.
enum CardKey: Equatable {
    case up, down, left, right, open, details, approve, deny, dismiss, close

    /// Approve and deny need ⌘, so typing that lands in the card by mistake can't answer a request.
    static func from(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> CardKey? {
        let m = modifiers.intersection([.command, .control, .option, .shift])
        switch (Int(keyCode), m) {
        case (kVK_UpArrow, []): return .up
        case (kVK_DownArrow, []): return .down
        case (kVK_LeftArrow, []): return .left
        case (kVK_RightArrow, []): return .right
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): return .open
        case (kVK_Space, []): return .details
        case (kVK_Return, .command), (kVK_ANSI_KeypadEnter, .command): return .approve
        case (kVK_Delete, .command): return .deny
        case (kVK_Delete, []): return .dismiss
        case (kVK_Escape, []): return .close
        default: return nil
        }
    }
}
