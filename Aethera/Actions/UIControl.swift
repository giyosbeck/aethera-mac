import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// What is left of Accessibility control since the click, type, scroll, menu and screen-reading commands went
/// (2026-12-14): the file behind the front window ("this file" for documents and dashboards) and one key press for the
/// YouTube player (f = full screen, k = play/pause).
@MainActor
enum UIControl {
    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    /// An app's timeout does not cover the child elements it returns (Peekaboo, AXChildWindowMessagingTimeout); the
    /// system-wide element's timeout is the global default for every element, so it is set once.
    private static let globalTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
    }()

    private static func frontApp() -> AXUIElement? {
        _ = globalTimeout
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.5)
        // Chrome / Electron build their tree only when asked; other apps refuse the attribute.
        _ = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return el
    }

    /// The file behind the front window — Preview, TextEdit, Word, Excel, Pages… publish it as AXDocument — so
    /// "what's in this file" works without selecting it in Finder.
    static func frontDocument() -> URL? {
        guard let app = frontApp(), let w = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID(),
              let doc = attr(w as! AXUIElement, kAXDocumentAttribute) as? String,
              let url = URL(string: doc), url.isFileURL else { return nil }
        return url
    }

    private static let keyCodes: [String: Int] = [
        "f": kVK_ANSI_F, "k": kVK_ANSI_K,  // YouTube player: full screen, play/pause
    ]

    /// Presses one key in the app in front (synthetic key event; needs Accessibility).
    static func pressKey(_ name: String, flags: CGEventFlags = []) -> String {
        guard let code = keyCodes[name] else { return "\(name) isn't a key I can press." }
        guard AXIsProcessTrusted() else { return "Pressing keys needs Accessibility permission." }
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
        return "Pressed \(name) in \(frontAppName)."
    }

    static var frontAppName: String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app in front" }
}
