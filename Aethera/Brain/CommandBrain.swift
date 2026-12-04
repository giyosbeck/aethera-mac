import Foundation

/// Decides what a spoken command means: rules first (< 1 ms), then the local Qwen3.5-2B router with a JSON
/// grammar (~0.3 s, F0). Also produces short spoken answers for the `answer` tool.
actor CommandBrain {
    struct Routed: Sendable {
        let intent: Intent
        let viaRules: Bool
        let milliseconds: Int
    }

    private let engine = LlamaEngine()
    private let modelPath: String
    /// The model that speaks (answers + phrasing). Routing always stays on the fast 2B with its grammar; the owner can
    /// switch the speaking model to 4B in Settings to hear the difference (more natural, slower, +2.7 GB RAM).
    private var talkPath: String
    private var talkEngine: LlamaEngine?
    private var talk: LlamaEngine { talkEngine ?? engine }

    init(modelPath: String = ModelPaths.routerLLM.path, talkPath: String? = nil) {
        self.modelPath = modelPath
        self.talkPath = talkPath ?? modelPath
    }

    var isReady: Bool { get async { await engine.isLoaded } }

    /// F5 power modes: the models leave RAM after this long unused (nil = they stay until Aethera quits — after one
    /// Talk the 2B + 4B held ~4 GB of a 16 GB Mac for the rest of the day). Every use goes through `prepare`, which
    /// restarts the clock; a reply mid-generation is never cut (the engine is an actor: the release waits for it).
    private var idleRelease: Duration?
    private var lastUse = ContinuousClock.now
    private var releaseTask: Task<Void, Never>?

    func setIdleRelease(_ after: Duration?) {
        idleRelease = after
        scheduleRelease()
    }

    private func scheduleRelease() {
        releaseTask?.cancel()
        guard let after = idleRelease else { releaseTask = nil; return }
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: after)
            guard !Task.isCancelled else { return }
            await self?.releaseIfIdle(after: after)
        }
    }

    private func releaseIfIdle(after: Duration) async {
        guard ContinuousClock.now - lastUse >= after, await engine.isLoaded else { return }
        await unload()
        Log.assistant.notice("models released after \(after.components.seconds) s unused")
    }

    /// Switches the speaking model; the old one is freed, the new one loads on the next `prepare()`.
    func setTalkModel(path: String) async {
        guard path != talkPath else { return }
        await talkEngine?.unload()
        talkEngine = nil
        talkPath = path
    }

    /// Loads the model(s) and pre-computes the prompt prefixes. Called when Aethera mode turns on; idempotent.
    func prepare() async throws {
        try await prepareRouter()
        try await prepareTalk()
    }

    /// Only the 2B router: routing never waits on the 4B's load (cold: ~10 s for both, measured 2026-11-15).
    func prepareRouter() async throws {
        try await engine.load(path: modelPath)
        try await engine.preparePrefix("router", text: RouterPrompt.prefix(system: RouterPrompt.system))
        lastUse = .now
        scheduleRelease()
    }

    /// The speaking model and its cached prompts (answers, phrasing).
    private func prepareTalk() async throws {
        if talkPath != modelPath {
            if talkEngine == nil { talkEngine = LlamaEngine() }
            try await talk.load(path: talkPath)
        }
        let speaking = talk
        for l in [SpokenLanguage.english, .russian] {
            try await speaking.preparePrefix("answer.\(l.rawValue)",
                                             text: RouterPrompt.prefix(system: RouterPrompt.answerSystem(language: l)))
            try await speaking.preparePrefix("phrase.\(l.rawValue)",
                                             text: RouterPrompt.prefix(system: RouterPrompt.phraseSystem(language: l)))
        }
        lastUse = .now
        scheduleRelease()
    }

    func unload() async {
        await engine.unload()
        await talkEngine?.unload()
    }

    /// An action's result said in Aethera's own words. `facts` is the reference ("Tashkent: 4°, cloudy, up to 7
    /// today."). A wording that changed a fact, or repeats the previous reply, is regenerated once hotter; only then
    /// are the facts themselves spoken — never a wrong fact.
    func phrase(_ facts: String, userSaid: String, previous: String, language: SpokenLanguage) async -> String {
        guard (try? await prepare()) != nil else { return facts }
        let user = "FACTS: \(facts)\nUSER SAID: \(userSaid)\nPREVIOUS: \(previous.isEmpty ? "-" : previous)"
        for temperature in [Float(0.75), 1.0] {
            guard let r = try? await talk.generate(prefixKey: "phrase.\(language.rawValue)",
                                                   suffix: RouterPrompt.suffix(user: user), grammar: nil,
                                                   maxTokens: 48, temperature: temperature, stop: Self.sentenceDone)
            else { break }
            let text = Self.clean(r.text)
            if Self.keepsFacts(text, of: facts), !Self.needsTranslation(text, to: language),
               Speculator.key(text) != Speculator.key(previous) { return text }
        }
        return await inLanguage(facts, language)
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

    /// Letters in the other language than the voice's (a bare number or "OK" is fine either way).
    nonisolated static func needsTranslation(_ text: String, to language: SpokenLanguage) -> Bool {
        text.filter(\.isLetter).count >= 3 && SpokenLanguage.detect(text) != language
    }

    nonisolated static func sameNumbers(_ a: String, _ b: String) -> Bool {
        let numbers = { (s: String) in Set(s.split { !$0.isNumber }.compactMap { Int($0) }) }
        return numbers(a) == numbers(b)
    }

    /// Several different short lines for one situation, written by the model (the instant "I'm listening" replies are
    /// pre-rendered from these instead of a hard-coded list — owner, 2026-11-13).
    func variants(_ facts: String, userSaid: String, count: Int, language: SpokenLanguage) async -> [String] {
        guard (try? await prepare()) != nil else { return [] }
        var lines: [String] = []
        for _ in 0..<(count * 3) where lines.count < count {
            let avoid = lines.isEmpty ? "-" : lines.joined(separator: " / ")
            let user = "FACTS: \(facts)\nUSER SAID: \(userSaid)\nPREVIOUS: \(avoid)"
            guard let r = try? await talk.generate(prefixKey: "phrase.\(language.rawValue)",
                                                   suffix: RouterPrompt.suffix(user: user), grammar: nil,
                                                   maxTokens: 20, temperature: 1.0, stop: Self.sentenceDone)
            else { break }
            let line = Self.clean(r.text)
            guard Self.acceptableLine(line, language: language),
                  !lines.contains(where: { Speculator.key($0) == Speculator.key(line) }) else { continue }
            lines.append(line)
        }
        return lines
    }

    /// Filters for the pre-rendered lines — each is replayed many times, so a bad one must never get in. All from real
    /// 2B/4B output on 2026-11-13: "Good morning, sir." at night, "A very brief, warm farewell for you." (the
    /// instruction read out), Russian goodbyes in English, "мадам" for the owner, "Goodbye, sir, sir.".
    nonisolated static func acceptableLine(_ line: String, language: SpokenLanguage) -> Bool {
        let words = line.split(separator: " ").map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        guard (1...8).contains(words.count), SpokenLanguage.detect(line) == language,
              keepsFacts(line, of: "") else { return false }
        let banned = ["morning", "afternoon", "evening", "night", "утр", "вечер", "ночи", "ночь", "день",
                      "madam", "miss", "lady", "мадам", "мисс", "девушк", "farewell", "acknowledg", "brief", "warm",
                      "words", "уходите", "устал", "boy", "дорог",
                      // "Have a safe journey, sir." for "Thank you, bye" — he was at home (owner 14:28).
                      "journey", "trip", "travel", "flight", "пути", "поездк", "путешеств", "полёт", "полет"]
        let lower = line.lowercased()
        guard !banned.contains(where: lower.contains), !lower.contains("good day") else { return false }
        // Russian lines in Cyrillic only ("Я вас слушаю, sir." — the 2B mixed alphabets).
        if language == .russian, line.unicodeScalars.contains(where: { ("a"..."z").contains($0) || ("A"..."Z").contains($0) }) {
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
        let lower = text.lowercased(), factsLower = facts.lowercased()
        let words = text.split(separator: " ").count
        guard !text.isEmpty, words <= 24, numbers(facts).isSubset(of: numbers(text)),
              !text.contains("FACTS"), !text.contains("USER SAID"), !text.contains("PREVIOUS"),
              !lower.contains("as you request"), !lower.contains("as you asked") else { return false }
        guard keyWords(facts).allSatisfy({ lower.contains($0) }) else { return false }
        // Each action the facts name must be in the wording — in either language: English facts told in Russian
        // ("Opened YouTube" → "Открыл YouTube") failed this and fell back to the English facts, read by the Russian
        // voice (owner 2026-11-14).
        let actions = [["open", "откр"], ["search", "ищу", "поиск", "найд"], ["remind", "напомн"], ["timer", "таймер"],
                       ["access", "доступ"], ["setting", "настройк"], ["calendar", "календар"], ["pause", "пауз"],
                       ["play", "включ", "воспроизв"]]
        let has = { (s: String, group: [String]) in group.contains { s.contains($0) } }
        guard actions.allSatisfy({ !has(factsLower, $0) || has(lower, $0) }) else { return false }
        // Nor may it claim one the facts don't: "full screened your video and started playing it" for "Window is full
        // screen." (owner 2026-11-13 11:29).
        let claims = [["play", "включ", "воспроизв"], ["start", "запуст"], ["sent", "send", "отправ"], ["delet", "удал"],
                      ["moved", "перемест"], ["opened", "откр"]]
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

    nonisolated static func hasNegation(_ s: String) -> Bool {
        let w = Set(s.split { !$0.isLetter && $0 != "'" }.map(String.init))
        return s.contains("n't") || !w.isDisjoint(with: ["no", "not", "never", "не", "нет", "ни"])
    }

    /// Names that carry the meaning: capitalised words and sites (youtube.com → youtube).
    nonisolated static func keyWords(_ facts: String) -> [String] {
        let tokens = facts.split(separator: " ")
        var keys: [String] = []
        for (i, raw) in tokens.enumerated() {
            let w = raw.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard !w.isEmpty else { continue }
            if w.contains(".") { keys.append(String(w.lowercased().split(separator: ".").first ?? "")); continue }
            if i > 0, let first = w.first, first.isUppercase { keys.append(w.lowercased()) }
        }
        return keys.filter { !$0.isEmpty && !["i", "i'm", "i've", "sir"].contains($0) }
    }

    /// One spoken sentence: stop at ". ! ?" — but not inside "p.m." / "a.m." / single-letter abbreviations.
    /// The answer's context line must leave room in the 2048-token window for the system prompt, the question and the
    /// reply (~1350 tokens; Cyrillic ~2.5 chars a token). Over the limit the start (time, place, who Aethera is) and the
    /// end (the newest dialogue, screen text) are kept and the middle (older summary) is cut.
    nonisolated static let contextLimit = 2600

    nonisolated static func fit(_ context: String, limit: Int = contextLimit) -> String {
        guard context.count > limit else { return context }
        let head = 500
        return String(context.prefix(head)) + " … " + String(context.suffix(limit - head - 3))
    }

    /// The text ends a second sentence (an answer is one or two).
    nonisolated static func twoSentencesDone(_ text: String) -> Bool {
        guard sentenceDone(text) else { return false }
        let ends = text.trimmingCharacters(in: .whitespaces)
            .ranges(of: /[.!?](\s|$)/).count
        return ends >= 2
    }

    nonisolated static func sentenceDone(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let last = t.last, ".!?".contains(last) else { return false }
        if last != "." { return true }
        let lastWord = t.split(separator: " ").last.map(String.init) ?? t
        return lastWord.range(of: #"^([A-Za-z]\.)+$"#, options: .regularExpression) == nil
    }

    /// `previous` — the last command and how it was routed — is shown only for follow-ups ("do it again", "the same
    /// for tomorrow"): without it the router couldn't know what "it" was (owner 2026-11-13).
    func route(_ command: String, previous: (said: String, intent: Intent)? = nil) async throws -> Routed {
        let start = ContinuousClock.now
        if let rule = RuleRouter.route(command) {
            return Routed(intent: rule, viaRules: true, milliseconds: Self.ms(since: start))
        }
        try await prepareRouter()
        var user = command
        if let previous {
            user = "Previous request: \"\(previous.said)\" → \(AssistantController.json(previous.intent))\nNow: \(command)"
        }
        let r = try await engine.generate(prefixKey: "router", suffix: RouterPrompt.suffix(user: user),
                                          grammar: RouterPrompt.grammar, maxTokens: 80) { $0.hasSuffix("]}") }
        // The grammar guarantees valid JSON with a known tool; fall back to `answer` only if parsing still fails.
        let intent = (Intent.parse(json: r.text) ?? Intent(tool: .answer, args: [command])).guarded(for: command)
        return Routed(intent: intent, viaRules: false, milliseconds: Self.ms(since: start))
    }

    /// One or two spoken sentences in the user's language.
    /// `firstSentence` gets the first finished sentence while the rest is still being generated, so Aethera can
    /// start talking ~half a second earlier (two-sentence answers took 1.4–2.5 s in full, 2026-11-13).
    func answer(_ question: String, language: SpokenLanguage, context: String = "",
                firstSentence: (@Sendable (String) -> Void)? = nil) async throws -> String {
        try await prepare()
        let key = "answer.\(language.rawValue)"
        // Time/place go in the user turn, not the system prompt, so the cached prefix stays valid all day.
        // A question in another language (an Uzbek one read into English) pulls the answer into it: say which to use.
        let nudge = Self.needsTranslation(question, to: language)
            ? "\n(Answer in \(language == .russian ? "Russian" : "English").)" : ""
        let user = (context.isEmpty ? question : "[\(Self.fit(context))]\n\(question)") + nudge
        // One sentence (the owner asked for no yapping, 2026-11-12), sampled so it isn't word-for-word the same.
        // Up to two sentences: one was too short to hold a conversation on a topic (owner 2026-11-13 10:05).
        // A first sentence in the wrong language is not spoken early: the whole answer is translated first.
        var gated: (@Sendable (String) -> Void)?
        if let firstSentence {
            gated = { s in if !CommandBrain.needsTranslation(s, to: language) { firstSentence(s) } }
        }
        let first = FirstSentence(gated)
        let r = try await talk.generate(prefixKey: key, suffix: RouterPrompt.suffix(user: user),
                                        grammar: nil, maxTokens: 80, temperature: 0.7, stop: { text in
            first.offer(Self.cleanAnswer(text))
            return Self.twoSentencesDone(text)
        })
        return await inLanguage(Self.cleanAnswer(r.text), language)
    }

    /// Never speak the context line back if the model copies it.
    nonisolated static func cleanAnswer(_ text: String) -> String {
        notCallingUserByName(text.replacingOccurrences(of: #"^\s*\[Now:[^\]]*\]\s*"#, with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "You're right, Jarvis;" — the 4B kept calling the owner by its own name despite the prompt (2026-11-13), so the
    /// vocative goes in code. "I'm Aethera" (talking about itself) stays. "Sir" / "сэр" go the same way: the owner
    /// dropped the butler persona on 2026-11-17, and the model still adds it out of habit.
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

    static let rewriteSystem = """
    You edit text for the user. Apply the INSTRUCTION to the TEXT and output only the new text — no quotes, no \
    comments, no preface. Keep names, numbers and links. Keep the original language — English, Russian or Uzbek \
    (Latin or Cyrillic, with oʻ and gʻ) — unless the instruction asks to translate.
    """

    /// Dictation "Polished": nil when it can't be trusted (a number changed, the length jumped, too long, no model)
    /// — then the light clean-up is typed instead.
    func polish(_ text: String) async -> String? {
        guard text.count <= 1500, text.split(separator: " ").count >= 3 else { return nil }
        guard let out = await digest(system: Self.polishSystem, key: "polish", text: text,
                                     maxTokens: min(500, text.count / 2 + 40)) else { return nil }
        let cleaned = Self.clean(out)
        return Self.faithful(cleaned, to: text) ? cleaned : nil
    }

    static let punctuateSystem = """
    Add punctuation and capital letters to the dictated TEXT: full stops, commas, question marks, sentence breaks. \
    Change nothing else — every word stays exactly as it is, in the same order and language. Output only the text.
    """

    /// Light dictation: punctuation only (Parakeet gives almost none — 61 words, 0 marks in the owner's log). The
    /// words must come back identical, else nil and the plain text is typed. `fast` = the small router model.
    func punctuate(_ text: String, fast: Bool = true) async -> String? {
        guard text.count <= 2000, text.split(separator: " ").count >= 4, (try? await prepare()) != nil else { return nil }
        let llm = fast ? engine : talk
        guard (try? await llm.preparePrefix("punctuate", text: RouterPrompt.prefix(system: Self.punctuateSystem))) != nil,
              let r = try? await llm.generate(prefixKey: "punctuate", suffix: RouterPrompt.suffix(user: text), grammar: nil,
                                              maxTokens: min(600, text.count / 2 + 40), temperature: 0),
              !Task.isCancelled else { return nil }
        let out = Self.clean(r.text.trimmingCharacters(in: .whitespacesAndNewlines))
        return Self.sameWords(out, text) ? out : nil
    }

    /// The same words in the same order, ignoring case and punctuation.
    nonisolated static func sameWords(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] {
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        return !words(a).isEmpty && words(a) == words(b)
    }

    /// Edit Mode: the selected text rewritten as asked. nil if the model is unavailable or returned nothing.
    func rewrite(_ text: String, instruction: String) async -> String? {
        guard let out = await digest(system: Self.rewriteSystem, key: "rewrite",
                                     text: "INSTRUCTION: \(instruction)\nTEXT:\n\(text)",
                                     maxTokens: min(700, text.count / 2 + 120)) else { return nil }
        let cleaned = Self.clean(out)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// A clean-up kept every number and stayed about the same length (it may drop fillers, not content).
    nonisolated static func faithful(_ polished: String, to original: String) -> Bool {
        func numbers(_ s: String) -> [String] {
            s.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
        }
        let ratio = Double(polished.count) / Double(max(1, original.count))
        return !polished.isEmpty && numbers(polished) == numbers(original) && ratio > 0.6 && ratio < 1.3
    }

    /// Agent mode: the next browser step, chosen by the speaking model (4B) under the action grammar. nil if the model
    /// is unavailable or the user started talking (cancelled).
    func agentStep(_ user: String) async -> AgentAction? {
        guard (try? await prepare()) != nil,
              (try? await talk.preparePrefix("agent", text: RouterPrompt.prefix(system: AgentAction.system))) != nil,
              let r = try? await talk.generate(prefixKey: "agent", suffix: RouterPrompt.suffix(user: user),
                                               grammar: AgentAction.grammar, maxTokens: 200, temperature: 0,
                                               stop: { AgentAction.parse($0) != nil }),
              !Task.isCancelled else { return nil }
        return AgentAction.parse(r.text)
    }

    /// Memory consolidation (M2): one greedy pass of the speaking model over `text` with its own cached system prompt.
    /// nil if the model isn't available or the task was cancelled (the user started talking).
    func digest(system: String, key: String, text: String, maxTokens: Int) async -> String? {
        guard (try? await prepare()) != nil,
              (try? await talk.preparePrefix(key, text: RouterPrompt.prefix(system: system))) != nil,
              let r = try? await talk.generate(prefixKey: key, suffix: RouterPrompt.suffix(user: text), grammar: nil,
                                               maxTokens: maxTokens, temperature: 0),
              !Task.isCancelled else { return nil }
        return r.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = start.duration(to: .now)
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Where Aethera's own models live (installed by scripts/install-models.sh).
enum ModelPaths {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Models", isDirectory: true)
    }
    static var routerLLM: URL { root.appendingPathComponent("qwen3.5-2b-q4_k_m.gguf") }
    /// Optional bigger speaking model (Qwen3.5-4B Q4_K_M, Apache-2.0, ~2.7 GB).
    static var talkLLM4B: URL { root.appendingPathComponent("qwen3.5-4b-q4_k_m.gguf") }
    static var kws: URL { root.appendingPathComponent("kws", isDirectory: true) }
    static var vad: URL { root.appendingPathComponent("silero_vad.onnx") }
    /// Optional: without it, the end of a turn is decided by silence alone.
    static var smartTurn: URL { root.appendingPathComponent("smart-turn-v3.2-cpu.onnx") }
    /// Optional (M3 recall by meaning): Qwen3-Embedding-0.6B Q8_0, Apache-2.0, ~640 MB.
    static var embedding: URL { root.appendingPathComponent("qwen3-embedding-0.6b-q8_0.gguf") }

    static var missing: [String] {
        [routerLLM, kws.appendingPathComponent("encoder.onnx"), vad]
            .filter { !FileManager.default.fileExists(atPath: $0.path) }
            .map(\.lastPathComponent)
    }
}

/// Hands the first complete sentence of a reply over once, while generation goes on.
final class FirstSentence: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let handler: (@Sendable (String) -> Void)?

    init(_ handler: (@Sendable (String) -> Void)?) { self.handler = handler }

    func offer(_ text: String) {
        guard let handler, CommandBrain.sentenceDone(text), !text.isEmpty else { return }
        let fire: Bool = lock.withLock {
            if done { return false }
            done = true
            return true
        }
        if fire { handler(text) }
    }
}
