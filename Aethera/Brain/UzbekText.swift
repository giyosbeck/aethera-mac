import Foundation

/// Uzbek in texts, everywhere (owner 2026-11-13: "my Telegram chats are mostly in Uzbek — support Uzbek for texts
/// everywhere; not for talking or dictation"). Aethera has English and Russian voices only, so Uzbek pieces of a reply
/// are not spoken (owner review 2026-12-14; read as Latin with the English voice it was gibberish).
enum UzbekText {
    private static let words: Set = [
        "va", "bu", "u", "men", "sen", "siz", "biz", "ular", "uchun", "bilan", "emas", "kerak", "bor", "yo'q", "yoq",
        "edi", "keyin", "ham", "lekin", "salom", "rahmat", "iltimos", "qanday", "nima", "qachon", "qayerda", "nega",
        "yaxshi", "endi", "hozir", "bugun", "ertaga", "kecha", "kelasiz", "keling", "boring", "ishlar", "qilib", "qildim",
        "bo'ladi", "boladi", "mumkin", "assalomu", "alaykum", "aka", "opa", "dada", "oyi", "xop", "xo'p", "ha",
        // Aethera's own short Uzbek lines ("Labbay, eshitaman.", "Xayr, koʻrishguncha!") — 2026-12-15.
        "labbay", "eshitaman", "tinglayman", "xayr", "ko'rishguncha", "ko'rishamiz", "gapiring", "marhamat", "tayyor",
        "albatta", "mayli", "bajarildi", "ochildi",
        "ҳа", "салом", "раҳмат", "қандай", "нима", "қачон", "яхши", "ҳозир", "бугун", "эртага", "керак", "учун", "билан",
    ]

    // MARK: - Is this Uzbek-model text mostly Uzbek? (voice commands, 2026-11-14)

