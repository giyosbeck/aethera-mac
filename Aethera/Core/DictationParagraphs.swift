import Foundation

/// tinyasr's line and paragraph breaks in dictation (tinypar, 2026-12-14). A dictated piece is typed at each pause, so
/// breaks only come inside one piece over 300 characters. Only apps known to take text with breaks get them — notes,
/// mail, documents, chats, browsers. Every other app (a terminal, a code editor, one we don't know) gets the same text
/// with spaces: a line break there can run a command. Checked again by `TextInserter` right before the paste, against
/// the app in front at that moment.
enum DictationParagraphs {
    /// Apps that take text with line breaks (bundle ids). Fail closed: anything not listed gets none.
    static let textApps: Set<String> = [
        "com.apple.Notes", "com.apple.mail", "com.apple.TextEdit", "com.apple.iWork.Pages", "com.apple.iWork.Keynote",
        "com.apple.MobileSMS", "com.apple.reminders", "com.apple.freeform",
        "com.microsoft.Word", "com.microsoft.Outlook", "com.microsoft.Powerpoint", "com.microsoft.onenote.mac",
        "com.microsoft.teams2",
        "ru.keepcoder.Telegram", "org.telegram.desktop", "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp",
        "com.hnc.Discord", "notion.id", "md.obsidian", "net.shinyfrog.bear", "com.lukilabs.lukiapp",
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "app.zen-browser.zen", "com.openai.chat", "com.anthropic.claudefordesktop",
    ]

    /// Breaks are typed only into an app on the list.
    static func allowed(in bundleID: String?) -> Bool {
        bundleID.map(textApps.contains) ?? false
    }

    /// What dictation types for `stt` in the app `bundleID`: with breaks where they are allowed.
    static func text(_ stt: Transcriber.Output, in bundleID: String?) -> String {
        allowed(in: bundleID) ? (stt.paragraphs ?? stt.text) : stt.text
    }

    /// `text` for the app `bundleID`: unchanged where breaks are allowed, else every run of line breaks is one space.
    static func fitted(_ text: String, for bundleID: String?) -> String {
        guard !allowed(in: bundleID), text.contains(where: \.isNewline) else { return text }
        return text.replacingOccurrences(of: #"\s*[\r\n]+\s*"#, with: " ", options: .regularExpression)
    }

    /// "A.\n\nB.\nC." → [("A.", "\n\n"), ("B.", "\n"), ("C.", "")]: each paragraph and the break after it, so each can
    /// be cleaned up or punctuated alone and joined back with the same breaks.
    static func split(_ text: String) -> [(text: String, separator: String)] {
        var out: [(text: String, separator: String)] = []
        var rest = Substring(text)
        while let r = rest.range(of: "\n") {
            let separator = rest[r.lowerBound...].prefix { $0 == "\n" }
            out.append((String(rest[..<r.lowerBound]), String(separator)))
            rest = rest[separator.endIndex...]
        }
        out.append((String(rest), ""))
        return out
    }
}
