import AppKit

/// Telegram, quick version (no API keys): the installed Telegram app opens the contact's chat with the text as a
/// draft (tg://resolve?phone=…&text=…), Aethera checks through Accessibility that the draft really is the text, and
/// only then presses Return. Called only after the owner's spoken or clicked "yes" (AssistantTurns.sendTurn). If the draft
/// can't be confirmed nothing is sent. The robust version (TDLib, reading messages) needs the owner's own api_id.
enum TelegramActions {
    static let bundles = ["ru.keepcoder.Telegram", "org.telegram.desktop"]

    @MainActor static var installed: Bool {
        bundles.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    /// The chat with a phone number, with `text` waiting as a draft. International digits only, no "+".
    nonisolated static func draftURL(phone: String, text: String) -> URL? {
        let digits = phone.filter(\.isNumber)
        guard digits.count >= 7, !text.isEmpty else { return nil }
        var c = URLComponents()
        c.scheme = "tg"
        c.host = "resolve"
        c.queryItems = [URLQueryItem(name: "phone", value: digits), URLQueryItem(name: "text", value: text)]
        return c.url
    }

    /// The draft in the focused field matches what is to be sent (Telegram may trim or re-wrap spaces).
    nonisolated static func draftMatches(_ field: String?, _ text: String) -> Bool {
        guard let field else { return false }
        func norm(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return norm(field).contains(norm(String(text.prefix(60))))
    }

    @MainActor static func send(phone: String, name: String, text: String) async -> String {
        guard installed else { return "Telegram isn't installed on this Mac." }
        guard let url = draftURL(phone: phone, text: text) else { return "\(name) has no phone number Telegram can use." }
        NSWorkspace.shared.open(url)
        var ready = false
        for _ in 0..<20 {  // up to 4 s for Telegram to come forward with the draft
            try? await Task.sleep(for: .milliseconds(200))
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
            if bundles.contains(front), draftMatches(UIControl.focusedFieldText(), text) {
                ready = true
                break
            }
        }
        guard ready else {
            return "Opened Telegram for \(name), but couldn't confirm the text in the chat, so nothing was sent."
        }
        _ = UIControl.pressKey("enter")
        try? await Task.sleep(for: .milliseconds(600))
        if draftMatches(UIControl.focusedFieldText(), text) {
            return "The text is in the chat with \(name) but Telegram didn't send it; press Enter there."
        }
        return "Sent the Telegram message to \(name)."
    }
}