    /// Kotib writes everything in Uzbek Latin — Russian speech too ("otkroy yutub") — and rates it confidently, so on
    /// the owner's 60 past Russian/English voice commands it beat Parakeet 10 times. Checked against Uzbek words,
    /// oʻ/gʻ and Uzbek endings that fell to 1 of 60 while 26 of 27 Uzbek clips still passed. (`isUzbek` below is
    /// looser on purpose: one Uzbek word decides how a Telegram text is read aloud.) Measured with Kotib (removed
    /// 2026-12-04); tinyasr's uz model does the same to Russian/English speech, and the same check keeps it off.
    static let vocabulary: Set<String> = {
        guard let url = Bundle.main.url(forResource: "uzbek-words", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map(String.init).filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }()

    /// Noun and verb endings. The verb ones came from the owner's first live Uzbek session (2026-11-14):
    /// "qilyapsan", "tushunyapsanmi", "shoshilmanglar" weren't recognised, so 2 of his 5 Uzbek questions went to Parakeet.
    private static let ending = #"(larni|lari|larga|lardan|ning|dagi|yapti|yapman|yapsiz|moqda|ganman|gansiz|ganda|sizmi|imiz|ingiz|ibdi|ibman|amiz|ishim|ishi|ishni|chilik|lik|siz|miz)$|^[a-z']{3,}(ni|ga|dan)$|y?ap(man|san|siz|miz|ti|di)(lar)?(mi)?$|(gan|kan|qan)(man|san|siz|miz|lar)?(mi)?$|(dim|ding|dik|dingiz|dilar)(mi)?$|(inglar|manglar|mang|ylik|aylik|moqchi|moqchiman|sinlar)$|(sanmi|manmi|sizmi|dimi|timi)$"#

    /// Words people say in any language. The word list, made from talk about computers, holds them too, and "Open
    /// Telegram" was turned away in English mode as Uzbek (2026-12-15): they speak for no language.
    private static let shared = Set("""
        ai android androids apple app apps business by chat cloud code compose contributor created crm cross disk email expo \
        filmmakers google gpt ii instagram internet ios ipad iphone iwatch java javascript jayhom jetbrains kotlin language \
        library link logic machine multserial native netflix open page platform professional python react server sms source \
        spotify swift swiftui tab telegram test ultra video way web with youtube
        """.split(separator: " ").map(String.init))

    /// At least two words, and more than half of those that tell languages apart Uzbek by word list, oʻ/gʻ, or ending.
    nonisolated static func mostlyUzbek(_ text: String, lexicon: Set<String> = vocabulary) -> Bool {
        let all = latinWords(text), w = all.filter { !shared.contains($0) }
        guard all.count >= 2, !w.isEmpty else { return false }
        let uzbek = w.filter { isUzbekWord($0, lexicon: lexicon) }
        return Double(uzbek.count) / Double(w.count) > 0.5
    }

    /// The part of its words that are Uzbek by the same signs.
    nonisolated static func share(_ text: String, lexicon: Set<String> = vocabulary) -> Double {
        let w = latinWords(text)
        return w.isEmpty ? 0 : Double(w.filter { !shared.contains($0) && isUzbekWord($0, lexicon: lexicon) }.count) / Double(w.count)
    }

    /// Exactly one word, Uzbek by the same signs — a short answer ("mayli", "ha", "yo'q") that `mostlyUzbek` can't
    /// judge. tinyasr gives no confidence (Parakeet's low score on such a word kept it Uzbek), so this decides there.
    nonisolated static func uzbekWord(_ text: String, lexicon: Set<String> = vocabulary) -> Bool {
        let w = latinWords(text)
        return w.count == 1 && isUzbekWord(w[0], lexicon: lexicon)
    }

    private nonisolated static func latinWords(_ text: String) -> [String] {
        normalizedApostrophes(text.lowercased()).matches(of: #/[a-z']+/#).map { String($0.output) }
            .filter { $0.trimmingCharacters(in: ["'"]).count >= 2 }
    }

    private nonisolated static func isUzbekWord(_ x: String, lexicon: Set<String>) -> Bool {
        lexicon.contains(x) || x.contains("o'") || x.contains("g'") || x.range(of: ending, options: .regularExpression) != nil
    }

    /// Uzbek, Latin or Cyrillic: its own letters (oʻ gʻ ў қ ғ ҳ) or at least two common Uzbek words.
    static func isUzbek(_ text: String) -> Bool {
        // "o'clock" is English: it would hand "It's five o'clock." to the Uzbek voice.
        let t = normalizedApostrophes(text.lowercased()).replacingOccurrences(of: "o'clock", with: "oclock")
        if t.range(of: #"\b[og]'[a-z]|[ўқғҳ]"#, options: .regularExpression) != nil { return true }
        let tokens = t.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
        let hits = tokens.filter { words.contains($0) }.count
        let suffixes = tokens.filter { $0.range(of: #"(ning|larni|lari|dagi|ingiz|miz|siz|yapti|moqda|gan|dim)$"#, options: .regularExpression) != nil && $0.count > 4 }.count
        return hits >= 2 || (hits >= 1 && suffixes >= 1) || suffixes >= 3
    }

    /// Uzbek in Cyrillic letters → Latin (the 1995 alphabet), the only letters the Uzbek voice reads; text without
    /// Cyrillic comes back as it was. "е" is "ye" at the start of a word and after a vowel, "ц" "ts" after a vowel.
    static func latin(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) else { return text }
        let vowels = "аеёиоуэюяўaeiou"
        var out = ""
        var previous: Character?
        for ch in text {
            let lower = Character(ch.lowercased())
            let afterVowel = previous.map { vowels.contains(Character($0.lowercased())) } ?? false
            let wordStart = previous.map { !$0.isLetter } ?? true
            var latin: String
            switch lower {
            case "е": latin = wordStart || afterVowel ? "ye" : "e"
            case "ц": latin = afterVowel ? "ts" : "s"
            default: latin = cyrillicLetters[lower] ?? String(ch)
            }
            if ch.isUppercase, let first = latin.first { latin = first.uppercased() + latin.dropFirst() }
            out += latin
            previous = ch
        }
        return out
    }

    /// The AI sometimes slips a Cyrillic look-alike into a Latin word ("plеyer" with a Cyrillic е). It is read aloud
    /// right either way (`latin`); this puts such a word back into one alphabet and leaves Russian words alone.
    static func oneAlphabet(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { word in
            word.range(of: "[A-Za-z]", options: .regularExpression) == nil ? String(word) : latin(String(word))
        }.joined(separator: " ")
    }

    private static let cyrillicLetters: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "ё": "yo", "ж": "j", "з": "z", "и": "i", "й": "y", "к": "k",
        "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "x",
        "ч": "ch", "ш": "sh", "щ": "sh", "ъ": "'", "ь": "", "ы": "i", "э": "e", "ю": "yu", "я": "ya", "ў": "o'",
        "қ": "q", "ғ": "g'", "ҳ": "h",
    ]

    /// oʻ, o’, o` → o' (all the apostrophes people type).
    static func normalizedApostrophes(_ s: String) -> String {
        s.replacingOccurrences(of: #"[ʻʼ’‘`]"#, with: "'", options: .regularExpression)
    }

    /// Text in spoken pieces: sentences (and "X wrote:" lead-ins) with whether each is Uzbek.
    static func pieces(_ text: String) -> [(text: String, uzbek: Bool)] {
        // Neighbours of the same kind are spoken together (fewer voice switches).
        sentences(text).reduce(into: [(text: String, uzbek: Bool)]()) { acc, p in
            if let last = acc.last, last.uzbek == p.uzbek { acc[acc.count - 1].text += " " + p.text } else { acc.append(p) }
        }
    }

    /// The same pieces one by one, not joined: in an Uzbek reply a Russian quote next to an unmarked Uzbek sentence
    /// still gets its own voice (`Speaker.voiced`).
    /// A sentence ends at a mark followed by a space or the end of the text — never inside "16:04", "2.5" or
    /// "1.500.000", which the Uzbek voice must get whole to say as numbers (review 2026-12-15: "o'n olti: to'rt").
    static func sentences(_ text: String) -> [(text: String, uzbek: Bool)] {
        var out: [(text: String, uzbek: Bool)] = []
        var current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            current.append(ch)
            let ends = i + 1 == chars.count || chars[i + 1].isWhitespace
            if ch == "\n" || (".!?…:".contains(ch) && ends) {
                let piece = current.trimmingCharacters(in: .whitespaces)
                if !piece.isEmpty { out.append((piece, isUzbek(piece))) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append((rest, isUzbek(rest))) }
        return out
    }
}
