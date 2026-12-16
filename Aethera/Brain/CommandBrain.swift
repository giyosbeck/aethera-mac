import Foundation

/// Decides what a spoken command means and words every reply: rules first (< 1 ms), then the AI the user connected
/// in Settings → AI (LLMClient; owner 2026-12-14 — the local Qwen 2B/4B are gone). Also produces short spoken answers
/// for the `answer` tool, dictation clean-up, memory digests and the agent's steps.
actor CommandBrain {
    struct Routed: Sendable {
        let intent: Intent
        let viaRules: Bool
        let milliseconds: Int
    }

    /// Instead of the connected AI (tests): the system prompt and the user's text in, its reply out.
    private let standIn: (@Sendable (String, String) async throws -> String)?

    init(ai standIn: (@Sendable (String, String) async throws -> String)? = nil) { self.standIn = standIn }

    /// Opens the connection ahead of a turn (Aethera on, notch hover, Talk). Throws `LLMError.notConnected` when no AI
    /// is set up, so a caller can say so instead of failing later.
    func prepare() async throws {
        guard LLMConfig.current() != nil else { throw LLMError.notConnected }
        await LLMClient.shared.warm()
    }

    /// One request to the connected AI; failures are logged by kind only (never the text — it may be private).
    private func ask(_ system: String, _ user: String, key: String, maxTokens: Int, timeout: Duration = .seconds(20),
                     stop: (@Sendable (String) -> Bool)? = nil, keepPartial: Bool = false) async throws -> String {
        if let standIn { return try await standIn(system, user) }
        do {
            return try await LLMClient.shared.complete(system: system, user: user, maxTokens: maxTokens,
                                                       timeout: timeout, stop: stop, keepPartial: keepPartial)
        } catch let e as LLMError {
            Log.assistant.error("AI \(key, privacy: .public) failed: \(e.kind, privacy: .public)")
            throw e
        }
    }

    /// An action's result said in Aethera's own words, from its facts ("Tashkent: 4°, cloudy, up to 7 today."). One try:
    /// a wording that changed a fact, came in another language, repeats the previous reply or takes too long gives way to
    /// the line from code, which is already in the reply's language — never a wrong fact, never the English facts in the
    /// Uzbek voice, and never a second and a third request while he waits (6.9 s to the first sound, 2026-12-16).
    func phrase(_ told: Told, userSaid: String, previous: String, language: SpokenLanguage) async -> String {
        let user = "FACTS: \(told.facts)\nUSER SAID: \(userSaid)\nPREVIOUS: \(previous.isEmpty ? "-" : previous)"
        guard let r = try? await ask(RouterPrompt.phraseSystem(language: language), user, key: "phrase",
                                     maxTokens: 80, timeout: .seconds(4), stop: Self.sentenceDone) else { return told.line }
        let text = Self.clean(Self.plain(r))
        // Judged by its own words: "Telegram closed." passed as Uzbek on the app's name alone.
        let own = language == .uzbek && told.line != told.facts ? Self.without(told.facts, text) : text
        let spoken = Self.keepsFacts(text, of: told.facts) && !Self.needsTranslation(text, to: language)
            && (language != .uzbek || Self.readsUzbek(own)) && Speculator.key(text) != Speculator.key(previous)
        return spoken ? text : told.line
    }

    /// `text` without the words the facts have too.
    private nonisolated static func without(_ facts: String, _ text: String) -> String {
        let words = { (s: String) in s.split { !$0.isLetter && !"'ʻʼ’".contains($0) }.map(String.init) }
        let known = Set(words(facts.lowercased()))
        return words(text).filter { !known.contains($0.lowercased()) }.joined(separator: " ")
    }

    /// The words always match the voice (owner 2026-11-14: English text read by the Russian voice). Model-written text
    /// in the other language is translated; if the translation can't be trusted (language, numbers), the original
    /// stays. Never for message texts read out word for word — those don't come through here.
    func inLanguage(_ text: String, _ language: SpokenLanguage) async -> String {
        guard Self.needsTranslation(text, to: language),
              let out = await digest(system: RouterPrompt.translateSystem(language: language),
                                     key: "translate.\(language.rawValue)", text: text,
                                     maxTokens: min(240, text.count + 40)) else { return text }
        let t = Self.clean(out)
        // Names stay as written: a company named with an English word and "II" came back translated (self-test 2026-11-14).
        let names = Self.keyWords(text).allSatisfy { t.lowercased().contains($0) }
        return !Self.needsTranslation(t, to: language) && Self.sameNumbers(t, text) && names ? t : text
    }

    /// A line the Uzbek voice can say as it stands: no Cyrillic, no common English word, nothing `needsTranslation`
    /// flags, and at least one word Uzbek by the word list, oʻ/gʻ or an ending. (An English line with no common word
    /// and an Uzbek-looking one — "Opening YouTube." — still passes.)
    nonisolated static func readsUzbek(_ text: String) -> Bool {
        let words = UzbekText.normalizedApostrophes(text.lowercased()).split { !$0.isLetter && $0 != "'" }
        return !text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
            && !needsTranslation(text, to: .uzbek) && englishWords(text) == 0
            && (UzbekText.isUzbek(text) || words.contains { UzbekText.uzbekWord(String($0)) })
    }

    /// Letters in the other language than the voice's (a bare number or "OK" is fine either way).
    nonisolated static func needsTranslation(_ text: String, to language: SpokenLanguage) -> Bool {
        guard text.filter(\.isLetter).count >= 3 else { return false }
        let written = SpokenLanguage.detect(text)
        guard language == .uzbek else { return written != language }
        // Uzbek is written in Latin letters like English, and `detect` never says Uzbek: wrong only when it is Russian
        // or English by its common words. Not gated on the Uzbek word list — it misses too many words (UzbekText).
        if UzbekText.isUzbek(text) { return false }
        let english = englishWords(text), words = text.split(separator: " ").count
        return written == .russian || english >= 2 || (english == 1 && words >= 3)
    }

    /// Common English words (not "his": Uzbek for a feeling); two in a line mean English, not an Uzbek line with a name or a loanword in it.
    private static let englishCommon: Set<String> = [
        "the", "a", "an", "is", "are", "was", "were", "be", "you", "your", "i", "i'm", "it", "it's", "to", "of", "and",
        "in", "on", "for", "with", "that", "this", "can", "can't", "will", "not", "don't", "have", "has", "do", "what",
        "there", "here", "my", "me", "we", "just", "now", "by", "at", "from", "as", "if", "been", "they", "he", "she",
        "her", "our", "their", "its",
    ]

    nonisolated static func englishWords(_ text: String) -> Int {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && $0 != "'" }.filter { englishCommon.contains(String($0)) }.count
    }

    nonisolated static func sameNumbers(_ a: String, _ b: String) -> Bool {
        let numbers = { (s: String) in Set(s.split { !$0.isNumber }.compactMap { Int($0) }) }
        return numbers(a) == numbers(b)
    }

    /// Several different short lines for one situation, written by the model (the instant "I'm listening" replies are
    /// pre-rendered from these instead of a hard-coded list — owner, 2026-11-13).
    /// One request asks for several lines at once (one request per line would be 60 calls at every launch).
    func variants(_ facts: String, userSaid: String, count: Int, language: SpokenLanguage) async -> [String] {
        var lines: [String] = []
        for _ in 0..<2 where lines.count < count {
            let avoid = lines.isEmpty ? "-" : lines.joined(separator: " / ")
            let user = "FACTS: \(facts)\nUSER SAID: \(userSaid)\nPREVIOUS: \(avoid)\n"
                + "Write \(count + 3) different versions, one per line, each a complete short sentence — nothing else."
            guard let r = try? await ask(RouterPrompt.phraseSystem(language: language), user, key: "variants",
                                         maxTokens: 400, timeout: .seconds(20)) else { break }
            for raw in r.split(whereSeparator: \.isNewline) where lines.count < count {
                let line = Self.clean(Self.plain(String(raw)).replacingOccurrences(of: #"^\s*(\d+[.)]|[-•])\s*"#, with: "",
                                                                                 options: .regularExpression))
                guard Self.acceptableLine(line, language: language),
                      !lines.contains(where: { Speculator.key($0) == Speculator.key(line) }) else { continue }
                lines.append(line)
            }
        }
        return lines
    }

    /// Filters for the pre-rendered lines — each is replayed many times, so a bad one must never get in. All from real
    /// 2B/4B output on 2026-11-13: "Good morning, sir." at night, "A very brief, warm farewell for you." (the
    /// instruction read out), Russian goodbyes in English, "мадам" for the owner, "Goodbye, sir, sir.".
    nonisolated static func acceptableLine(_ line: String, language: SpokenLanguage) -> Bool {
        let words = line.split(separator: " ").map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        // `detect` never says Uzbek: an Uzbek line is judged by reading as Uzbek (review 2026-12-15 — no Uzbek line
        // ever got in, and every launch spent its requests for nothing).
        let rightLanguage = language == .uzbek ? readsUzbek(line) : SpokenLanguage.detect(line) == language
        guard (1...8).contains(words.count), rightLanguage, keepsFacts(line, of: "") else { return false }
        let banned = ["morning", "afternoon", "evening", "night", "утр", "вечер", "ночи", "ночь", "день",
                      "madam", "miss", "lady", "мадам", "мисс", "девушк", "farewell", "acknowledg", "brief", "warm",
                      "words", "уходите", "устал", "boy", "дорог",
                      // "Have a safe journey, sir." for "Thank you, bye" — he was at home (owner 14:28).
                      "journey", "trip", "travel", "flight", "пути", "поездк", "путешеств", "полёт", "полет",
                      // Uzbek: "xayrli tun/kech/tong" by the clock, "janob"/"xonim" (no "sir"), "oq yoʻl"/"safar".
                      "xayrli", "janob", "xonim", "taqsir", "safar", "oq yo'l", "oq yoʻl"]
        let lower = line.lowercased()
        guard !banned.contains(where: lower.contains), !lower.contains("good day") else { return false }
        // Russian lines in Cyrillic only ("Я вас слушаю, sir." — the 2B mixed alphabets).
        if language == .russian, line.unicodeScalars.contains(where: { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }) {
            return false
        }
        // Uzbek lines in Latin only: the Uzbek voice reads no Cyrillic.
        if language == .uzbek, line.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) {
            return false
        }
        return !zip(words, words.dropFirst()).contains { $0 == $1 }  // "sir, sir"
    }

    nonisolated static func clean(_ raw: String) -> String {
        notCallingUserByName(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”«»"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The wording is used only if it kept the meaning: every number (09:00 = 9:00), every name or site, every action
    /// word (open, search, settings…), and a "no/not" when the facts had one — short and clean. The 2B turned
    /// "Opening youtube.com" into "You can start YouTube by typing the URL" and "I need Calendar access, I opened the
    /// settings" into "I've now opened your calendar"; both are rejected now.
    nonisolated static func keepsFacts(_ text: String, of facts: String) -> Bool {
        let numbers = { (s: String) in Set(s.split { !$0.isNumber }.compactMap { Int($0) }) }
        let lower = UzbekText.normalizedApostrophes(text.lowercased()), factsLower = facts.lowercased()
        let words = text.split(separator: " ").count
        guard !text.isEmpty, words <= 24, numbers(facts).isSubset(of: numbers(text)),
              !text.contains("FACTS"), !text.contains("USER SAID"), !text.contains("PREVIOUS"),
              !lower.contains("as you request"), !lower.contains("as you asked") else { return false }
        guard keyWords(facts).allSatisfy({ lower.contains($0) }) else { return false }
        // Each action the facts name must be in the wording — in any reply language: English facts told in Russian
        // ("Opened YouTube" → "Открыл YouTube") failed this and fell back to the English facts, read by the Russian
        // voice (owner 2026-11-14); in Uzbek "taymer" did the same (2026-12-15).
        let actions = [["open", "откр", "och"], ["search", "ищу", "поиск", "найд", "qidir", "izla", "top"],
                       ["remind", "напомн", "eslat"], ["timer", "таймер", "taymer"], ["access", "доступ", "ruxsat"],
                       ["setting", "настройк", "sozlama"], ["calendar", "календар", "kalendar", "taqvim"],
                       ["pause", "пауз", "pauza", "to'xtat"], ["play", "включ", "воспроизв", "qo'y", "yoq", "ijro"]]
        let has = { (s: String, group: [String]) in group.contains { s.contains($0) } }
        guard actions.allSatisfy({ !has(factsLower, $0) || has(lower, $0) }) else { return false }
        // Nor may it claim one the facts don't: "full screened your video and started playing it" for "Window is full
        // screen." (owner 2026-11-13 11:29).
        let claims = [["play", "включ", "воспроизв"], ["start", "запуст"], ["sent", "send", "отправ", "yubor"],
                      ["delet", "удал", "o'chirib tashla"], ["moved", "перемест"], ["opened", "откр"]]
        guard claims.allSatisfy({ !has(lower, $0) || has(factsLower, $0) }) else { return false }
        // No promises the facts don't contain ("…so I'll search the cloud instead" — invented, 2B, 2026-11-13).
        // "I'll remind you" for "Reminder set" is fine: the promised verb must already be in the facts.
        let tokens = lower.split { !$0.isLetter && $0 != "'" }.map(String.init)
        for (i, t) in tokens.enumerated() where ["i'll", "will", "let", "shall"].contains(t) {
            let verb = tokens.dropFirst(i + 1).first { !["me", "i", "also", "you", "just"].contains($0) } ?? ""
            if verb.count >= 4, !factsLower.contains(String(verb.prefix(5))) { return false }
        }
        let ruPromises = ["поищу", "попробую", "сделаю", "могу также"]
        guard ruPromises.allSatisfy({ !lower.contains($0) || factsLower.contains($0) }) else { return false }
        return !hasNegation(factsLower) || hasNegation(lower)
    }

    /// Uzbek too: "emas", "yoʻq", "hech", and a verb with the -ma- of negation ("topilmadi", "ishlamayapti",
    /// "olmayman") — "Telegram topilmadi" for "Couldn't find Telegram" was refused (review 2026-12-15). A word read
    /// as negated by mistake only costs a rejected wording when the facts are negated; it never lets one through.
    nonisolated static func hasNegation(_ s: String) -> Bool {
        let w = Set(UzbekText.normalizedApostrophes(s.lowercased()).split { !$0.isLetter && $0 != "'" }.map(String.init))
        let uzbekVerb = #"^[a-z']{2,}ma(di|dim|ding|dik|dingiz|dilar|y|ydi|yman|ysan|ysiz|ymiz|ydilar|yapti|yapman|yapsiz|gan|ganman|s|sdan|slik|sin|ng|nglar|gin)$"#
        return s.contains("n't") || !w.isDisjoint(with: ["no", "not", "never", "не", "нет", "ни", "emas", "yo'q", "yoq", "hech"])
            || w.contains { $0.range(of: uzbekVerb, options: .regularExpression) != nil }
    }

    /// Names that carry the meaning: capitalised words and sites (youtube.com → youtube). "YouTube's" is YouTube: asked for
    /// with its 's, no Uzbek or Russian wording ever passed (2026-12-16).
    nonisolated static func keyWords(_ facts: String) -> [String] {
        let tokens = facts.split(separator: " ")
        var keys: [String] = []
        for (i, raw) in tokens.enumerated() {
            let w = raw.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
                .replacingOccurrences(of: #"['’]s$"#, with: "", options: .regularExpression)
            guard !w.isEmpty else { continue }
            if w.contains(".") { keys.append(String(w.lowercased().split(separator: ".").first ?? "")); continue }
            if i > 0, let first = w.first, first.isUppercase { keys.append(w.lowercased()) }
        }
        return keys.filter { !$0.isEmpty && !["i", "i'm", "i've", "sir", "gb"].contains($0) }
    }

    /// The answer's context line. The local 2B had a 2048-token window (2,600 characters); an API model has far more,
    /// but every character is paid for and slows the first word, so it stays bounded. Over the limit the start (time,
    /// place, who Aethera is) and the end (the newest dialogue, screen text) are kept and the middle (older summary) is cut.
    nonisolated static let contextLimit = 8000

    nonisolated static func fit(_ context: String, limit: Int = contextLimit) -> String {
        guard context.count > limit else { return context }
        let head = 500
        return String(context.prefix(head)) + " … " + String(context.suffix(limit - head - 3))
    }

    /// One spoken sentence: stop at ". ! ?" — but not inside "p.m." / "a.m." / single-letter abbreviations.
    /// The text ends a second sentence (an answer is one or two).
    nonisolated static func twoSentencesDone(_ text: String) -> Bool {
        guard sentenceDone(text) else { return false }
        let ends = text.trimmingCharacters(in: .whitespaces)
            .ranges(of: /[.!?](\s|$)/).count
        return ends >= 2
    }

    /// Words that end in a full stop without ending the sentence: initials and "p.m.", titles, months, units, and the
    /// number of a list item ("…: 1. Open Settings"). A real end taken for one of these only waits for the next.
    private nonisolated static let shortened = #"^["«“(]*((\p{L}\.)+|\d{1,2}\.|("#
        + "mr|mrs|ms|dr|st|mt|vs|prof|jr|sr|gen|capt|col|sgt|lt|inc|ltd|co|corp|approx|est|dept|"
        + "jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec|"
        + "тыс|млн|млрд|трлн|руб|долл|коп|ул|пр|пл|обл|оз|ок|кв|им|гг|вв|стр|рис|проф|акад|св|см|напр|"
        + "янв|февр|фев|апр|авг|сент|окт|нояб|дек|mln|mlrd|trln|akad|koʻch|ko'ch)"
        + #"\.)$"#

    /// The first sentence of a reply still being written, once the next one has begun; nil until then. An API's pieces
    /// cross sentence ends ("…yozgan. U"), so waiting for the text to stop exactly at a full stop nearly always meant
    /// waiting for the whole answer (2026-12-15). "5 p.m.", "Л. Н. Толстой", "1869 г.", "1.5 mln. km" don't end one.
    nonisolated static func firstSentence(in text: String) -> String? {
        guard !text.hasPrefix("[") else { return nil }  // the context line, being copied back
        var from = text.startIndex
        while let end = text.range(of: #"[.!?…]+["»”’)]*\s+(?=\S)"#, options: .regularExpression, range: from..<text.endIndex) {
            from = end.upperBound
            let sentence = text[..<end.upperBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let next = text[end.upperBound]
            guard !next.isLowercase, !"—–-,;:)".contains(next), sentence.contains(where: \.isLetter) else { continue }
            let lastWord = (sentence.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? sentence).lowercased()
            if lastWord == "no.", next.isNumber { continue }  // "No. 5"; "No. The Moon…" is a sentence
            if lastWord.range(of: shortened, options: .regularExpression) == nil { return sentence }
        }
        return nil
    }

    nonisolated static func sentenceDone(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let last = t.last, ".!?".contains(last) else { return false }
        if last != "." { return true }
        let lastWord = t.split(separator: " ").last.map(String.init) ?? t
        return lastWord.range(of: #"^([A-Za-z]\.)+$"#, options: .regularExpression) == nil
    }

    /// `conversation`: the last exchanges (`SessionContext.recent`), so "again", "the second one" or a bare name after a
    /// question is understood.
    func route(_ command: String, conversation: String = "") async throws -> Routed {
        let start = ContinuousClock.now
        if let rule = RuleRouter.route(command) {
            return Routed(intent: rule, viaRules: true, milliseconds: Self.ms(since: start))
        }
        let user = (conversation.isEmpty ? "" : conversation + "\n") + "Now: " + command
        let r = try await ask(RouterPrompt.system, user, key: "route", maxTokens: 160, timeout: .seconds(12),
                              stop: { LLMWire.jsonObject(in: $0) != nil })
        // No grammar on an API: the first JSON object is taken; anything unusable becomes a question to `answer`.
        let intent = LLMWire.jsonObject(in: r).flatMap { Intent.parse(json: $0) } ?? Intent(tool: .answer, args: [])
        return Routed(intent: intent, viaRules: false, milliseconds: Self.ms(since: start))
    }

    /// One or two spoken sentences in the user's language.
    /// `firstSentence` gets the first finished sentence while the rest is still being generated, so Aethera can
    /// start talking ~half a second earlier (two-sentence answers took 1.4–2.5 s in full, 2026-11-13).
    func answer(_ question: String, language: SpokenLanguage, context: String = "",
                firstSentence: (@Sendable (String) -> Void)? = nil) async throws -> String {
        // Time/place go in the user turn, not the system prompt, so the system prompt stays the same all day.
        // A question in another language (an Uzbek one read into English) pulls the answer into it: say which to use.
        let nudge = Self.needsTranslation(question, to: language)
            ? "\n(Answer in \(language.promptName).)" : ""
        let user = (context.isEmpty ? question : "[\(Self.fit(context))]\n\(question)") + nudge
        // One sentence (the owner asked for no yapping, 2026-11-12).
        // Up to two sentences: one was too short to hold a conversation on a topic (owner 2026-11-13 10:05).
        // A first sentence in the wrong language is not spoken early: the whole answer is translated first.
        var gated: (@Sendable (String) -> Void)?
        if let firstSentence {
            gated = { s in if !CommandBrain.needsTranslation(s, to: language) { firstSentence(s) } }
        }
        let first = FirstSentence(gated)
        let r = try await ask(RouterPrompt.answerSystem(language: language), user, key: "answer", maxTokens: 300,
                              stop: { text in
            first.offer(Self.cleanAnswer(Self.plain(text)))
            return Self.twoSentencesDone(text)
        }, keepPartial: true)
        let text = Self.cleanAnswer(Self.plain(r))
        guard !text.isEmpty else { throw LLMError.empty }
        // A first sentence handed over may be playing already: it stays word for word, only the rest can still change.
        if let spoken = first.sentence, !Self.needsTranslation(spoken, to: language), text.hasPrefix(spoken) {
            let rest = text.dropFirst(spoken.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return rest.isEmpty ? spoken : spoken + " " + (await inLanguage(rest, language))
        }
        return await inLanguage(text, language)
    }

    /// Markdown is read aloud by the voice ("*War and Peace*", 2026-11-15): plain text only.
    nonisolated static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"[*_`#]"#, with: "", options: .regularExpression)
    }

    /// Never speak the context line back if the model copies it.
    nonisolated static func cleanAnswer(_ text: String) -> String {
        notCallingUserByName(text.replacingOccurrences(of: #"^\s*\[Now:[^\]]*\]\s*"#, with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "You're right, Jarvis;" — the 4B kept calling the owner by its own name despite the prompt (2026-11-13), so the
    /// vocative goes in code. "I'm Aethera" (talking about itself) stays. "Sir" / "сэр" go the same way: the owner
    /// dropped the butler persona on 2026-11-17, and the model kept adding it out of habit.
    nonisolated static func notCallingUserByName(_ text: String) -> String {
        let t = text.replacingOccurrences(of: #"(?i),\s*(aethera|ethera|этера|jarvis|джарвис|sir|сэр)(?=\s*[,.;!?—-]|\s*$)"#, with: "",
                                          options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^\s*(aethera|ethera|этера|jarvis|джарвис|sir|сэр)\s*[,!]\s*"#, with: "", options: .regularExpression)
            // "5 p.m., sir." → "5 p.m.." → "5 p.m." (an ellipsis stays).
            .replacingOccurrences(of: #"(?<!\.)\.\.(?!\.)"#, with: ".", options: .regularExpression)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    static let polishSystem = """
    You clean up dictated text. Fix punctuation, capitalisation, grammar and obvious speech-recognition slips; remove \
    filler words, false starts and repeated words. Keep the speaker's own words, meaning, language and tone — never \
    add anything, never answer or summarise it, never translate. Output only the cleaned text.
    """

    /// Dictation "Polished": nil when it can't be trusted (a number changed, the length jumped, too long, no model)
    /// — then the light clean-up is typed instead.
    func polish(_ text: String) async -> String? {
        guard text.count <= 1500, text.split(separator: " ").count >= 3 else { return nil }
        guard let out = await digest(system: Self.polishSystem, key: "polish", text: text,
                                     maxTokens: min(500, text.count / 2 + 40), timeout: Self.dictationWait) else { return nil }
        let cleaned = Self.clean(out)
        return Self.faithful(cleaned, to: text) ? cleaned : nil
    }

    static let punctuateSystem = """
    Add punctuation and capital letters to the dictated TEXT: full stops, commas, question marks, sentence breaks. \
    Change nothing else — every word stays exactly as it is, in the same order and language. Output only the text.
    """

    /// Light dictation: punctuation only (Parakeet gave almost none — 61 words, 0 marks in the owner's log). The
    /// words must come back identical, else nil and the plain text is typed.
    /// Dictation waits for the AI's clean-up at most this long, then types the light clean-up (a stalled network must
    /// not hold the text back).
    static let dictationWait: Duration = .seconds(6)

    func punctuate(_ text: String) async -> String? {
        guard text.count <= 2000, text.split(separator: " ").count >= 4,
              let out = await digest(system: Self.punctuateSystem, key: "punctuate", text: text,
                                     maxTokens: min(600, text.count / 2 + 40), timeout: Self.dictationWait) else { return nil }
        let cleaned = Self.clean(out)
        return Self.sameWords(cleaned, text) ? cleaned : nil
    }

    /// The same words in the same order, ignoring case and punctuation.
    nonisolated static func sameWords(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] {
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        return !words(a).isEmpty && words(a) == words(b)
    }

    /// A clean-up kept every number and stayed about the same length (it may drop fillers, not content).
    nonisolated static func faithful(_ polished: String, to original: String) -> Bool {
        func numbers(_ s: String) -> [String] {
            s.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
        }
        let ratio = Double(polished.count) / Double(max(1, original.count))
        return !polished.isEmpty && numbers(polished) == numbers(original) && ratio > 0.6 && ratio < 1.3
    }

    /// One pass of the AI over `text` with its own system prompt (memory digests, translation, clean-up, Uzbek reading).
    /// nil if no AI answers or the task was cancelled (the user started talking).
    func digest(system: String, key: String, text: String, maxTokens: Int,
                timeout: Duration = .seconds(45)) async -> String? {
        guard let r = try? await ask(system, text, key: key, maxTokens: maxTokens, timeout: timeout),
              !Task.isCancelled else { return nil }
        return r.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = start.duration(to: .now)
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Where Aethera's own on-device models live (installed by scripts/install-models.sh): voice activity, end of
/// turn and memory recall. Understanding and replies come from the connected AI (LLMClient).
enum ModelPaths {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Models", isDirectory: true)
    }
    /// Silero VAD (sherpa-onnx's export): inside the app since 2026-12-14 — without it Talk can't start —, else where
    /// scripts/install-models.sh puts it (tests, older builds).
    static var vad: URL { bundled("vad/silero_vad.onnx") ?? root.appendingPathComponent("silero_vad.onnx") }
    /// Optional: without it, the end of a turn is decided by silence alone. Inside the app since 2026-12-14.
    static var smartTurn: URL {
        bundled("smart-turn/smart-turn-v3.2-cpu.onnx") ?? root.appendingPathComponent("smart-turn-v3.2-cpu.onnx")
    }
    /// Optional (M3 recall by meaning): Qwen3-Embedding-0.6B Q8_0, Apache-2.0, ~640 MB.
    static var embedding: URL { root.appendingPathComponent("qwen3-embedding-0.6b-q8_0.gguf") }

    /// A file scripts/build.sh put inside the app, if it is there.
    static func bundled(_ path: String) -> URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    static var missing: [String] {
        [vad].filter { !FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
    }
}

/// Hands the first complete sentence of a reply over once, while generation goes on. (A reply of one sentence never
/// comes through here: it is whole by then, and said as a whole.)
final class FirstSentence: @unchecked Sendable {
    private let lock = NSLock()
    private var found: String?
    private let handler: (@Sendable (String) -> Void)?

    /// The sentence handed over, if one was.
    var sentence: String? { lock.withLock { found } }

    init(_ handler: (@Sendable (String) -> Void)?) { self.handler = handler }

    func offer(_ text: String) {
        guard let handler, self.sentence == nil, let sentence = CommandBrain.firstSentence(in: text) else { return }
        let fire: Bool = lock.withLock {
            if found != nil { return false }
            found = sentence
            return true
        }
        if fire { handler(sentence) }
    }
}
