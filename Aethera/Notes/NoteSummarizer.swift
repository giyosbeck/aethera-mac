import Foundation

/// What the local model made of a transcript: a title, a few sentences, key points and action items.
struct NoteSummary: Sendable, Equatable {
    var title: String?
    var summary: String
    var points: [String]
    var actions: [String]
    /// Parts of a long call the model wrote nothing usable for (said in the page's footer, never hidden).
    var skippedParts = 0
}

/// Summary and action items by the local 4B (owner-approved plan C3: everything on this Mac, never the cloud).
/// Like research it loads its own copy of the model and always unloads it, so a long call never holds up a spoken
/// answer. Long calls are map-reduced: ~1,500-word parts are noted one by one, then the parts' notes are merged.
/// Every sentence, point and action is checked in code against the transcript — a number or a name the transcript
/// doesn't have is dropped (the 4B invents "by March 5" or a colleague's name otherwise).
actor NoteSummarizer {
    static let partWords = 1_500
    /// A part whose prompt would be longer than this many tokens is split again (Cyrillic is ~2.5 characters a token).
    static let partTokens = 4_800

    private let engine = LlamaEngine()
    private let modelPath: String

    init(modelPath: String = ResearchRun.defaultModelPath) {
        self.modelPath = modelPath
    }

    /// nil when the model can't load (memory full, not installed) or wrote nothing usable; the note is saved without it.
    func summarize(_ lines: [String], language: SpokenLanguage, progress: (@Sendable (Double) -> Void)? = nil) async -> NoteSummary? {
        guard !lines.isEmpty, FileManager.default.fileExists(atPath: modelPath),
              (try? await engine.load(path: modelPath, contextSize: 512)) != nil else { return nil }
        let result = await work(lines, language: language, progress: progress)
        await engine.unload()  // always, also after a stop
        return result
    }

    private func work(_ lines: [String], language: SpokenLanguage, progress: (@Sendable (Double) -> Void)?) async -> NoteSummary? {
        let parts = await fitted(Self.chunks(lines, maxWords: Self.partWords))
        var notes: [NoteSummary] = []
        for (i, part) in parts.enumerated() {
            guard !Task.isCancelled else { return nil }
            let head = parts.count > 1 ? "Part \(i + 1) of \(parts.count) of the transcript:\n" : "Transcript:\n"
            if let reply = await ask(Self.partSystem(language), head + part.joined(separator: "\n")),
               let s = Self.parse(reply) {
                notes.append(Self.checked(s, against: part.joined(separator: "\n")))
            }
            progress?(Double(i + 1) / Double(parts.count + (parts.count > 1 ? 1 : 0)))
        }
        guard !notes.isEmpty else { return nil }
        let skipped = parts.count - notes.count
        let transcript = lines.joined(separator: "\n")
        let actions = Self.unique(notes.flatMap(\.actions))
        guard notes.count > 1 else {
            return notes.first.map { NoteSummary(title: $0.title, summary: $0.summary, points: $0.points, actions: actions,
                                                 skippedParts: skipped) }
        }
        // Reduce: the parts' notes (already checked) merged into one summary.
        let merged = notes.enumerated().map { i, n in
            "Part \(i + 1): \(n.summary)\n" + n.points.map { "- \($0)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        if let reply = await ask(Self.mergeSystem(language), merged), let s = Self.parse(reply) {
            let c = Self.checked(s, against: transcript)
            return NoteSummary(title: c.title ?? notes.first?.title, summary: c.summary,
                               points: c.points.isEmpty ? Array(notes.flatMap(\.points).prefix(8)) : c.points, actions: actions,
                               skippedParts: skipped)
        }
        return NoteSummary(title: notes.first?.title, summary: notes.map(\.summary).joined(separator: " "),
                           points: Array(notes.flatMap(\.points).prefix(10)), actions: actions, skippedParts: skipped)
    }

    private func ask(_ system: String, _ user: String) async -> String? {
        let prompt = RouterPrompt.prefix(system: system) + RouterPrompt.suffix(user: user)
        return try? await engine.complete(prompt, grammar: nil, maxTokens: 600, temperature: 0).text
    }

    /// Parts over the token budget are halved until they fit.
    private func fitted(_ parts: [[String]]) async -> [[String]] {
        var out: [[String]] = []
        var queue = parts
        while !queue.isEmpty {
            let part = queue.removeFirst()
            let tokens = (try? await engine.tokenCount(part.joined(separator: "\n"))) ?? 0
            if tokens > Self.partTokens, part.count > 1 {
                let half = part.count / 2
                queue.insert(contentsOf: [Array(part[..<half]), Array(part[half...])], at: 0)
            } else {
                out.append(part)
            }
        }
        return out
    }

    // MARK: - Prompts

    nonisolated static func languageName(_ l: SpokenLanguage) -> String { l == .russian ? "Russian" : "English" }

    nonisolated static func partSystem(_ l: SpokenLanguage) -> String {
        """
        You write the notes of a call or meeting from its transcript. Each line is "[time] Speaker: words". Write ONLY \
        what the transcript says: no guesses, no advice, no names or numbers that are not in it. Write in \
        \(languageName(l)). Reply exactly in this form:
        TITLE: the topic in 3 to 6 words
        SUMMARY: 2 or 3 sentences on what was discussed and decided
        POINTS:
        - one decision, fact or open question per line (at most 6)
        ACTIONS:
        - who: what they agreed to do, and by when if said (only real tasks; write "- none" if there are none)
        """
    }

    nonisolated static func mergeSystem(_ l: SpokenLanguage) -> String {
        """
        You merge the notes of the parts of one call into the notes of the whole call. Use only what the notes say. \
        Write in \(languageName(l)). Reply exactly in this form:
        TITLE: the topic in 3 to 6 words
        SUMMARY: 3 or 4 sentences
        POINTS:
        - the most important decisions, facts and open questions (at most 8)
        """
    }

    // MARK: - Pure (tested)

    /// Lines grouped into parts of at most `maxWords` words; a single longer line is cut by words.
    nonisolated static func chunks(_ lines: [String], maxWords: Int) -> [[String]] {
        let pieces = lines.flatMap { line -> [String] in
            let words = line.split(separator: " ")
            guard words.count > maxWords else { return [line] }
            return stride(from: 0, to: words.count, by: maxWords).map { words[$0..<min(words.count, $0 + maxWords)].joined(separator: " ") }
        }
        return pieces.reduce(into: [[String]]()) { parts, line in
            let count = line.split(separator: " ").count
            if let last = parts.last, last.reduce(0, { $0 + $1.split(separator: " ").count }) + count <= maxWords {
                parts[parts.count - 1] = last + [line]
            } else {
                parts.append([line])
            }
        }
    }

    /// TITLE / SUMMARY / POINTS / ACTIONS → fields; nil without a summary or points.
    nonisolated static func parse(_ reply: String) -> NoteSummary? {
        var title: String?
        var summary = ""
        var points: [String] = []
        var actions: [String] = []
        var section = ""
        for raw in reply.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            guard !line.isEmpty else { continue }
            let upper = line.uppercased()
            if upper.hasPrefix("TITLE:") {
                title = value(line).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) }
                section = ""
            } else if upper.hasPrefix("SUMMARY:") {
                summary = value(line) ?? ""
                section = "summary"
            } else if upper.hasPrefix("POINTS") {
                section = "points"
            } else if upper.hasPrefix("ACTIONS") || upper.hasPrefix("ACTION ITEMS") {
                section = "actions"
            } else if line.hasPrefix("-") || line.hasPrefix("•") || line.hasPrefix("*") {
                let item = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                guard !item.isEmpty, !isNone(item) else { continue }
                if section == "actions" { actions.append(item) } else if section == "points" { points.append(item) }
            } else if section == "summary" {
                summary += (summary.isEmpty ? "" : " ") + line
            }
        }
        summary = summary.trimmingCharacters(in: .whitespaces)
        guard !summary.isEmpty || !points.isEmpty else { return nil }
        return NoteSummary(title: title, summary: summary, points: points, actions: actions)
    }

    private nonisolated static func value(_ line: String) -> String? {
        line.firstIndex(of: ":").map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) }
    }

    nonisolated static func isNone(_ item: String) -> Bool {
        ["none", "none.", "нет", "нет.", "n/a", "—", "-"].contains(item.lowercased())
    }

    /// Keeps only what the transcript backs: every number (2+ digits, "1 500" = "1500") and every capitalised name
    /// inside a sentence must be in it. The title is dropped, not trimmed, when it fails.
    nonisolated static func checked(_ s: NoteSummary, against transcript: String) -> NoteSummary {
        let sentences = s.summary.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\u{1}", options: .regularExpression)
            .split(separator: "\u{1}").map(String.init).filter { backed($0, by: transcript) }
        return NoteSummary(title: s.title.flatMap { backed($0, by: transcript, title: true) ? $0 : nil },
                           summary: sentences.joined(separator: " "),
                           points: s.points.filter { backed($0, by: transcript) },
                           actions: s.actions.filter { backed($0, by: transcript) && ownerKnown($0, in: transcript) })
    }

    /// "Akmal: send the invoice" — the person before the colon must be someone in the transcript (or the owner, or
    /// everyone): the first word is never checked as a name by `names`, so an action's owner is checked here.
    nonisolated static func ownerKnown(_ action: String, in transcript: String) -> Bool {
        guard let colon = action.firstIndex(of: ":") else { return true }
        let owner = action[..<colon].trimmingCharacters(in: .whitespaces)
        guard !owner.isEmpty, owner.split(separator: " ").count <= 4 else { return true }
        let anyone: Set<String> = ["me", "я", "i", "we", "мы", "all", "everyone", "все", "both", "оба"]
        return anyone.contains(owner.lowercased()) || transcript.lowercased().contains(owner.lowercased())
    }

    nonisolated static func backed(_ text: String, by transcript: String, title: Bool = false) -> Bool {
        guard ResearchPrompts.numbers(in: text).isSubset(of: ResearchPrompts.numbers(in: transcript)) else { return false }
        let known = transcript.lowercased()
        return names(in: text, title: title).allSatisfy { known.contains($0.lowercased()) }
    }

    /// Capitalised words that are not the first word of the text (in a title every word may be capitalised, so only
    /// all-caps words and words with inner capitals count there). "Me", "I" and speaker labels are not names.
    nonisolated static func names(in text: String, title: Bool = false) -> [String] {
        let words = text.split { !($0.isLetter || $0 == "-" || $0 == "'") }.map(String.init)
        let skip: Set<String> = ["I", "Me", "Speaker", "Them", "Я", "OK", "Ok"]
        return words.enumerated().compactMap { i, w in
            guard w.count >= 3, let first = w.first, first.isUppercase, !skip.contains(w) else { return nil }
            if title { return w.dropFirst().contains(where: \.isUppercase) ? w : nil }
            return i > 0 ? w : nil
        }
    }

    nonisolated static func unique(_ items: [String]) -> [String] {
        items.reduce(into: [String]()) { out, item in
            if !out.contains(where: { $0.lowercased() == item.lowercased() }) { out.append(item) }
        }
    }
}
