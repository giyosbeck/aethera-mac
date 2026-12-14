import Foundation
import Testing
@testable import Aethera

/// Owner 2026-11-14 (Uzbek mode): every reply was English text read by the Russian voice — Uzbek speech should be
/// answered in Russian, English speech in English, and the words must always be in the voice's language.
@Suite("Reply language matches the voice")
struct LanguageMatchTests {
    @Test("Reply language: RU and EN their own, UZ the Settings choice (Russian by default), only Mixed follows the speech")
    func replyLanguage() {
        let pick = { (mode: AppSettings.AssistantLanguage, uzbek: Bool, said: String) in
            AssistantController.replyLanguage(mode: mode, uzbekReply: .russian, heardUzbek: uzbek, said: said, session: nil)
        }
        #expect(pick(.uzbek, true, "Open YouTube") == .russian)  // his Uzbek, read into English, answered in Russian
        #expect(pick(.russian, false, "Открой YouTube") == .russian)
        #expect(pick(.english, false, "Open YouTube") == .english)
        #expect(pick(.automatic, true, "Open YouTube") == .russian)
        #expect(pick(.automatic, false, "What's the weather like tomorrow") == .english)
        #expect(pick(.automatic, false, "Какая погода завтра") == .russian)
        #expect(AssistantController.replyLanguage(mode: .uzbek, uzbekReply: .english, heardUzbek: true,
                                               said: "Open YouTube", session: nil) == .english)
        // Uzbek chosen (the default): Uzbek mode and Uzbek heard in Mixed are answered in Uzbek; Russian in Mixed isn't.
        let uz = { (mode: AppSettings.AssistantLanguage, uzbek: Bool, said: String) in
            AssistantController.replyLanguage(mode: mode, uzbekReply: .uzbek, heardUzbek: uzbek, said: said, session: nil)
        }
        #expect(uz(.uzbek, true, "YouTube'ni och") == .uzbek)
        #expect(uz(.automatic, true, "YouTube'ni och") == .uzbek)
        #expect(uz(.automatic, false, "Какая погода завтра") == .russian)
    }

    @Test("An Uzbek reply is not 'in the wrong language': no translation request, no English nudge, first sentence early")
    func uzbekNeedsNoTranslation() {
        #expect(!CommandBrain.needsTranslation("Taymer besh daqiqaga qoʻyildi.", to: .uzbek))
        #expect(!CommandBrain.needsTranslation("Pauza.", to: .uzbek))  // too little to call English
        #expect(!CommandBrain.needsTranslation("YouTube ochildi.", to: .uzbek))  // a brand name is fine
        #expect(CommandBrain.needsTranslation("I can't reach the AI right now — try again.", to: .uzbek))
        #expect(CommandBrain.needsTranslation("Timer set for 5 minutes.", to: .uzbek))  // facts kept as they came
        #expect(CommandBrain.needsTranslation("Сейчас в Ташкенте плюс восемнадцать.", to: .uzbek))
        // The other languages keep their old rule.
        #expect(CommandBrain.needsTranslation("Taymer besh daqiqaga qoʻyildi.", to: .russian))
        #expect(!CommandBrain.needsTranslation("Готово.", to: .russian))
    }

    @Test("Who reads what: Uzbek pieces get the Uzbek voice in Latin, a Russian quote in an Uzbek reply the Russian one")
    func voices() {
        #expect(Speaker.voiced("It's five o'clock.", language: .english).map(\.language) == [.english])
        let quoted = Speaker.voiced("Saida wrote: Salom dada, qachon kelasiz?", language: .english)
        #expect(quoted.map(\.language) == [.english, .uzbek])
        let reply = Speaker.voiced("Tayyor. Ali yozdi: Привет, я дома. Yana nima kerak?", language: .uzbek)
        #expect(reply.map(\.language) == [.uzbek, .russian, .uzbek])
        #expect(Speaker.voiced("Салом, дўстим!", language: .uzbek).map(\.text) == ["Salom, do'stim!"])
        // A whole Uzbek reply stays one part, so its sentences are rendered back to back.
        #expect(Speaker.voiced("Pauza. Keyingi trek qoʻyildi.", language: .uzbek).count == 1)
    }

    @Test("Every line said from code has its own Uzbek: an English line in the Uzbek voice comes out as gibberish")
    func uzbekLines() {
        let d = Date(timeIntervalSince1970: 1_765_800_000)
        let lines: [(SpokenLanguage) -> String] = [
            { Persona.emergency(.ack, $0) }, { Persona.emergency(.goodbye, $0) }, { Persona.opening("YouTube", $0) },
            { Persona.music("pause", $0) }, { Persona.music("next", $0) }, { Persona.music("previous", $0) },
            { Persona.music("play", $0) }, { Persona.timerSet("5 minutes", seconds: 300, $0) }, { Persona.timerDone($0) },
            { Persona.found("report.pdf", $0) }, { Persona.now(d, date: true, $0) }, { Persona.now(d, date: false, $0) },
            { Persona.whichFile($0) }, { Persona.notFound("report", $0) }, { Persona.notConnected($0) },
            { Persona.aiTrouble(LLMError.notConnected, $0) }, { Persona.didNotCatch($0) }, { Persona.searching("x", $0) },
            { Persona.failed($0) }, { Persona.smallTalk("what are you doing", $0) ?? "" }, { SelfKnowledge.spokenSkills($0) },
            { SmallTalk.reply("how are you", $0) ?? "" }, { SmallTalk.reply("hello", $0, now: d) ?? "" },
            { LanguageSwitch.notUnderstood(.uzbek, reply: $0) }, { LanguageSwitch.confirmation(.uzbek, reply: $0) },
        ]
        for line in lines {
            let uz = line(.uzbek)
            #expect(uz != line(.english) && uz != line(.russian), "\(uz)")
            #expect(!uz.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }, "Cyrillic in \(uz)")
        }
        #expect(Persona.timerSet("five minutes", seconds: 300, .uzbek) == "Taymer 5 daqiqaga qoʻyildi.")
        #expect(Persona.uzbekDuration(90) == "1 daqiqa 30 soniya")
        #expect(UzbekNumbers.spoken(Persona.timerSet("", seconds: 300, .uzbek)) == "Taymer besh daqiqaga qoʻyildi.")
    }

    @Test("No fallback outside Mixed: English in Russian mode, Russian in English mode, Uzbek in either is not answered")
    func outsideMode() {
        #expect(AssistantController.outsideMode(.russian, said: "What's the weather like tomorrow"))
        #expect(!AssistantController.outsideMode(.russian, said: "Открой YouTube, пожалуйста"))  // a brand name is fine
        #expect(AssistantController.outsideMode(.english, said: "Какая погода завтра"))
        #expect(AssistantController.outsideMode(.russian, said: "Ertaga ob-havo qanday bo'ladi"))
        #expect(!AssistantController.outsideMode(.automatic, said: "What's the weather like tomorrow"))
        #expect(!AssistantController.outsideMode(.russian, said: "YouTube"))  // one word: too little to judge
        #expect(LanguageSwitch.notUnderstood(.russian, reply: .russian).contains("русский"))
        #expect(LanguageSwitch.notUnderstood(.uzbek, reply: .russian).contains("узбекский"))
    }

    @Test("English facts told in Russian keep their meaning; claims the facts don't make are still refused")
    func bilingualFactCheck() {
        #expect(CommandBrain.keepsFacts("Открыл YouTube.", of: "Opened YouTube."))
        #expect(!CommandBrain.keepsFacts("Запустил видео на весь экран.", of: "Window is full screen."))
        #expect(!CommandBrain.keepsFacts("Готово.", of: "Opened YouTube."))  // the action itself must be said
    }

    @Test("Text in the other language than the voice is caught; numbers and names alone are not")
    func needsTranslation() {
        #expect(CommandBrain.needsTranslation("Research on Bridge II is under way.", to: .russian))
        #expect(!CommandBrain.needsTranslation("Исследую Bridge II, это займёт пару минут.", to: .russian))
        #expect(!CommandBrain.needsTranslation("42", to: .russian))
        #expect(CommandBrain.sameNumbers("В 9:30 у вас встреча.", "You have a meeting at 9:30."))
        #expect(!CommandBrain.sameNumbers("В 9 у вас встреча.", "You have a meeting at 9:30."))
    }
}
