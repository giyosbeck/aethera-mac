import Foundation
import Testing
@testable import Aethera

/// Uzbek voice commands (owner 2026-11-14: speak Uzbek, get the reply in Russian or English). The local router knew
/// 1 of 12 Uzbek commands; read into English by the 4B it gets 35 of 40 (bench/router_tests_uz.json). Code keeps the
/// owner's own Uzbek words for anything that is sent or written, and turns number words into digits itself.
@Suite("Uzbek commands")
struct UzbekCommandTests {
    @Test("The reading is two lines; the words to send are kept only if he really said them")
    func parse() {
        let said = "Akmalga telegramda yoz: soat 8 da qo'ng'iroq qilamiz"
        let r = UzbekCommand.parse("COMMAND: Message Akmal on Telegram: we'll call at 8\nTEXT: soat 8 da qo'ng'iroq qilamiz",
                                   original: said)
        #expect(r == .init(command: "Message Akmal on Telegram: we'll call at 8", payload: "soat 8 da qo'ng'iroq qilamiz"))
        // The model made up words he never said: the command stays, the made-up text is dropped.
        let invented = UzbekCommand.parse("COMMAND: Message Akmal\nTEXT: ertaga uchrashamiz", original: said)
        #expect(invented?.payload == nil)
        #expect(UzbekCommand.parse("command: Turn the music off\ntext: NONE", original: "Musiqani o'chir")?.payload == nil)
        #expect(UzbekCommand.parse("I don't know", original: said) == nil)  // no command line: nothing to route
    }

    @Test("Apostrophe spellings of oʻ/gʻ don't break the 'did he say it' check")
    func apostrophes() {
        #expect(UzbekCommand.saidIn("Sardorga yubor: ertaga ofisda boʻlaman", "ertaga ofisda bo'laman"))
        #expect(!UzbekCommand.saidIn("Sardorga yubor: ertaga ofisda bo'laman", "kechqurun kelaman"))
    }

    @Test("His Uzbek words go where the action reads its text — send, reminder, note, memory — nowhere else")
    func payloadSlots() {
        let send = UzbekCommand.withPayload(Intent(tool: .telegramSend, args: ["Akmal", "we'll call at 8"]), "soat 8 da")
        #expect(send.args == ["Akmal", "soat 8 da"])
        let remind = UzbekCommand.withPayload(Intent(tool: .reminderCreate, args: ["tomorrow 09:00", "buy bread"]), "non olish")
        #expect(remind.args == ["tomorrow 09:00", "non olish"])  // the time the router read stays
        let note = UzbekCommand.withPayload(Intent(tool: .notesCreate, args: ["demo on Friday"]), "juma kuni demo")
        #expect(note.args == ["juma kuni demo"])
        let music = Intent(tool: .musicControl, args: ["pause"])
        #expect(UzbekCommand.withPayload(music, "musiqani") == music)
        #expect(UzbekCommand.withPayload(send, nil) == send)
    }

    @Test("Number words become digits in code, endings kept; ordinary words that start like numbers stay")
    func numbers() {
        #expect(UzbekNumbers.digits(in: "Soat oltida eslat") == "Soat 6da eslat")
        #expect(UzbekNumbers.digits(in: "O'n yettini yigirma uchga ko'paytir") == "17ni 23ga ko'paytir")
        #expect(UzbekNumbers.digits(in: "Oʻn daqiqalik taymer") == "10 daqiqalik taymer")
        #expect(UzbekNumbers.digits(in: "Bobur bilan uchrashuv biroz kech") == "Bobur bilan uchrashuv biroz kech")
        #expect(UzbekNumbers.digits(in: "besh daqiqaga") == "5 daqiqaga")
    }

    @Test("Uzbek replies come in Russian unless he picks English")
    @MainActor func replyLanguage() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).uzbekReply.language == .russian)
        AppSettings(defaults: defaults).uzbekReply = .english
        #expect(AppSettings(defaults: defaults).uzbekReply.language == .english)
    }
}

@Suite("Is it Uzbek?")
struct UzbekWordsGateTests {
    @Test("Uzbek-model Uzbek reads as Uzbek; Russian it wrote in Latin letters doesn't (that beat Parakeet 10 of 60 times)")
    func uzbekOrNot() {
        let lex: Set = ["musiqani", "och", "yop", "ertaga", "soat", "da"]
        #expect(UzbekText.mostlyUzbek("Musiqani to'xtat", lexicon: lex))
        #expect(UzbekText.mostlyUzbek("YouTubeni och", lexicon: lex))  // case ending -ni
        #expect(!UzbekText.mostlyUzbek("Otkroy yutub pozhaluysta", lexicon: lex))
        #expect(!UzbekText.mostlyUzbek("Open the browser", lexicon: lex))
        #expect(!UzbekText.mostlyUzbek("och", lexicon: lex))  // one word: too little to tell
        // His first live Uzbek questions (2026-11-14): verb endings decide them.
        #expect(UzbekText.mostlyUzbek("o'zingni qanaqa his qilyapsan?", lexicon: ["qanaqa"]))
        #expect(UzbekText.mostlyUzbek("sen hozir o'zbekchani tushunyapsanmi", lexicon: ["sen", "hozir"]))
        #expect(UzbekText.mostlyUzbek("o'zbekcha o'rgatyapman da, shoshilmanglar", lexicon: []))
        #expect(!UzbekText.mostlyUzbek("what? bye bro, bye", lexicon: lex))
    }

    @Test("The bundled word list is there (else every Uzbek command would fall back to the Russian/English model)")
    func listShips() {
        #expect(UzbekText.vocabulary.count > 500)
        #expect(UzbekText.vocabulary.contains("och"))
    }

    @Test("Short Uzbek answers to 'Shall I?' work without the Uzbek model: ha, xo'p, mayli / yo'q, kerak emas")
    func yesNo() {
        for y in ["Ha", "Xo'p", "Mayli", "Albatta", "Ха"] { #expect(Conversation.isYes(y), "\(y)") }
        for n in ["Yo'q", "Yoq", "Kerak emas", "Bekor qil"] { #expect(Conversation.isNo(n), "\(n)") }
    }
}
