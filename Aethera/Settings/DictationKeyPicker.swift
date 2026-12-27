import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The dictation key (Settings → General and onboarding): hold fn, fn with a double tap for hands-free, or the
/// user's own key, recorded here.
struct DictationKeyPicker: View {
    @Bindable var settings: AppSettings
    @State private var fn = FnKeyUsage.current
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        SettingPicker("Dictation key", selection: $settings.dictationKey) {
            ForEach(DictationKeyMode.allCases) { Text($0.title).tag($0) }
        }
        if settings.dictationKey == .custom {
            SettingRow("Your key") { DictationKeyRecorder(shortcut: $settings.dictationShortcut) }
        }
        SettingNote(verbatim: hint)
        if settings.dictationKeyLabel == "fn" {
            // macOS also reacts to fn unless "Press 🌐 key to" is "Do Nothing".
            SettingRow("fn key action") {
                HStack {
                    StatusPill(text: fn?.label ?? String(localized: "Unknown"), kind: fn == .doNothing ? .ok : .needed)
                    if fn != .doNothing { Button("Open Keyboard settings", action: SystemLinks.openKeyboard).buttonStyle(.glassSecondary) }
                }
            }
            .onReceive(tick) { _ in fn = FnKeyUsage.current }
        }
    }

    private var hint: String {
        switch settings.dictationKey {
        case .fnHold:
            String(localized: "Hold fn, speak, let go. ⌃⌘V types the last dictation again.")
        case .fnDoubleTap:
            String(localized: "Tap fn twice to keep talking hands-free: fn again finishes, Esc cancels. ⌃⌘V types the last dictation again.")
        case .custom:
            String(localized: "Works like fn: hold it, or tap it twice for hands-free. Right ⌥, ⌘ or ⌃ alone, or a shortcut with ⌃, ⌥ or ⌘ (F-keys alone too). Esc and ⌃⌘V are taken. Until you record one, fn dictates.")
        }
    }
}

/// Records the user's own dictation key: the next modifier pressed and released alone, or the next shortcut.
/// Esc stops recording without a change.
struct DictationKeyRecorder: View {
    @Binding var shortcut: DictationShortcut?
    @State private var recording = false
    @State private var refused = false
    @State private var monitor: Any?
    /// A right-hand modifier that went down with nothing else yet: it becomes the key if it comes up alone.
    @State private var loneDown: Int?

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            if refused {
                SettingNote("That key can't dictate")
            }
            Button(recording ? String(localized: "Press a key…") : (shortcut?.label ?? String(localized: "Record a key"))) {
                recording ? stop() : start()
            }
            .buttonStyle(.glassSecondary)
        }
        .onDisappear(perform: stop)
        // A closed window keeps its views: the next key typed there must not become the dictation key.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        refused = false
        loneDown = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            MainActor.assumeIsolated { handle(event) }
            return nil  // the key belongs to the recorder, not to the window
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    private func handle(_ event: NSEvent) {
        let code = Int(event.keyCode)
        if event.type == .flagsChanged {
            guard let lone = DictationShortcut.loneModifiers[code] else { loneDown = nil; return }
            if UInt(event.modifierFlags.rawValue) & lone.flag != 0 {
                loneDown = code
            } else if loneDown == code {
                save(DictationShortcut.modifier(keyCode: code))
            }
            return
        }
        loneDown = nil
        let mods = Self.carbon(event.modifierFlags)
        if code == kVK_Escape, mods == 0 { stop(); return }
        save(DictationShortcut.shortcut(keyCode: code, modifiers: mods, key: event.charactersIgnoringModifiers ?? ""))
    }

    private func save(_ new: DictationShortcut?) {
        guard let new else { refused = true; return }
        shortcut = new
        refused = false
        stop()
    }

    private static func carbon(_ flags: NSEvent.ModifierFlags) -> Int {
        [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey), (.command, cmdKey), (.shift, shiftKey)]
            .reduce(0) { flags.contains($1.0) ? $0 | $1.1 : $0 }
    }
}
