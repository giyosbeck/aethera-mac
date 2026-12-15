import Foundation

/// Hearing a turn in Aethera's language (owner 2026-11-14: one language at a time, switchable by voice).
/// Russian / English: the Russian/English model, with the Uzbek one alongside just to catch "o'zbekchaga o't".
/// Uzbek: the Uzbek model, with the Russian/English one alongside to catch "switch to Russian" said in Russian or
/// English. Mixed: Telegram's tinylid picks, as in dictation (`AutoDictationEngine`). The models are Telegram's tinyasr
/// en-ru-uk and uz (owner 2026-12-03; Parakeet removed 2026-12-04); they report no confidence, so their words decide
/// (`UzbekText.mostlyUzbek`) — in Mixed after tinylid, which alone measured worse on the owner's voice.
extension AssistantController {
    struct Heard {
        var text: String
        var uzbek: Bool
        var output: Transcriber.Output?
        /// A language switch heard by the OTHER recogniser (said in a language this mode doesn't listen in).
        var switchTo: AppSettings.AssistantLanguage?
        /// Said in a language this mode doesn't take (Uzbek mode heard English or Russian): "didn't understand".
        var outside = false
    }

    func hear(_ samples: [Float], knownText: String?, knownConfidence: Float?) async -> Heard? {
        if let knownText, let heardAs { return heardAs(knownText) }
        let transcriber = self.transcriber
        let russianEnglish: @Sendable () async -> Transcriber.Output? = {
            if let knownText { return Transcriber.Output(text: knownText, confidence: knownConfidence ?? 1, seconds: 0) }
            return try? await transcriber.transcribe(samples)
        }
        switch settings.language {
        case .uzbek:
            async let ruEn = russianEnglish()
            async let voice = AutoDictationEngine.language(samples)
            let uz = await uzbekEngine?.uzbekOnly(samples)
            let p = await ruEn, language = await voice?.language
            let answering = lastSpoken.hasSuffix("?") && Date.now.timeIntervalSince(lastSpokenAt) < 15
            let switchTo = p.flatMap { LanguageSwitch.target(WakePhrase.strip($0.text)) }
            // English or Russian in Uzbek mode is not answered — no fallback outside Mixed (owner 2026-11-14).
            if let p, Self.saidInRussianOrEnglish(p, uzbek: uz?.text, voice: language, answering: answering) {
                return Heard(text: p.text, uzbek: false, output: p, switchTo: switchTo, outside: true)
            }
            if let uz, !uz.text.isEmpty { return Heard(text: uz.text, uzbek: true, output: uz, switchTo: switchTo) }
            return p.map { Heard(text: $0.text, uzbek: false, output: $0, switchTo: switchTo) }
        case .russian, .english:
            // tinyasr has no confidence to flag a possible "o'zbekchaga o't", so the uz model hears every turn, alongside.
            let engine = uzbekEngine
            async let uzbekCheck: Transcriber.Output? = engine?.uzbekOnly(samples)
            guard var p = await russianEnglish() else { return nil }
            // The model writes one Russian sentence in eight in English letters ("We ruby music" for "Выруби музыку"). When
            // the voice itself sounds Russian it is heard again as Russian only; English mostly stays English even then.
            // Refused of 252 Russian sentences in four voices: 32 before, 2 now; of 332 English ones 280 and 261, all the
            // new ones with a strong accent (2026-12-15). The other way round it doesn't happen.
            if settings.language == .russian, Self.outsideMode(.russian, said: p.text),
               await AutoDictationEngine.language(samples)?.language == .russian,
               let again = try? await transcriber.transcribe(samples, only: .russian),
               !again.text.isEmpty, !Self.outsideMode(.russian, said: again.text) {
                p = again
            }
            let switchTo = await uzbekCheck.flatMap { LanguageSwitch.target(WakePhrase.strip($0.text)) }
            return Heard(text: p.text, uzbek: false, output: p, switchTo: switchTo)
        case .automatic:
            async let heardAs = AutoDictationEngine.language(samples)
            guard let p = await russianEnglish() else { return nil }
            guard let engine = uzbekEngine else { return Heard(text: p.text, uzbek: false, output: p, switchTo: nil) }
            let stt = await engine.secondOpinion(p, samples, language: await heardAs, checkWords: true)
            return Heard(text: stt.text, uzbek: stt.uzbek, output: stt, switchTo: nil)
        }
    }

