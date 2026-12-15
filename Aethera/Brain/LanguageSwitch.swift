import Foundation

/// "Switch to Russian" / "переключись на узбекский" / "o'zbekchaga o't" — Aethera's language changed by voice
/// (owner 2026-11-14: one language at a time, switchable by voice, reliably). Only a short sentence that is about
/// switching counts — the whole utterance — so "translate this to Russian" or "reply to Ali in Russian" never switch.
enum LanguageSwitch {
    nonisolated static func target(_ said: String) -> AppSettings.AssistantLanguage? {
        let s = said.lowercased().replacingOccurrences(of: #"[ʻʼ’‘`´]"#, with: "'", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        // The whole short sentence must be the switch: "reply to Ali in Russian" or "use English for the email" are
        // commands, not a language change.
        let english = #"^(please |can you |could you )?(switch|change|talk|speak|answer|reply|respond)( back)?( to me)?( (to|in|into))? (russian|english|uzbek)( (please|now|from now on|mode))?$|^(russian|english|uzbek)( mode)?( please)?$"#
        let russian = #"^(давай |пожалуйста )?(переключись|переключи|перейди|говори|отвечай)( со мной)? ?(на |по-)?(русск|английск|узбекск)[а-яё]*( язык[а-яё]*)?( пожалуйста)?$|^по-(русски|английски|узбекски)( пожалуйста)?$"#
        let uzbek = #"^(iltimos )?(rus|ingliz|o'?zbek)(cha|chaga|chada|tiliga|tilida|tilda)( (gapir|gapiring|gaplash|gaplashaylik|o't|o'ting|o'tamiz|o'tkaz|javob ber|javob bering))?$"#
        for pattern in [english, russian, uzbek] where s.range(of: pattern, options: .regularExpression) != nil {
            if s.range(of: #"russian|русск|^(iltimos )?rus"#, options: .regularExpression) != nil { return .russian }
            if s.range(of: #"english|английск|ingliz"#, options: .regularExpression) != nil { return .english }
            if s.range(of: #"uzbek|узбекск|o'?zbek"#, options: .regularExpression) != nil { return .uzbek }
        }
        return nil
    }

    /// The router's argument: what was asked for in words `target` doesn't know.
    nonisolated static func named(_ language: String) -> AppSettings.AssistantLanguage? {
        switch language.lowercased() {
        case "russian": .russian
        case "english": .english
        case "uzbek": .uzbek
        case "all": .automatic
        default: nil
        }
    }

    /// Words in another language than the mode's (owner 2026-11-14): only this — no answer, no action. Short, and in the
    /// language the mode speaks.
    nonisolated static func notUnderstood(_ mode: AppSettings.AssistantLanguage, reply: SpokenLanguage) -> String {
        switch mode {
        case .russian: "Не понял — сейчас я понимаю только русский."
        case .english: "Sorry, I didn't understand — I'm only listening in English right now."
        case .uzbek: Persona.pick(reply, ru: "Не понял — сейчас я слушаю только узбекский.",
                                  uz: "Tushunmadim — hozir faqat oʻzbekcha tinglayapman.",
                                  en: "Sorry, I didn't understand — I'm only listening in Uzbek right now.")
        case .automatic: Persona.pick(reply, ru: "Не понял, повторите, пожалуйста.", uz: "Tushunmadim, qaytaring, iltimos.",
                                      en: "Sorry, I didn't catch that.")
        }
    }

    /// The confirmation, in the language Aethera now speaks.
    nonisolated static func confirmation(_ to: AppSettings.AssistantLanguage, reply: SpokenLanguage) -> String {
        switch to {
        case .russian: "Хорошо, теперь говорю по-русски."
        case .english: "Okay — English from now on."
        case .uzbek: Persona.pick(reply, ru: "Хорошо, теперь слушаю узбекский и отвечаю по-русски.",
                                  uz: "Xoʻp — endi oʻzbekcha gaplashamiz.",
                                  en: "Okay — I'm listening in Uzbek now and answering in English.")
        case .automatic: Persona.pick(reply, ru: "Хорошо, снова понимаю все три языка.",
                                      uz: "Xoʻp — yana uchala tilni tushunaman.", en: "Okay — back to all three languages.")
        }
    }
}
