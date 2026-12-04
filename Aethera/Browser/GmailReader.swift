import Foundation

/// "What's my last message in Gmail?" — read straight from Gmail in Aethera's own browser, where the owner signed in
/// (owner 2026-11-13 14:17: the question went to the Mail app, which has no Gmail, and the model then invented where
/// the mail came from). Gmail's inbox rows (tr.zA; sender .yP/.zF with its name attribute, subject .bog, unread .zE) —
/// read only, nothing is clicked or marked.
@MainActor
enum GmailReader {
    static let inbox = URL(string: "https://mail.google.com/mail/u/0/#inbox")!

    struct Row: Decodable, Equatable, Sendable {
        let from: String
        let subject: String
        let unread: Bool
        var snippet: String?
    }

    static let rowsJS = """
    (() => {
      // Only the rows on screen: after a search Gmail keeps the inbox table in the page, hidden.
      const rows = Array.from(document.querySelectorAll('tr.zA')).filter(r => r.offsetParent !== null).slice(0, 3);
      if (!rows.length) return '';
      return JSON.stringify(rows.map(r => {
        const s = r.querySelector('.yW .yP, .yW .zF');
        return { from: s ? (s.getAttribute('name') || s.textContent || '').trim() : '',
                 subject: ((r.querySelector('.bog') || {}).textContent || '').trim(),
                 unread: r.classList.contains('zE'),
                 snippet: ((r.querySelector('.y2') || {}).textContent || '').replace(/^\\s*[-–—]\\s*/, '').trim() };
      }));
    })()
    """

    static func latest() async -> String {
        await read(inbox) { facts($0) }
    }

    /// "Find the App Store message in my Gmail": Gmail's own search, the top results with a preview line.
    static func search(_ query: String) async -> String {
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        guard let url = URL(string: "https://mail.google.com/mail/u/0/#search/\(q)") else { return "Couldn't search Gmail." }
        return await read(url) { rows in
            "In Gmail for \"\(query)\": " + rows.map {
                "\($0.from) — \($0.subject)\($0.unread ? " (unread)" : "")" + (($0.snippet ?? "").isEmpty ? "" : ": \($0.snippet ?? "")")
            }.joined(separator: "; ") + "."
        }
    }

    /// The words to search for: "find from there app store app store message" → "app store".
    nonisolated static func query(in said: String) -> String? {
        let s = said.lowercased()
        let patterns = [#"(?:find|search(?: for)?|look for|show me|найди|поищи)(?: (?:from|in) (?:there|it|gmail|my gmail))?\s+(?:the |a |an |my |all )?(.+?)\s+(?:messages?|e-?mails?|mails?|letters?|письм\w*|сообщени\w*)"#,
                        #"(?:messages?|e-?mails?|mails?|letters?|письм\w*) (?:from|about|от|про) (.+)$"#]
        for p in patterns {
            guard let r = s.range(of: p, options: .regularExpression),
                  let m = try? NSRegularExpression(pattern: p).firstMatch(in: String(s[r]), range: NSRange(location: 0, length: s[r].utf16.count)),
                  let g = Range(m.range(at: 1), in: String(s[r])) else { continue }
            let words = String(s[r])[g].replacingOccurrences(of: #"\b(from there|(in|on|from) (my )?gmail|gmail|my|the)\b"#, with: " ", options: .regularExpression)
                .split(separator: " ").map(String.init)
            let q = collapseRepeats(words).joined(separator: " ")
            if !q.isEmpty { return q }
        }
        return nil
    }

    /// "app store app store" → "app store" (stammered repeats).
    nonisolated static func collapseRepeats(_ w: [String]) -> [String] {
        for n in stride(from: w.count / 2, through: 1, by: -1) where w.count % n == 0 {
            let first = Array(w.prefix(n))
            if stride(from: 0, to: w.count, by: n).allSatisfy({ Array(w[$0..<$0 + n]) == first }) { return first }
        }
        return w
    }

    private static func read(_ url: URL, _ facts: @escaping ([Row]) -> String) async -> String {
        AgentBrowser.shared.open(url)
        try? await Task.sleep(for: .milliseconds(600))  // the old view must go first (search reuses the page)
        for _ in 0..<40 {  // Gmail is a heavy page: up to ~12 s for the rows to appear
            try? await Task.sleep(for: .milliseconds(300))
            if let host = AgentBrowser.shared.currentURL?.host, host.contains("accounts.google.com") {
                return "Gmail needs you to sign in first in Aethera's browser (say: sign in to Google)."
            }
            if let json = await AgentBrowser.shared.evaluate(rowsJS), let data = json.data(using: .utf8),
               let rows = try? JSONDecoder().decode([Row].self, from: data), !rows.isEmpty {
                return facts(rows)
            }
        }
        return "Gmail didn't load in time."
    }

    nonisolated static func facts(_ rows: [Row]) -> String {
        "Newest in Gmail: " + rows.map { "\($0.from) — \($0.subject)\($0.unread ? " (unread)" : "")" }
            .joined(separator: "; ") + "."
    }

    nonisolated static func isAboutGmail(_ command: String) -> Bool {
        command.range(of: #"(gmail|g-mail|google mail|гмейл|джимейл|жимейл|гугл почт)"#,
                      options: [.regularExpression, .caseInsensitive]) != nil
    }
}