    /// Uzbek mode: the Russian/English model heard words, and neither its words nor the Uzbek model's read as Uzbek. One
    /// word is too little to judge (as in `outsideMode`) — "bas", "jim", "boshla" are commands the word list doesn't know.
    /// The list doesn't know much (about 1,000 words): it turned away 31 of 251 everyday Uzbek sentences said by the
    /// Uzbek voice. So when tinylid, which hears the voice and not the words, says Uzbek, one known word in five is enough,
    /// and up to three words (a name, mostly) need none: 3 of 251 (2026-12-15). Russian and English said with a Kazakh,
    /// Turkish, Ukrainian or Russian accent are turned away 372 times of 417 (382 before; by tinylid's word alone 350 —
    /// it lost as many on the owner's own voice, 2026-12-04).
    /// `answering`: Aethera has just asked something, so a few words are the answer — a name belongs to no language.
    nonisolated static func saidInRussianOrEnglish(_ russianEnglish: Transcriber.Output, uzbek: String?,
                                                   voice: TinyLID.Language?, answering: Bool = false) -> Bool {
        let words = russianEnglish.text.split(whereSeparator: { !$0.isLetter && $0 != "'" }).count
        guard words >= 2, !UzbekText.mostlyUzbek(russianEnglish.text), !(answering && words <= 4) else { return false }
        guard let uzbek else { return true }
        return !UzbekText.mostlyUzbek(uzbek) && !UzbekText.uzbekWord(uzbek)
            && !(voice == .uzbek && (UzbekText.share(uzbek) >= 0.2 || uzbek.split(separator: " ").count <= 3))
    }

    /// Which language the reply is in: each mode its own (Uzbek in Uzbek since 2026-12-15, in its own voice). Mixed —
    /// the only mode with a fallback: what was heard as Uzbek in Uzbek, Russian or English in their own.
    nonisolated static func replyLanguage(mode: AppSettings.AssistantLanguage, heardUzbek: Bool, said: String,
                                          session: SpokenLanguage?) -> SpokenLanguage {
        if let fixed = mode.reply { return fixed }
        if heardUzbek && !said.isEmpty { return .uzbek }
        // Not heard as Uzbek: an Uzbek conversation so far doesn't make a short Russian line Uzbek (review 2026-12-15).
        return SpokenLanguage.resolve(said, session: session == .uzbek ? nil : session)
    }

    /// One language per mode, no fallback (owner 2026-11-14: "Russian chosen and English spoken — don't answer, just
    /// say it wasn't understood"). Russian mode takes only Russian, English mode only English: two or more words in the
    /// other alphabet, or Uzbek words, are outside. Uzbek mode decides in `hear`; Mixed takes everything.
    nonisolated static func outsideMode(_ mode: AppSettings.AssistantLanguage, said: String) -> Bool {
        guard said.split(separator: " ").count >= 2 else { return false }
        switch mode {
        case .russian:
            // By words, not letters: "Закрой Spotify" has more Latin letters and is Russian.
            let cyrillic = said.matches(of: /[\u{0400}-\u{04FF}]{2,}/).count, latin = said.matches(of: /[A-Za-z]{2,}/).count
            return (SpokenLanguage.detect(said) == .english && cyrillic < latin) || UzbekText.mostlyUzbek(said)
        case .english: return SpokenLanguage.detect(said) == .russian || UzbekText.mostlyUzbek(said)
        case .uzbek, .automatic: return false
        }
    }

    /// Switches Aethera's language and says so in the new one.
    func switchLanguage(to target: AppSettings.AssistantLanguage) -> (spoken: String, language: SpokenLanguage) {
        settings.language = target
        let reply = target.reply ?? context.language ?? .english
        let spoken = LanguageSwitch.confirmation(target, reply: reply)
        model.card = NotchCard(kind: .result, symbol: "globe", title: spoken)
        Log.assistant.notice("language switched by voice: \(target.rawValue, privacy: .public)")
        return (spoken, reply)
    }
}
