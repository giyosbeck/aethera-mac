import Foundation

/// tinyasr's line and paragraph breaks in dictation (tinypar, 2026-12-14). A dictated piece is typed at each pause, so
/// breaks only come inside one piece over 300 characters. Never in a terminal or code editor: a line break there can
/// run the command — whatever dictation level the user set for that app.
enum DictationParagraphs {
    /// Terminals and code editors by bundle id (JetBrains IDEs by prefix).
    static let codeApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "com.apple.dt.Xcode", "dev.zed.Zed", "com.sublimetext.4", "com.panic.Nova",
        "com.google.android.studio",
    ]

    /// Breaks are typed only into a known app that is not a terminal or code editor.
    static func allowed(in bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return !codeApps.contains(bundleID) && !bundleID.hasPrefix("com.jetbrains.")
    }

    /// What dictation types for `stt` in the app `bundleID`: with breaks where they are allowed.
    static func text(_ stt: Transcriber.Output, in bundleID: String?) -> String {
        allowed(in: bundleID) ? (stt.paragraphs ?? stt.text) : stt.text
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
