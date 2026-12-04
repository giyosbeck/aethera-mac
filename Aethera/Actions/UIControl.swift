import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Computer use, layer 3: press a button or menu item in the app in front by what it says — "click Save",
/// "нажми Отправить", "File > Export" — through the Accessibility tree (no screenshots, ~10–200 ms).
@MainActor
enum UIControl {
    struct Target {
        let element: AXUIElement
        let title: String
        /// Other elements matched just as well ("Delete" in two places). A risky press is refused then — pressing
        /// the wrong one of two "Delete" buttons can't be undone (Peekaboo refuses ambiguous matches too).
        var ambiguous = false
    }

    /// Search budget: a busy or huge app must not stall Aethera (the system default is ~6 s per AX call).
    static let searchDeadline: TimeInterval = 0.8

    /// Labels whose press can't be undone or reaches other people — confirmed by voice first (in code).
    nonisolated static func isRisky(_ label: String) -> Bool {
        label.lowercased().range(of: #"(delete|remove|erase|trash|discard|send|submit|pay|buy|purchase|order|sign out|log out|format|reset|удал|стер|отправ|оплат|куп|заказ|выйти из|сброс)"#,
                                 options: .regularExpression) != nil
    }

    /// "click the Save button" → "save"; "File > Export…" keeps the path.
    nonisolated static func normalise(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
            // Menu titles carry shortcut glyphs and mnemonics ("Save ⌘S", "&Open") that nobody says aloud.
            .replacingOccurrences(of: #"[⌘⇧⌥⌃]+\S*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// Score how well an element title matches the spoken label: 3 exact, 2 prefix, 1 contains, 0 no.
    nonisolated static func score(_ title: String, _ label: String) -> Int {
        let t = normalise(title), l = normalise(label)
        guard !t.isEmpty, !l.isEmpty else { return 0 }
        if t == l { return 3 }
        if t.hasPrefix(l) || l.hasPrefix(t) && t.count >= 3 { return 2 }
        return t.contains(l) ? 1 : 0
    }

    // MARK: - Finding

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ name: String) -> String {
        (attr(e, name) as? String) ?? ""
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        guard let v = attr(e, kAXChildrenAttribute), CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
        return (v as! [AXUIElement])  // CFArray of AXUIElement, type checked above
    }

    /// An app's timeout does not cover the child elements it returns (Peekaboo, AXChildWindowMessagingTimeout); the
    /// system-wide element's timeout is the global default for every element, so it is set once.
    private static let globalTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
    }()

