import Foundation

/// Language of what the user said — decides the reply language and voice.
enum SpokenLanguage: String, Sendable, Codable {
    case english, russian

    /// Russian if Cyrillic letters dominate; mixed "Напомни про meeting" counts as Russian.
    static func detect(_ text: String) -> SpokenLanguage {
        var cyr = 0, lat = 0
        for s in text.unicodeScalars {
            switch s.value {
            case 0x0400...0x04FF: cyr += 1
            case 0x41...0x5A, 0x61...0x7A: lat += 1
            default: break
            }
        }
        return cyr >= lat && cyr > 0 ? .russian : .english
    }

    /// Reply language inside a conversation. Short utterances keep the conversation's language: Parakeet sometimes
    /// writes the owner's English "Okay, bye" as "Окей, бай", which flipped the reply to Russian (2026-11-12).
    static func resolve(_ text: String, session: SpokenLanguage?) -> SpokenLanguage {
        let words = text.split(whereSeparator: { $0 == " " }).count
        if let session, words <= 3 { return session }
        return detect(text)
    }

    var bcp47: String { self == .russian ? "ru-RU" : "en-GB" }
}

/// The wake phrase as Parakeet hears it: "Aethera" since 2026-11-14 (owner: "not Aethera — call it by the project's
/// name"). Spellings measured: English-style "Ethera" comes out clean (12 of 12 synthetic takes); the owner's own
/// "Ay-se-ra" (Kotib wrote "aysira") comes out as "Айсера", "Айтира", "Isera", even split in two ("A Syrah",
/// "И Сера", "I se…") — so two-word forms count at the very start. "Teach Aethera my voice" learns his exact ones.
enum WakePhrase {
    /// Longer spellings first so the alternation never stops at a prefix.
    /// "ethereum" / "Айср": how Parakeet wrote the owner's bare "Aethera" live (2026-11-14 logs) — only "Hey Aethera"
    /// woke it before these.
    private static let name = #"(aetheras|aethera|aithera|aythera|ethereum|etherium|etherra|ethera|ethira|aysera|aysira|aisera|aisira|aitera|aitira|aytera|aytira|eysera|isera|isira|айсера|айсира|айзера|айсер|айср|этериум|эфириум|айтера|айтира|эйсера|эйтера|аэтера|исера|исира|этера|этира|эфера)"#
    /// The name broken in two by the recogniser ("I sera", "A Syrah", "И сера") — only where a sentence rarely starts
    /// so; "I searched…" and "a terabyte" don't match (whole second word only).
    private static let split = #"((i|a|ai|ay|и|а|ай)[\s-]+(syrah|sera|sira|tira|tera|thera|сера|сира|тира|тера))"#
    private static let anyName = "(" + name + "|" + split + ")"
    private static let lead = #"((hey|hello|hi|ok|okay|okej|okey|salom|salam|эй|привет|хей|окей|салом|салам)[\s,]+)?"#
    private static let stripRE = try! NSRegularExpression(
        pattern: "^\\s*" + lead + anyName + #"[\s,.!?:;—-]*"#, options: [.caseInsensitive]
    )
    private static let headRE = try! NSRegularExpression(pattern: "^\\s*" + lead + anyName + #"\b"#,
                                                         options: [.caseInsensitive])
    private static let anywhereRE = try! NSRegularExpression(pattern: #"(^|[^\p{L}])"# + name + #"($|[^\p{L}])"#,
                                                             options: [.caseInsensitive])
    /// What spellings are compared with (edit distance) when the recogniser bends the name further.
    static let canonical = ["aethera", "ethera", "aysera", "aysira", "aisera", "aizera", "asera", "айсера", "асера",
                            "айцера", "этера"]

    /// Parakeet sometimes writes his name with accents ("Aísérá", voice lesson 2026-11-14): Latin accents go,
    /// Cyrillic stays exactly as it is (ё, й, ҳ untouched).
    static func folded(_ text: String) -> String {
        text.applyingTransform(StringTransform(rawValue: "Latin-ASCII"), reverse: false) ?? text
    }

    /// The first word (after a greeting) within two edits of the name, or one of a learned spelling. The owner's
    /// "Ay-se-ra" comes out differently almost every time — "aizeras", "aseta", "Aísérá", "айцера", "асера" in one
    /// voice lesson (2026-11-14) — and with exact spellings only he called and nothing happened.
    private static func fuzzyHead(_ text: String) -> String.Index? {
        var w = Array(words(text).prefix(3))
        if let first = w.first, leads.contains(first.word) { w.removeFirst() }
        guard let first = w.first else { return nil }
        let word = first.word.filter(\.isLetter)
        // Every spelling of his name starts with a vowel; 150 English words sit two letters from it, most of them
        // consonant-first ("there" woke it in "Hello there" from his history).
        guard word.count >= 5, let initial = word.first, "aeiyаэиеё".contains(initial),
              !neverLearn.contains(word) else { return nil }
        let near = isNearName(word, limit: 2) || learned.contains { editDistance(word, $0) <= 1 }
        return near ? first.range.upperBound : nil
    }

    /// For the log when nothing woke: the first word, only if it looks like an attempt at the name (≤ 3 edits) —
    /// nothing else of what was said near the Mac is written down.
    static func nearMiss(_ text: String) -> String? {
        let t = folded(text)
        guard !startsWithWake(t) else { return nil }
        var w = Array(words(t).prefix(2))
        if let first = w.first, leads.contains(first.word) { w.removeFirst() }
        guard let word = w.first?.word.filter(\.isLetter), word.count >= 4, !neverLearn.contains(word),
              isNearName(word, limit: 3) || learned.contains(where: { editDistance(word, $0) <= 2 }) else { return nil }
        return word
    }

