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
