import Foundation
import Testing
@testable import Aethera

/// Owner 2026-11-14 (Uzbek mode): every reply was English text read by the Russian voice — Uzbek speech should be
/// answered in Russian, English speech in English, and the words must always be in the voice's language.
@Suite("Reply language matches the voice")
struct LanguageMatchTests {
    @Test("Reply language: every mode its own — Uzbek in Uzbek (2026-12-15: no Russian/English pick); only Mixed follows the speech")
    func replyLanguage() {
        let pick = { (mode: AppSettings.AssistantLanguage, uzbek: Bool, said: String) in
            AssistantController.replyLanguage(mode: mode, heardUzbek: uzbek, said: said, session: nil)
        }
        #expect(pick(.uzbek, true, "YouTube'ni och") == .uzbek)
        #expect(pick(.uzbek, false, "Open YouTube") == .uzbek)  // the mode decides, not the words
        #expect(pick(.russian, false, "Открой YouTube") == .russian)
        #expect(pick(.english, false, "Open YouTube") == .english)
        #expect(pick(.automatic, true, "YouTube'ni och") == .uzbek)  // Uzbek heard in Mixed: Uzbek back
        #expect(pick(.automatic, false, "What's the weather like tomorrow") == .english)
        #expect(pick(.automatic, false, "Какая погода завтра") == .russian)
        // After an Uzbek turn in Mixed, a short Russian line not heard as Uzbek is answered in Russian.
        #expect(AssistantController.replyLanguage(mode: .automatic, heardUzbek: false, said: "Какая погода завтра",
                                                  session: .uzbek) == .russian)
        #expect(AssistantController.replyLanguage(mode: .automatic, heardUzbek: false, said: "Okay, bye",
                                                  session: .english) == .english)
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
        // Times, decimals and grouped numbers reach the number reader whole (review: "o'n olti: to'rt").
        let numbers = "Hozir soat 16:04. Narx 2.5 foizga oshdi, jami 1.500.000 soʻm. Uchrashuv 14:00–15:30."
        let said = Speaker.voiced(numbers, language: .uzbek)
        #expect(said.count == 1 && said[0].text == numbers)
        let words = UzbekNumbers.spoken(said[0].text)
        #expect(!words.contains(where: \.isNumber) && !words.contains(":") && words.contains("ikki yarim"), "\(words)")
        // Outside an Uzbek reply only plainly Uzbek pieces get the Uzbek voice: an Irish name is not Uzbek.
        #expect(Speaker.voiced("I called O'Brien today.", language: .english).map(\.language) == [.english])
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
            // Written as Uzbek is written (oʻ gʻ); only Gapiring's input turns them into the apostrophe it was taught.
            #expect(uz.range(of: #"[OoGg]['’‘`]"#, options: .regularExpression) == nil, "write oʻ/gʻ in \(uz)")
        }
        #expect(Persona.timerSet("five minutes", seconds: 300, .uzbek) == "Taymer 5 daqiqaga qoʻyildi.")
        #expect(Persona.uzbekDuration(90) == "1 daqiqa 30 soniya")
        #expect(UzbekNumbers.spoken(Persona.timerSet("", seconds: 300, .uzbek)) == "Taymer besh daqiqaga qoʻyildi.")
    }

    @Test("The router gate's Uzbek-reply check passes Uzbek and fails what the Uzbek voice can't say as it stands")
    func readsUzbek() {
        #expect(CommandBrain.readsUzbek("Taymer 5 daqiqaga qoʻyildi."))
        #expect(CommandBrain.readsUzbek("Batareya 84 foiz, quvvatlanmoqda."))
        #expect(CommandBrain.readsUzbek("Musiqa pauzada, tinchlik qaror topdi."))  // the gate's own first misses
        #expect(CommandBrain.readsUzbek("Diskingizda 494 GB dan 112 GB boʻsh joy qolgan."))
        #expect(!CommandBrain.readsUzbek("Timer set for 5 minutes."))  // English facts that weren't put into Uzbek
        #expect(!CommandBrain.readsUzbek("Таймер на 5 минут."))
        #expect(!CommandBrain.readsUzbek(""))
        #expect(UzbekNumbers.spoken("0.125") == "nol butun mingdan " + UzbekNumbers.spoken("125"))
        let quit = Intent(tool: .appControl, args: ["quit", "Telegram"])
        #expect(SelfTest.sampleFacts(quit, command: "Telegramni yop", .uzbek) == Told(facts: "Quitting Telegram.", line: "Telegram ilovasini yopyapman."))
    }

    @Test("No fallback outside Mixed: English in Russian mode, Russian in English mode, Uzbek in either is not answered")
    func outsideMode() {
        #expect(AssistantController.outsideMode(.russian, said: "What's the weather like tomorrow"))
        #expect(!AssistantController.outsideMode(.russian, said: "Открой YouTube, пожалуйста"))  // a brand name is fine
        #expect(!AssistantController.outsideMode(.russian, said: "Закрой Spotify."))  // more Latin letters, still Russian (2026-12-15)
        #expect(AssistantController.outsideMode(.russian, said: "We ruby music."))
        #expect(AssistantController.outsideMode(.english, said: "Какая погода завтра"))
        #expect(AssistantController.outsideMode(.russian, said: "Ertaga ob-havo qanday bo'ladi"))
        #expect(!AssistantController.outsideMode(.english, said: "Open Telegram"))  // said the same in Uzbek (2026-12-15)
        #expect(!AssistantController.outsideMode(.automatic, said: "What's the weather like tomorrow"))
        #expect(!AssistantController.outsideMode(.russian, said: "YouTube"))  // one word: too little to judge
        #expect(LanguageSwitch.notUnderstood(.russian, reply: .russian).contains("русский"))
        #expect(LanguageSwitch.notUnderstood(.uzbek, reply: .russian).contains("узбекский"))
    }

    @Test("Uzbek lines and wordings are judged as Uzbek: negation by -ma-, oʻchir as turn off, instant lines get in")
    func uzbekFactCheck() {
        #expect(CommandBrain.keepsFacts("Telegram ishlamayapti.", of: "Telegram isn't running."))
        #expect(CommandBrain.keepsFacts("Telegram topilmadi.", of: "Couldn't find Telegram."))
        #expect(CommandBrain.keepsFacts("Safari yopilmadi.", of: "Safari didn't quit."))
        #expect(CommandBrain.keepsFacts("Ovoz oʻchirildi.", of: "Sound muted."))
        #expect(!CommandBrain.keepsFacts("Telegram ishlayapti.", of: "Telegram isn't running."))  // the "not" lost
        #expect(!CommandBrain.keepsFacts("Fayl oʻchirib tashlandi.", of: "Opened report.pdf."))  // a delete claimed
        #expect(CommandBrain.acceptableLine("Labbay, eshitaman.", language: .uzbek))
        #expect(CommandBrain.acceptableLine("Xayr, koʻrishguncha!", language: .uzbek))
        #expect(!CommandBrain.acceptableLine("Xayrli tun!", language: .uzbek))  // by the clock, wrong half the day
        #expect(!CommandBrain.acceptableLine("I'm listening.", language: .uzbek))
        #expect(!CommandBrain.acceptableLine("Слушаю.", language: .uzbek))
        #expect(!CommandBrain.readsUzbek("Sound muted.") && !CommandBrain.readsUzbek("Quitting Safari."))  // get translated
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
