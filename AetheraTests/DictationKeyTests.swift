import Carbon.HIToolbox
import Foundation
import Testing
@testable import Aethera

/// The dictation key (owner 2026-12-14): hold fn, fn with a double tap, or the user's own key that works like fn.
@Suite("Dictation key")
struct DictationKeyTests {
    @Test("Only keys that can't type text or clash become the dictation key: Esc and ⌃⌘V are taken, a plain letter types")
    func shortcuts() {
        #expect(DictationShortcut.shortcut(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey, key: "d")?.label == "⌃⌥D")
        #expect(DictationShortcut.shortcut(keyCode: kVK_F5, modifiers: 0, key: "")?.label == "F5")
        #expect(DictationShortcut.shortcut(keyCode: kVK_F13, modifiers: 0, key: "")?.label == "F13")
        #expect(DictationShortcut.shortcut(keyCode: kVK_ANSI_D, modifiers: 0, key: "d") == nil)
        #expect(DictationShortcut.shortcut(keyCode: kVK_ANSI_D, modifiers: shiftKey, key: "d") == nil)
        #expect(DictationShortcut.shortcut(keyCode: kVK_Escape, modifiers: controlKey, key: "") == nil)
        #expect(DictationShortcut.shortcut(keyCode: kVK_ANSI_V, modifiers: controlKey | cmdKey, key: "v") == nil)
        // ⌃⌥⌘V is not ⌃⌘V.
        #expect(DictationShortcut.shortcut(keyCode: kVK_ANSI_V, modifiers: controlKey | optionKey | cmdKey, key: "v") != nil)
    }

    @Test("A modifier alone is a right-hand one — the left ones are part of every shortcut")
    func loneModifiers() {
        #expect(DictationShortcut.modifier(keyCode: kVK_RightOption)?.modifierOnly == true)
        #expect(DictationShortcut.modifier(keyCode: kVK_RightCommand) != nil)
        #expect(DictationShortcut.modifier(keyCode: kVK_Option) == nil)
        #expect(DictationShortcut.modifier(keyCode: kVK_Command) == nil)
        #expect(DictationShortcut.modifier(keyCode: kVK_Shift) == nil)
    }

    @Test("Right ⌥'s own edges are read from its device flag; other keys' edges are not its own")
    func modifierEdges() throws {
        let key = try #require(DictationShortcut.modifier(keyCode: kVK_RightOption))
        #expect(key.isDown(eventKeyCode: kVK_RightOption, flags: 0x80000 | 0x40) == true)
        #expect(key.isDown(eventKeyCode: kVK_RightOption, flags: 0) == false)
        // Left ⌥ down sets the same ⌥ flag but not the right-hand device bit.
        #expect(key.isDown(eventKeyCode: kVK_Option, flags: 0x80000 | 0x20) == nil)
        let combo = try #require(DictationShortcut.shortcut(keyCode: kVK_F5, modifiers: 0, key: ""))
        #expect(combo.isDown(eventKeyCode: kVK_F5, flags: 0) == nil)
    }

    @Test("A new install holds fn; an existing one keeps what the old hands-free switch did (on unless turned off), and nothing is written until the user chooses")
    @MainActor func migration() throws {
        func settings(_ setUp: (UserDefaults) -> Void) throws -> (AppSettings, UserDefaults) {
            let defaults = try #require(UserDefaults(suiteName: "dictation-key-\(UUID())"))
            setUp(defaults)
            return (AppSettings(defaults: defaults), defaults)
        }
        let (fresh, freshDefaults) = try settings { _ in }
        #expect(fresh.dictationKey == .fnHold)
        // Reading settings writes nothing: the test host is the app, and its `.standard` is the owner's real settings.
        #expect(freshDefaults.string(forKey: "dictation.key") == nil)
        let (existing, _) = try settings { $0.set(true, forKey: "onboarding.completed") }
        #expect(existing.dictationKey == .fnDoubleTap)
        let (turnedOff, _) = try settings {
            $0.set(true, forKey: "onboarding.completed")
            $0.set(false, forKey: "dictation.handsFree")
        }
        #expect(turnedOff.dictationKey == .fnHold)
        let (on, _) = try settings { $0.set(true, forKey: "dictation.handsFree") }
        #expect(on.dictationKey == .fnDoubleTap)
        let (off, _) = try settings { $0.set(false, forKey: "dictation.handsFree") }
        #expect(off.dictationKey == .fnHold)
        // A stored choice wins over the old switch.
        let (chosen, _) = try settings {
            $0.set(true, forKey: "dictation.handsFree")
            $0.set("custom", forKey: "dictation.key")
        }
        #expect(chosen.dictationKey == .custom)
    }

    @Test("The recorded key survives a restart; double taps only where the mode allows them")
    @MainActor func persistence() throws {
        let defaults = try #require(UserDefaults(suiteName: "dictation-key-\(UUID())"))
        let a = AppSettings(defaults: defaults)
        a.dictationKey = .custom
        a.dictationShortcut = DictationShortcut.modifier(keyCode: kVK_RightOption)
        let b = AppSettings(defaults: defaults)
        #expect(b.dictationKey == .custom)
        #expect(b.dictationShortcut?.keyCode == kVK_RightOption)
        #expect(!DictationKeyMode.fnHold.handsFree)
        #expect(DictationKeyMode.fnDoubleTap.handsFree && DictationKeyMode.custom.handsFree)
    }
}
