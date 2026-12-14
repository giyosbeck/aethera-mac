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
        let transcriber = self.transcriber
        let russianEnglish: @Sendable () async -> Transcriber.Output? = {
            if let knownText { return Transcriber.Output(text: knownText, confidence: knownConfidence ?? 1, seconds: 0) }
            return try? await transcriber.transcribe(samples)
        }
        switch settings.language {
        case .uzbek:
            async let ruEn = russianEnglish()
            let uz = await uzbekEngine?.uzbekOnly(samples)
            let p = await ruEn
            let switchTo = p.flatMap { LanguageSwitch.target(WakePhrase.strip($0.text)) }
            // English or Russian in Uzbek mode is not answered — no fallback outside Mixed (owner 2026-11-14).
            if let p, Self.saidInRussianOrEnglish(p, uzbek: uz?.text) {
                return Heard(text: p.text, uzbek: false, output: p, switchTo: switchTo, outside: true)
            }
            if let uz, !uz.text.isEmpty { return Heard(text: uz.text, uzbek: true, output: uz, switchTo: switchTo) }
            return p.map { Heard(text: $0.text, uzbek: false, output: $0, switchTo: switchTo) }
        case .russian, .english:
            // tinyasr has no confidence to flag a possible "o'zbekchaga o't", so the uz model hears every turn, alongside.
            let engine = uzbekEngine
            async let uzbekCheck: Transcriber.Output? = engine?.uzbekOnly(samples)
            guard let p = await russianEnglish() else { return nil }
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

    /// Uzbek mode: the Russian/English model heard words and neither its words nor the Uzbek model's read as Uzbek —
    /// the same signals Mixed mode trusts. tinyasr has no confidence: the word checks decide, and one word is too little
    /// to judge (as in `outsideMode`) — "bas", "jim", "boshla" are Uzbek commands the word list doesn't know. tinylid was
    /// tried as a veto here (2026-12-04, the owner's 551 logged utterances) and was not clearly better: his Uzbek turned
    /// away 3 times instead of 4 of 75, but Russian/English caught 287 instead of 311 of 476 (tinylid alone: 6 and 289).
    nonisolated static func saidInRussianOrEnglish(_ russianEnglish: Transcriber.Output, uzbek: String?) -> Bool {
        russianEnglish.text.split(whereSeparator: { !$0.isLetter && $0 != "'" }).count >= 2
            && !UzbekText.mostlyUzbek(russianEnglish.text)
            && !(uzbek.map { UzbekText.mostlyUzbek($0) || UzbekText.uzbekWord($0) } ?? false)
    }

    /// Which language the reply is in (owner 2026-11-14). Russian / English: theirs. Uzbek: the reply language chosen in
    /// Settings (Uzbek by default since 2026-12-15). Mixed — the only mode with a fallback: Uzbek in that reply
    /// language, Russian or English in their own.
    nonisolated static func replyLanguage(mode: AppSettings.AssistantLanguage, uzbekReply: AppSettings.UzbekReply,
                                          heardUzbek: Bool, said: String, session: SpokenLanguage?) -> SpokenLanguage {
        switch mode {
        case .russian, .english: return mode.reply(uzbekReply) ?? .english
        case .uzbek: return uzbekReply.language
        case .automatic:
            return heardUzbek && !said.isEmpty ? uzbekReply.language : SpokenLanguage.resolve(said, session: session)
        }
    }

    /// One language per mode, no fallback (owner 2026-11-14: "Russian chosen and English spoken — don't answer, just
    /// say it wasn't understood"). Russian mode takes only Russian, English mode only English: two or more words in the
    /// other alphabet, or Uzbek words, are outside. Uzbek mode decides in `hear`; Mixed takes everything.
    nonisolated static func outsideMode(_ mode: AppSettings.AssistantLanguage, said: String) -> Bool {
        guard said.split(separator: " ").count >= 2 else { return false }
        switch mode {
        case .russian: return SpokenLanguage.detect(said) == .english || UzbekText.mostlyUzbek(said)
        case .english: return SpokenLanguage.detect(said) == .russian || UzbekText.mostlyUzbek(said)
        case .uzbek, .automatic: return false
        }
    }

    /// The Uzbek reply language as chosen, but Russian when no Uzbek voice is on this Mac (Gapiring missing from a
    /// build): an Uzbek reply would be silent, text only.
    var uzbekReply: AppSettings.UzbekReply {
        settings.uzbekReply == .uzbek && Voices.usable(for: .uzbek).isEmpty ? .russian : settings.uzbekReply
    }

    /// Switches Aethera's language and says so in the new one.
    func switchLanguage(to target: AppSettings.AssistantLanguage) -> (spoken: String, language: SpokenLanguage) {
        settings.language = target
        let reply = target.reply(uzbekReply) ?? context.language ?? .english
        let spoken = LanguageSwitch.confirmation(target, reply: reply)
        model.card = NotchCard(kind: .result, symbol: "globe", title: spoken)
        Log.assistant.notice("language switched by voice: \(target.rawValue, privacy: .public)")
        return (spoken, reply)
    }
}
