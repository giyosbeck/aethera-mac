import Foundation

/// Personal vocabulary (VoiceOS audit idea #3, step 1): words the speech model keeps getting wrong, fixed after
/// dictation — "aetera" → "Aethera", "джарвис" → "Aethera". The owner edits a plain JSON object
/// `{"heard": "meant", …}` in Application Support/Aethera/vocabulary.json; it is re-read only when the file changes.
/// Matching is whole-word and case-insensitive, so "aetera" never touches "aeterane".
enum Vocabulary {
    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/vocabulary.json")
    }

    nonisolated(unsafe) private static var cache: (modified: Date, table: [String: String])?
    private static let lock = NSLock()

    /// The table from disk; empty if the file is missing or not a JSON object of strings.
    static func table(at url: URL = fileURL) -> [String: String] {
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        else { return [:] }
        lock.lock(); defer { lock.unlock() }
        if let cache, cache.modified == modified { return cache.table }
        let table = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = (modified, table)
        return table
    }

    /// Written by the Dictations page's Words editor (pretty, sorted — the owner may still edit it by hand).
    static func save(_ table: [String: String], to url: URL = fileURL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(table) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// One pass over the text (a replacement is never replaced again: "vs code" → "VS Code" must not then turn
    /// "Code" into "код"); longest entries first, so "vs code" wins over "code".
    static func apply(_ text: String, table: [String: String]) -> String {
        let lowered = Dictionary(table.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        let keys = lowered.keys.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.sorted { $0.count > $1.count }
        guard !keys.isEmpty else { return text }
        let pattern = #"(?<![\p{L}\p{N}])(?:"# + keys.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            + #")(?![\p{L}\p{N}])"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        var out = ""
        var last = text.startIndex
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            out += text[last..<r.lowerBound]
            out += lowered[text[r].lowercased()] ?? String(text[r])
            last = r.upperBound
        }
        return out + text[last...]
    }
}
