import Foundation

/// Memory M2 — what the nightly consolidation does, as pure functions (the model call lives in AssistantMemory.swift).
///
/// - Day summary: the day's rounds → 1–3 sentences ("diary"), stored per day; a finished week's day summaries → one
///   week summary. Answers "what did we talk about on Tuesday" without rereading every round.
/// - Facts: the model proposes lasting facts about the user, each with a QUOTE of the user's own words. A fact is kept
///   only if that quote really occurs in one of the user's lines that day (checked here, in code) — the model can't
///   invent a fact, and Aethera's own replies are never evidence (it would remember its own hallucinations).
enum Consolidation {
    struct Fact: Equatable, Sendable {
        /// Auto memory like Claude's (owner 2026-11-14): not only his life, also how he wants Aethera to behave and
        /// what is going on — the nightly "personal facts only" pass saved 0 of his 9 real conversations.
        enum Kind: String, Sendable { case about, prefers, ongoing
            var stored: String { "learned.\(rawValue)" }
        }

        let text: String
        let quote: String
        var kind: Kind = .about
    }

    static let daySystem = """
    You keep a short private diary for the user, written from their conversations with their voice assistant Aethera. \
    Write 1 to 3 short plain sentences in English about what the user asked, did, planned or mentioned in the LOG. \
    Only what the LOG says; no guesses, no advice, no greetings, no lists.
    """

    static let weekSystem = """
    You get the user's diary entries for one week. Write 2 to 4 short plain sentences in English that sum up the week: \
    main topics, plans and events. Only what the entries say; no guesses, no advice.
    """

    /// M3: the longer layers — a month from its days, a year from its months — so "what was I doing in October?"
    /// has an answer years later without keeping every word.
    static let monthSystem = """
    You get the user's diary for part of one month (and the summary so far). Write 3 to 5 short plain sentences in \
    English that sum up the month: main topics, projects, people, plans and events. Only what the text says.
    """

    static let yearSystem = """
    You get the user's monthly summaries for one year. Write 4 to 6 short plain sentences in English that sum up the \
    year: main projects, people, changes and events. Only what the text says.
    """

    static let factSystem = """
    From the USER lines (English, Russian or Uzbek), pick what is worth remembering for later, of three kinds:
    ABOUT — lasting facts about the user's life and work: people and their names or roles, the user's company, \
    clients, projects, places, possessions, plans with a date.
    PREFERS — how the user wants Aethera to behave: answer length or style, language, what to always or never do, \
    corrections of Aethera.
    ONGOING — decisions, leads, deals, deadlines and open tasks the user mentions.
    Ignore one-off commands (open, play, search, timers, weather), plain questions, greetings, and anything about \
    passwords or codes.
    One per line exactly as: KIND | FACT: <in English, about "the user"> | QUOTE: <the user's exact words that say \
    it, copied character for character>. If nothing is worth remembering, write only: NONE
    Example lines: ABOUT | FACT: The user's brother Anvar lives in Samarkand. | QUOTE: my brother Anvar lives in \
    Samarkand — PREFERS | FACT: The user wants short answers. | QUOTE: отвечай короче — ONGOING | FACT: The user \
    meets Bridge II on Friday at 3. | QUOTE: Bridge II bilan juma kuni soat 3 da uchrashamiz
    """

    /// Room for about six facts in one answer (each ~35 tokens).
    static let factTokens = 240

    /// M3: is a new fact already known, or a newer value of a known one? One narrow question per new fact, only when
    /// similar facts exist — never per turn.
    static let reconcileSystem = """
    You compare facts about the user. You get numbered OLD facts and one NEW fact. For each OLD fact write one line: \
    <number>: SAME if it says the same thing as NEW; REPLACED if NEW is a newer or changed value of the same thing \
    (same person, place, preference or plan, different value); OTHER if it is about something else. Nothing else.
    """

    enum Verdict: Equatable { case same, replaced, other }