    /// What a person would call the element: title, then description, value, placeholder, help (AXorcist's order,
    /// minus AXIdentifier — that is an internal name like "_NS:42").
    private static func name(_ e: AXUIElement) -> String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXPlaceholderValue", kAXHelpAttribute] {
            let v = string(e, key)
            if !v.isEmpty { return String(v.prefix(50)) }
        }
        return ""
    }

    /// The front app took AXManualAccessibility: it is Chromium or Electron, whose tree is built lazily.
    private static var frontIsChromium = false

    private static func frontApp() -> AXUIElement? {
        _ = globalTimeout
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.5)
        // Chrome / Electron build their tree only when asked; other apps refuse the attribute.
        frontIsChromium = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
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

    /// The best pressable element in the front window whose title/description matches `label` (breadth-first,
    /// bounded so a huge window can't stall Aethera).
    static func findButton(_ label: String) -> Target? {
        guard let app = frontApp(), let w = attr(app, kAXFocusedWindowAttribute),
              CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let pressable: Set = ["AXButton", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXLink", "AXPopUpButton",
                              "AXMenuButton", "AXTab", "AXDisclosureTriangle"]
        var queue: [(AXUIElement, Int)] = [(w as! AXUIElement, 0)]
        var next = 0  // index cursor: removeFirst() made the walk O(n²)
        var matches: [(Target, Int)] = []
        let deadline = Date.now.addingTimeInterval(searchDeadline)
        while next < queue.count, next < 2500, Date.now < deadline {
            let (e, depth) = queue[next]
            next += 1
            let role = string(e, kAXRoleAttribute)
            if pressable.contains(role), (attr(e, kAXEnabledAttribute) as? Bool) != false {
                let title = name(e)
                let s = score(title, label)
                if s > 0 { matches.append((Target(element: e, title: title), s)) }
            }
            if depth < 14 { queue += children(e).map { ($0, depth + 1) } }
        }
        return best(matches)
    }

    /// A menu-bar item by path ("File > Export") or by its own title anywhere in the menus ("Export").
    static func findMenuItem(_ path: String) -> Target? {
        guard let app = frontApp(), let bar = attr(app, kAXMenuBarAttribute),
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        let parts = path.split { ">→".contains($0) }.map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let leaf = parts.last, !leaf.isEmpty else { return nil }
        let top = parts.count > 1 ? parts[0] : nil
        var matches: [(Target, Int)] = []
        let deadline = Date.now.addingTimeInterval(searchDeadline)
        for barItem in children(bar as! AXUIElement) where Date.now < deadline {
            let menuTitle = string(barItem, kAXTitleAttribute)
            if let top, score(menuTitle, top) == 0 { continue }
            var stack = children(barItem).map { ($0, 0) }
            while let (e, depth) = stack.popLast() {
                if string(e, kAXRoleAttribute) == "AXMenuItem" {
                    let title = string(e, kAXTitleAttribute)
                    let s = score(title, leaf)
                    if s > 0, (attr(e, kAXEnabledAttribute) as? Bool) != false {
                        matches.append((Target(element: e, title: title), s))
                    }
                }
                if depth < 4 { stack += children(e).map { ($0, depth + 1) } }
            }
        }
        return best(matches)
    }

    /// The highest-scoring match (first found among equals), flagged ambiguous when another one scores the same.
    nonisolated static func bestIndex(scores: [Int]) -> (index: Int, ambiguous: Bool)? {
        guard let top = scores.max(), top > 0, let i = scores.firstIndex(of: top) else { return nil }
        return (i, scores.filter { $0 == top }.count > 1)
    }

    private static func best(_ matches: [(Target, Int)]) -> Target? {
        guard let (i, ambiguous) = bestIndex(scores: matches.map(\.1)) else { return nil }
        var t = matches[i].0
        t.ambiguous = ambiguous
        return t
    }

    /// Button first, then the menus. nil = nothing on screen says that. Chromium and Electron fill in their tree a
    /// moment after AXManualAccessibility is first set — the first walk of a web page often sees an empty web area —
    /// so they get one more look after a short wait (Peekaboo waits for the tree to settle the same way).
    static func find(_ label: String) async -> Target? {
        if let t = findNow(label) { return t }
        guard frontIsChromium else { return nil }
        try? await Task.sleep(for: .milliseconds(450))
        return findNow(label)
    }

    private static func findNow(_ label: String) -> Target? {
        if label.contains(">") || label.contains("→") { return findMenuItem(label) }
        return findButton(label) ?? findMenuItem(label)
    }

    // MARK: - Reading the screen as text (screen context)

    private static let textRolesRead: Set = ["AXStaticText", "AXTextArea", "AXTextField", "AXHeading", "AXCell"]

    /// What the user has selected in the focused field, if anything ("summarise this" means the selection).
    static func selectedText() -> String? {
        _ = frontApp()
        guard let f = attr(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let field = f as! AXUIElement  // type checked above
        guard string(field, kAXSubroleAttribute) != "AXSecureTextField" else { return nil }
        let s = string(field, kAXSelectedTextAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count >= 2 ? s : nil
    }

    /// The text in the focused field (never a password field) — e.g. Telegram's message draft before sending.
    static func focusedFieldText() -> String? {
        _ = frontApp()
        guard let f = attr(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let field = f as! AXUIElement  // type checked above
        guard string(field, kAXSubroleAttribute) != "AXSecureTextField" else { return nil }
        let v = string(field, kAXValueAttribute)
        return v.isEmpty ? nil : v
    }

    /// The selection can be replaced by typing over it (a text field or editor, not a web page's static text).
    static func selectionIsEditable() -> Bool {
        _ = frontApp()
        guard let f = attr(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return false }
        let field = f as! AXUIElement  // type checked above
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
        return settable.boolValue || textRoles.contains(string(field, kAXRoleAttribute))
    }

    /// The front window's title and its visible text, read through Accessibility (no screenshot, no permission
    /// beyond Accessibility). Password fields are never read. Chromium/Electron get a second look once settled.
    static func windowText(budget: Int) async -> (window: String, text: String) {
        var r = windowTextNow(budget: budget)
        if r.text.count < 80, frontIsChromium {
            try? await Task.sleep(for: .milliseconds(450))
            r = windowTextNow(budget: budget)
        }
        return r
    }

    private static func windowTextNow(budget: Int) -> (window: String, text: String) {
        guard let app = frontApp(), let w = attr(app, kAXFocusedWindowAttribute),
              CFGetTypeID(w) == AXUIElementGetTypeID() else { return ("", "") }
        let window = w as! AXUIElement  // type checked above
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var next = 0
        var pieces: [String] = []
        var size = 0
        var last = ""
        let deadline = Date.now.addingTimeInterval(searchDeadline)
        while next < queue.count, next < 4000, size < budget, Date.now < deadline {
            let (e, depth) = queue[next]
            next += 1
            let role = string(e, kAXRoleAttribute)
            if textRolesRead.contains(role), string(e, kAXSubroleAttribute) != "AXSecureTextField" {
                let t = (string(e, kAXValueAttribute).isEmpty ? string(e, kAXTitleAttribute) : string(e, kAXValueAttribute))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 2, t != last {
                    let piece = String(t.prefix(budget - size))
                    pieces.append(piece)
                    size += piece.count + 1
                    last = t
                }
            }
            if depth < 25 { queue += children(e).map { ($0, depth + 1) } }
        }
        return (string(window, kAXTitleAttribute), pieces.joined(separator: "\n"))
    }

    // MARK: - Typing, keys, scrolling

    /// Chat and mail apps, where Enter sends what is typed to other people.
    static var frontIsMessaging: Bool {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return ["ru.keepcoder.Telegram", "org.telegram.desktop", "com.apple.MobileSMS", "com.apple.mail",
                "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp", "com.hnc.Discord"].contains(id)
    }

    private static let textRoles: Set = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// Types `text` at the cursor of the focused field (TextInserter: clipboard + ⌘V, refuses password fields).
    /// Only into a text field — ⌘V elsewhere could paste into a file list or a canvas.
    static func type(_ text: String) async -> String {
        guard !text.isEmpty else { return "Nothing to type." }
        _ = frontApp()
        let system = AXUIElementCreateSystemWide()
        guard let f = attr(system, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else {
            return "No text field is focused in \(frontAppName); click into one first."
        }
        let field = f as! AXUIElement  // type checked above
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable)
        guard textRoles.contains(string(field, kAXRoleAttribute)) || settable.boolValue else {
            return "No text field is focused in \(frontAppName); click into one first."
        }
        do {
            try await TextInserter.insert(text)
            return "Typed it into \(frontAppName): \(text.prefix(60))."
        } catch TextInserter.Failure.secureInput {
            return "That's a password field, so nothing was typed."
        } catch {
            return "Couldn't type — Accessibility permission is needed."
        }
    }

    /// Spoken key name → canonical name, nil when it isn't a key ("press Save" is a button).
    nonisolated static func keyName(_ spoken: String) -> String? {
        let k = spoken.lowercased().replacingOccurrences(of: #"\s+(key|button|клавишу|кнопку)$"#, with: "",
                                                         options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let names: [String: String] = [
            "enter": "enter", "return": "enter", "ввод": "enter", "энтер": "enter", "интер": "enter",
            "tab": "tab", "таб": "tab", "escape": "escape", "esc": "escape", "эскейп": "escape",
            "space": "space", "пробел": "space", "backspace": "backspace", "бэкспейс": "backspace",
            "up": "up", "up arrow": "up", "down": "down", "down arrow": "down", "left": "left", "left arrow": "left",
            "right": "right", "right arrow": "right", "page up": "pageup", "page down": "pagedown",
        ]
        return names[k]
    }

    private static let keyCodes: [String: Int] = [
        "enter": kVK_Return, "tab": kVK_Tab, "escape": kVK_Escape, "space": kVK_Space, "backspace": kVK_Delete,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "home": kVK_Home, "end": kVK_End,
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

    /// Scrolls the front window: its biggest scroll area's scroll bar when the app exposes one (native apps — exact,
    /// no mouse involved), else page keys sent to the app in front.
    static func scroll(_ direction: String) -> String {
        if let bar = mainScrollBar(), let value = attr(bar, kAXValueAttribute) as? Double {
            let target: Double = switch direction {
            case "top": 0
            case "bottom": 1
            case "up": max(0, value - 0.15)
            default: min(1, value + 0.15)
            }
            if AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, target as CFNumber) == .success {
                return "Scrolled \(direction) in \(frontAppName)."
            }
        }
        let key = ["top": "home", "bottom": "end", "up": "pageup"][direction] ?? "pagedown"
        _ = pressKey(key)
        return "Scrolled \(direction) in \(frontAppName)."
    }

    /// The vertical scroll bar of the largest scroll area in the front window.
    private static func mainScrollBar() -> AXUIElement? {
        guard let app = frontApp(), let w = attr(app, kAXFocusedWindowAttribute),
              CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        var queue: [(AXUIElement, Int)] = [(w as! AXUIElement, 0)]
        var next = 0
        var best: (AXUIElement, Double)?
        let deadline = Date.now.addingTimeInterval(searchDeadline)
        while next < queue.count, next < 1500, Date.now < deadline {
            let (e, depth) = queue[next]
            next += 1
            if string(e, kAXRoleAttribute) == "AXScrollArea",
               let bar = attr(e, kAXVerticalScrollBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
                let area = size(e).width * size(e).height
                if area > (best?.1 ?? 0) { best = (bar as! AXUIElement, area) }  // type checked above
            }
            if depth < 10 { queue += children(e).map { ($0, depth + 1) } }
        }
        return best?.0
    }

    private static func size(_ e: AXUIElement) -> CGSize {
        guard let v = attr(e, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return .zero }
        var s = CGSize.zero
        AXValueGetValue(v as! AXValue, .cgSize, &s)  // type checked above
        return s
    }

    /// AXPress, else AXConfirm (default buttons, fields), else AXPick (some menu items). Runs on its own thread: a
    /// press that opens a modal or menu blocks inside the target app's run loop (Peekaboo, DetachedAXActionRunner),
    /// so after 2 s it counts as "pressed, not confirmed" instead of freezing Aethera.
    static func press(_ target: Target) async -> String {
        struct Box: @unchecked Sendable { let element: AXUIElement }  // AX C API is thread-safe
        let box = Box(element: target.element)
        let result: AXError? = await withCheckedContinuation { (done: CheckedContinuation<AXError?, Never>) in
            let once = Once(done)
            Thread.detachNewThread {
                var r = AXError.failure
                for action in [kAXPressAction, kAXConfirmAction, kAXPickAction] {
                    r = AXUIElementPerformAction(box.element, action as CFString)
                    if r != .actionUnsupported { break }
                }
                once.resume(r)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { once.resume(nil) }
        }
        switch result {
        case .success?: return "Pressed \(target.title)."
        case nil: return "Pressed \(target.title); the app hasn't answered yet."
        case .cannotComplete?: return "\(frontAppName) isn't responding, so \(target.title) wasn't pressed."
        default: return "Couldn't press \(target.title)."
        }
    }

    /// Resumes a continuation exactly once (the press and its 2 s grace period race).
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done: CheckedContinuation<AXError?, Never>?
        init(_ c: CheckedContinuation<AXError?, Never>) { done = c }
        func resume(_ v: AXError?) {
            lock.lock()
            let c = done
            done = nil
            lock.unlock()
            c?.resume(returning: v)
        }
    }

    static var frontAppName: String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app in front" }
}
