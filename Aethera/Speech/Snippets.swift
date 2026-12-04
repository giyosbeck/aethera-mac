// The set-aside marks (a trigger becomes ⟦1⟧ so the clean-up never rewrites the snippet's own text) are adapted
// from Coucou (https://github.com/Louis-CFM/coucou), MIT License, Copyright (c) 2026 Louis Raillé —
// NotchBuddy/Sources/App/FlowText.swift (prepare / finish / keepsMarks). See THIRD_PARTY_NOTICES.md.
import Foundation

/// Say the trigger, get the whole text: "my signature" → "Best regards,\nGiyos". Kept in
/// Application Support/Aethera/snippets.json, edited on the Dictations page.
struct Snippet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var trigger: String
    var text: String
}

enum Snippets {
    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/snippets.json")
    }

    static func load(from url: URL = fileURL) -> [Snippet] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Snippet].self, from: $0) } ?? []
    }

    static func save(_ snippets: [Snippet], to url: URL = fileURL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snippets) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// The text with each trigger heard replaced by a mark, and mark → snippet text.
    struct Prepared: Equatable, Sendable {
        var text: String
        var marks: [String: String]
    }

    static func prepare(_ text: String, snippets: [Snippet]) -> Prepared {
        var out = text
        var marks: [String: String] = [:]
        for (i, s) in snippets.enumerated() where !s.text.isEmpty {
            let mark = "⟦\(i + 1)⟧"
            let replaced = replacing(s.trigger, with: mark, in: out)
            if replaced != out {
                marks[mark] = s.text
                out = replaced
            }
        }
        return Prepared(text: out, marks: marks)
    }

    static func finish(_ text: String, marks: [String: String]) -> String {
        marks.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    /// A rewrite that lost a mark is not used (the snippet would vanish).
    static func keepsMarks(_ text: String, _ marks: [String: String]) -> Bool {
        marks.keys.allSatisfy { text.contains($0) }
    }

    /// Every whole-word occurrence of `phrase`, ignoring case and what separates its words ("my signature",
    /// "My-signature"), plus a full stop or comma the speech model put right after it.
    static func replacing(_ phrase: String, with replacement: String, in text: String) -> String {
        let words = phrase.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return text }
        let body = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: #"[\s\-–—,.]+"#)
        let pattern = #"(?<![\p{L}\p{N}])"# + body + #"(?![\p{L}\p{N}])[.,]?"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                           withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }
}