    /// "1: SAME\n2: OTHER" → verdict per old fact (missing or unreadable lines = OTHER, the safe choice: nothing is lost).
    static func parseVerdicts(_ raw: String, count: Int) -> [Verdict] {
        var out = [Verdict](repeating: .other, count: count)
        for line in raw.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let n = Int(parts[0].filter(\.isNumber)), (1...count).contains(n) else { continue }
            let word = parts[1].uppercased()
            out[n - 1] = word.hasPrefix("SAME") ? .same : word.hasPrefix("REPLACED") ? .replaced : .other
        }
        return out
    }

    /// One prompt had to fit the local 4B's 2048-token context (removed 2026-12-14) next to its system prompt and the
    /// output; Cyrillic is ~2.5 chars per token, so ~2000 characters per chunk was the safe size.
    static let chunkCharacters = 2000

    static func dayLog(_ rounds: [MemoryStore.Round]) -> [String] {
        chunks(rounds.map { "USER: \(clip($0.user))\nAETHERA: \(clip($0.reply))" })
    }

    static func userLines(_ rounds: [MemoryStore.Round]) -> [String] {
        chunks(rounds.map { "USER: \(clip($0.user))" })
    }

    /// Lines packed into chunks of at most `chunkCharacters` (a single longer line is already clipped).
    static func chunks(_ lines: [String], limit: Int = chunkCharacters) -> [String] {
        var out: [String] = []
        var current = ""
        for line in lines {
            if !current.isEmpty, current.count + line.count + 1 > limit {
                out.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + line
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// "FACT: … | QUOTE: …" on one line — or FACT and QUOTE on two lines, which the 4B also wrote (the office move
    /// was dropped that way, self-test 2026-11-13).
    static func parseFacts(_ raw: String) -> [Fact] {
        let joined = raw.replacingOccurrences(of: #"\n\s*(\|\s*)?QUOTE:"#, with: " | QUOTE:", options: .regularExpression)
        return joined.components(separatedBy: .newlines).compactMap { line in
            guard let f = line.range(of: "FACT:"), let q = line.range(of: "| QUOTE:"), f.upperBound <= q.lowerBound
            else { return nil }
            let text = line[f.upperBound..<q.lowerBound].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "|").union(.whitespaces))
            let quote = line[q.upperBound...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”«»'"))
            let label = line[..<f.lowerBound].uppercased()
            let kind: Fact.Kind = label.contains("PREFER") ? .prefers : label.contains("ONGOING") ? .ongoing : .about
            return text.isEmpty || quote.isEmpty ? nil : Fact(text: text, quote: quote, kind: kind)
        }
    }

    /// The evidence check: the quote (≥ 2 words, ≥ 8 letters) must occur in a USER line, ignoring case and
    /// punctuation. Returns the round it came from; facts that look like secrets are dropped.
    static func verify(_ fact: Fact, in rounds: [MemoryStore.Round]) -> MemoryStore.Round? {
        let quote = normalized(fact.quote)
        guard quote.split(separator: " ").count >= 2, quote.filter(\.isLetter).count >= 8,
              !MemoryStore.looksSecret(fact.text), !MemoryStore.looksSecret(fact.quote) else { return nil }
        return rounds.first { normalized($0.user).contains(quote) && !isCommand($0.user) }
    }

    /// A command is never a memory: "Research Bridge II company…" and "Switch to Russian" were saved as facts in the eval
    /// (2026-11-14). English/Russian orders start with the verb, Uzbek ones end with it; "answer shorter", "отвечай
    /// короче", "qisqa qil", "sekinroq gapir" are preferences and stay. "Remind me" is left out: "Remind me, my daughter
    /// Malika starts school on Monday" is a fact told that way.
    nonisolated static func isCommand(_ line: String) -> Bool {
        if LanguageSwitch.target(line) != nil { return true }
        let words = line.lowercased().replacingOccurrences(of: "[ʻʼ’‘`]", with: "'", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"«»()")) }.filter { !$0.isEmpty }
        guard let first = words.first, let last = words.last else { return false }
        return orderFirst.contains(first) || orderLast.contains(last)
    }

    static let orderFirst: Set<String> = [
        "open", "play", "research", "search", "find", "look", "switch", "set", "read", "close", "turn", "show", "call",
        "send", "write", "start", "stop", "pause", "translate", "check", "tell", "create", "make", "delete",
        "открой", "включи", "найди", "поищи", "исследуй", "переключи", "переключись", "поставь", "прочитай", "прочти",
        "закрой", "покажи", "позвони", "отправь", "напиши", "запусти", "останови", "выключи", "переведи",
        "проверь", "сделай", "создай", "удали",
    ]
    static let orderLast: Set<String> = [
        "och", "oching", "qidir", "qidiring", "top", "toping", "yoz", "yozing", "yubor", "yuboring", "o'qi", "o'qing",
        "eslat", "eslating", "qo'y", "qo'ying", "yop", "yoping", "ko'rsat", "ko'rsating", "tekshir", "tekshiring",
        "o'chir", "o'chiring", "yoq", "yoqing", "tarjima",
    ]

    static func normalized(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Periods

    static func calendar() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2  // Monday
        c.timeZone = .current
        return c
    }

    static func dayKey(_ date: Date) -> String {
        let c = calendar().dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Start of each of the `days` days before `now`'s day, newest first (today is never consolidated: it isn't over).
    static func pastDays(before now: Date, days: Int) -> [Date] {
        let c = calendar()
        let today = c.startOfDay(for: now)
        return (1...max(1, days)).compactMap { c.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Mondays of the `weeks` complete weeks before the week containing `now`, newest first.
    /// First days of the `count` months before the one `now` is in, newest first.
    static func pastMonths(before now: Date, count: Int) -> [Date] {
        let c = calendar()
        guard let thisMonth = c.dateInterval(of: .month, for: now)?.start else { return [] }
        return (1...max(1, count)).compactMap { c.date(byAdding: .month, value: -$0, to: thisMonth) }
    }

    /// "2026-10" / "2026".
    static func monthKey(_ date: Date) -> String {
        let c = calendar().dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func yearKey(_ date: Date) -> String { String(calendar().component(.year, from: date)) }

    static func pastWeeks(before now: Date, weeks: Int) -> [Date] {
        let c = calendar()
        guard let thisWeek = c.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (1...max(1, weeks)).compactMap { c.date(byAdding: .day, value: -7 * $0, to: thisWeek) }
    }

    private static func clip(_ s: String, to n: Int = 300) -> String {
        s.count <= n ? s : String(s.prefix(n)) + "…"
    }
}