    /// First word of the utterance that woke Aethera, when Parakeet bent the name into another word. Only for the
    /// utterance the keyword model already flagged: within two edits of a known spelling and not a real word nearby
    /// ("either", "series"), so ordinary words stay what they are.
    static func stripFuzzy(_ text: String) -> (text: String, matched: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = trimmed.firstIndex(where: { $0 == " " || $0 == "," }) else { return (text, false) }
        let first = trimmed[..<space].lowercased().filter(\.isLetter)
        guard first.count >= 5, !neverLearn.contains(first), isNearName(first, limit: 2) else { return (text, false) }
        let rest = trimmed[space...].trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;—-"))
        return (rest, true)
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty else { return b.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }

    /// The name anywhere in a short window — confirms a keyword-model wake (it also fired on video speech).
    static func containsWake(_ text: String) -> Bool {
        let text = folded(text)
        if anywhereRE.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        let taught = learned
        return !taught.isEmpty && words(text).contains { taught.contains($0.word) }
    }

    /// "Aethera, open YouTube" → "open YouTube".
    static func strip(_ text: String) -> String {
        let t = folded(text)
        let r = NSRange(t.startIndex..., in: t)
        if headRE.firstMatch(in: t, range: r) != nil {
            return stripRE.stringByReplacingMatches(in: t, range: r, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let end = learnedHead(t) ?? fuzzyHead(t) {
            return t[end...].trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;—-").union(.whitespacesAndNewlines))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the utterance STARTS with the wake phrase (optionally after "hey/hello/эй/привет").
    /// Only the start counts — "I watched Iron Man, Aethera was great" must not wake Aethera.
    static func startsWithWake(_ text: String) -> Bool {
        let t = folded(text)
        return headRE.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil || learnedHead(t) != nil
            || fuzzyHead(t) != nil
    }

    static func isNearName(_ word: String, limit: Int) -> Bool {
        canonical.contains { editDistance(word, $0) <= limit }
    }

    // MARK: - Spellings learned from the owner's voice (Settings → Aethera → "Teach Aethera my voice")

    private final class Learned: @unchecked Sendable {
        let lock = NSLock()
        var words: Set<String> = []
    }
    private static let taught = Learned()

    static var learned: Set<String> {
        taught.lock.lock()
        defer { taught.lock.unlock() }
        return taught.words
    }

    static func setLearned(_ words: [String]) {
        taught.lock.lock()
        taught.words = Set(words.map { folded($0).lowercased() })
        taught.lock.unlock()
    }

    private static let leads: Set = ["hey", "hello", "hi", "ok", "okay", "okej", "okey", "salom", "salam", "эй", "привет",
                                     "хей", "окей", "салом", "салам"]
    /// Real words that sit near the name but must never become a wake word, whatever was heard.
    private static let neverLearn: Set = ["either", "ether", "ethernet", "eternal", "etcetera", "series", "serious",
                                          "sierra", "search", "searched", "israel", "isabel", "other", "others",
                                          "esther", "opera", "operas", "aster", "asset", "assets", "camera", "hera",
                                          "alert", "arena", "asker", "assert", "astral", "astray", "avert", "avery",
                                          "ethel", "etcher", "athena", "agora", "aider", "aimer", "easer", "ethereal",
                                          "after", "asian", "aside", "itera", "early",
                                          "итерация", "эфир", "сериал", "серия", "сирия", "атрибут", "опера", "сфера",
                                          "афера", "эпоха", "aytdi", "aytish"]

    static func words(_ text: String) -> [(word: String, range: Range<String.Index>)] {
        var out: [(String, Range<String.Index>)] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { w, r, _, _ in
            if let w { out.append((w.lowercased(), r)) }
        }
        return out
    }

    /// End of a learned name at the start (after an optional "hey/привет/salom"), or nil. A learned name may be two
    /// short words joined ("i se" → "ise…" is never learned, but "a syrah" → "asyrah" is).
    private static func learnedHead(_ text: String) -> String.Index? {
        let taught = learned
        guard !taught.isEmpty else { return nil }
        var w = Array(words(text).prefix(3))
        if let first = w.first, leads.contains(first.word) { w.removeFirst() }
        guard let first = w.first else { return nil }
        if taught.contains(first.word) { return first.range.upperBound }
        if w.count > 1, first.word.count <= 2, taught.contains(first.word + w[1].word) { return w[1].range.upperBound }
        return nil
    }

    /// What a calibration recording teaches: the first word (after "hey/привет/salom") — or a 1–2-letter word joined
    /// with the next, for a name split in two — when it isn't already a wake spelling, is close to the name (≤ 3 edits)
    /// and isn't a real word on the never-learn list. nil = nothing new.
    static func spellingToLearn(from transcript: String) -> String? {
        guard !startsWithWake(transcript) else { return nil }
        var w = words(folded(transcript))
        if let first = w.first, leads.contains(first.word) { w.removeFirst() }
        guard let firstWord = w.first?.word.filter(\.isLetter) else { return nil }
        let joined = w.count > 1 && firstWord.count <= 2 ? firstWord + w[1].word.filter(\.isLetter) : firstWord
        guard joined.count >= 4, !neverLearn.contains(joined), isNearName(joined, limit: 3) else { return nil }
        return joined
    }
}
