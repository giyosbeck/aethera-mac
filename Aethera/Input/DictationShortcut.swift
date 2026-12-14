import Carbon.HIToolbox
import Foundation

/// Which key dictates (owner 2026-12-14, plan v3 Q4). One at a time.
enum DictationKeyMode: String, CaseIterable, Identifiable, Sendable {
    /// Hold fn, speak, let go (the default).
    case fnHold
    /// Hold fn, or tap it twice for hands-free: fn again finishes, Esc cancels.
    case fnDoubleTap
    /// The user's own key (`DictationShortcut`), working like fn: hold, or tap twice for hands-free.
    case custom

    var id: Self { self }

    var title: String {
        switch self {
        case .fnHold: String(localized: "Hold fn")
        case .fnDoubleTap: String(localized: "Hold fn, or tap it twice for hands-free")
        case .custom: String(localized: "Your own key")
        }
    }

    /// Two quick taps lock listening on (DictationKeyLogic.handsFree).
    var handsFree: Bool { self != .fnHold }
}

/// The user's own dictation key: one modifier alone (right ⌥, right ⌘ or right ⌃ — the left ones are in every
/// shortcut) or a shortcut (⌃, ⌥ or ⌘ with a key, or an F-key alone). Esc and ⌃⌘V are taken.
struct DictationShortcut: Codable, Equatable, Sendable {
    /// A virtual key code (kVK_…).
    let keyCode: Int
    /// Carbon modifier flags (cmdKey | optionKey…); 0 for a modifier alone or an F-key.
    let modifiers: Int
    /// The key is a modifier pressed on its own.
    let modifierOnly: Bool
    /// How it is shown: "Right ⌥", "⌃⌥D", "F5".
    let label: String

    /// Right-hand modifiers that may dictate alone, and the device flag (NX_DEVICE…KEYMASK) that says it is down.
    static let loneModifiers: [Int: (flag: UInt, label: String)] = [
        kVK_RightOption: (0x40, "⌥"), kVK_RightCommand: (0x10, "⌘"), kVK_RightControl: (0x2000, "⌃"),
    ]

    /// F-keys by key code (their codes are not in F-number order).
    static let functionKeys: [Int: Int] = [
        kVK_F1: 1, kVK_F2: 2, kVK_F3: 3, kVK_F4: 4, kVK_F5: 5, kVK_F6: 6, kVK_F7: 7, kVK_F8: 8, kVK_F9: 9,
        kVK_F10: 10, kVK_F11: 11, kVK_F12: 12, kVK_F13: 13, kVK_F14: 14, kVK_F15: 15, kVK_F16: 16, kVK_F17: 17,
        kVK_F18: 18, kVK_F19: 19, kVK_F20: 20,
    ]

    /// A modifier pressed and released alone; nil when it is not one of `loneModifiers`.
    static func modifier(keyCode: Int) -> DictationShortcut? {
        guard let m = loneModifiers[keyCode] else { return nil }
        return DictationShortcut(keyCode: keyCode, modifiers: 0, modifierOnly: true,
                                 label: String(localized: "Right \(m.label)"))
    }

    /// A key with modifiers (Carbon flags), `key` the character it types ("d"). Nil when it can't dictate: Esc,
    /// ⌃⌘V, a plain key or one with ⇧ only (that types text) — an F-key alone is fine.
    static func shortcut(keyCode: Int, modifiers: Int, key: String) -> DictationShortcut? {
        let mods = modifiers & (controlKey | optionKey | cmdKey | shiftKey)
        guard keyCode != kVK_Escape, !(keyCode == kVK_ANSI_V && mods == controlKey | cmdKey) else { return nil }
        let fKey = functionKeys[keyCode]
        guard fKey != nil || mods & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { mods & $0.0 != 0 }.map(\.1).joined()
        let name = fKey.map { "F\($0)" } ?? key.uppercased()
        guard !name.isEmpty else { return nil }
        return DictationShortcut(keyCode: keyCode, modifiers: mods, modifierOnly: false, label: symbols + name)
    }

    /// For a modifier alone: whether a flagsChanged event for `keyCode` with these raw flags means it went down.
    func isDown(eventKeyCode: Int, flags: UInt) -> Bool? {
        guard modifierOnly, eventKeyCode == keyCode, let m = Self.loneModifiers[keyCode] else { return nil }
        return flags & m.flag != 0
    }
}
