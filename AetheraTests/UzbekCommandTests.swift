import Foundation
import Testing
@testable import Aethera

/// Uzbek voice commands (owner 2026-11-14: speak Uzbek, get the reply in Russian or English). Since 2026-12-14 the
/// request goes to the rules and the AI as said (bench/router_tests_uz.json); code turns number words into digits.
@Suite("Uzbek commands")
struct UzbekCommandTests {
    @Test("Number words become digits in code, endings kept; ordinary words that start like numbers stay")
    func numbers() {
        #expect(UzbekNumbers.digits(in: "Soat oltida eslat") == "Soat 6da eslat")
        #expect(UzbekNumbers.digits(in: "O'n yettini yigirma uchga ko'paytir") == "17ni 23ga ko'paytir")
        #expect(UzbekNumbers.digits(in: "Oʻn daqiqalik taymer") == "10 daqiqalik taymer")
        #expect(UzbekNumbers.digits(in: "Bobur bilan uchrashuv biroz kech") == "Bobur bilan uchrashuv biroz kech")
        #expect(UzbekNumbers.digits(in: "besh daqiqaga") == "5 daqiqaga")
    }

    @Test("Uzbek is answered in Uzbek even when an old build saved a Russian or English pick (PM 2026-12-15)")
    @MainActor func replyLanguage() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("russian", forKey: "uzbek.reply")
        defaults.set("uzbek", forKey: "assistant.language")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.language.reply == .uzbek)
        #expect(AssistantController.replyLanguage(mode: settings.language, heardUzbek: true, said: "Musiqani yoq",
                                                  session: .russian) == .uzbek)
        #expect(LegacyCleanup.retiredDefaults.contains("uzbek.reply"))  // and the old pick leaves at install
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
}

/// Uzbek quick commands need no AI request since the reading into English went (2026-12-14): exact arguments, because
/// the bench's substring needles would pass "YouTubeni" for "youtube" too.
@Suite("Uzbek rules")
struct UzbekRuleTests {
    @Test("A timer gets one duration in English words TimeParser reads; a time of day or two units go to the AI")
    func timer() {
        #expect(RuleRouter.route("5 daqiqaga taymer qo'y") == Intent(tool: .timerSet, args: ["5 minutes"]))
        #expect(RuleRouter.route("10 daqiqalik taymer qo'y") == Intent(tool: .timerSet, args: ["10 minutes"]))
        #expect(RuleRouter.route("1 soatga taymer qo'y") == Intent(tool: .timerSet, args: ["1 hour"]))
        #expect(TimeParser.duration("5 minutes") == 300)
        #expect(TimeParser.duration("1 hour") == 3600)
        #expect(RuleRouter.route("Soat 6da taymer qo'y") == nil)
        #expect(RuleRouter.route("1 soat 30 daqiqaga taymer qo'y") == nil)
    }

    @Test("Music words act on the player; a bare 'no' (yo'q / yoq) never starts music")
    func music() {
        #expect(RuleRouter.route("Musiqani to'xtat") == Intent(tool: .musicControl, args: ["pause"]))
        #expect(RuleRouter.route("Musiqani toʻxtat") == Intent(tool: .musicControl, args: ["pause"]))  // oʻ spelling
        #expect(RuleRouter.route("Musiqani yoq") == Intent(tool: .musicControl, args: ["play"]))
        #expect(RuleRouter.route("Keyingi qo'shiqqa o't") == Intent(tool: .musicControl, args: ["next"]))
        #expect(RuleRouter.route("Yo'q") == nil)
        #expect(RuleRouter.route("Yoq") == nil)
    }

    @Test("'Ovozni o'chir' mutes the Mac — it is not a music pause")
    func volume() {
        #expect(RuleRouter.route("Ovozni balandroq qil") == Intent(tool: .volumeSet, args: ["up"]))
        #expect(RuleRouter.route("Ovozni pasaytir") == Intent(tool: .volumeSet, args: ["down"]))
        #expect(RuleRouter.route("Ovozni o'chir") == Intent(tool: .volumeSet, args: ["mute"]))
        #expect(RuleRouter.route("Ovozni 30 ga qo'y") == Intent(tool: .volumeSet, args: ["30"]))
    }

    @Test("'X ni och' opens X without its case ending; files, 'buni' and 'close the tab' go to the AI")
    func open() {
        #expect(RuleRouter.route("YouTubeni och") == Intent(tool: .browserOpen, args: ["YouTube"]))
        #expect(RuleRouter.route("Instagramni oching") == Intent(tool: .browserOpen, args: ["Instagram"]))
        #expect(RuleRouter.route("Geminini och") == Intent(tool: .browserOpen, args: ["Gemini"]))
        // The ending is often left out, and some names end in "ni": the whole word is tried first.
        #expect(RuleRouter.route("Gemini och") == Intent(tool: .browserOpen, args: ["Gemini"]))
        #expect(RuleRouter.route("Gemini'ni och") == Intent(tool: .browserOpen, args: ["Gemini"]))
        #expect(RuleRouter.route("Safari och") == Intent(tool: .browserOpen, args: ["Safari"]))
        #expect(RuleRouter.route("Telegram ni och") == Intent(tool: .browserOpen, args: ["Telegram"]))
        #expect(RuleRouter.route("Google Chrome'ni och") == Intent(tool: .browserOpen, args: ["Google Chrome"]))
        #expect(RuleRouter.route("Yo'q, YouTubeni och") == Intent(tool: .browserOpen, args: ["YouTube"]))
        #expect(RuleRouter.route("Buni och") == nil)
        #expect(RuleRouter.route("Hisobot faylini och") == nil)
        #expect(RuleRouter.route("Bu tabni yop") == nil)
    }

    @Test("Stop, quiet and goodbye in Uzbek still end the reply or the talk — they used to arrive as English")
    func conversationWords() {
        #expect(Conversation.isStop("To'xta"))
        #expect(Conversation.isStop("Kutib tur"))
        #expect(!Conversation.isStop("Musiqani to'xtat"))  // the music, not Aethera
        #expect(Conversation.isDismiss("Jim bo'l"))
        #expect(Conversation.isClosing("Rahmat, bo'ldi"))
        #expect(Conversation.isClosing("Xo'p, rahmat"))
        #expect(!Conversation.isClosing("Yo'q, YouTubeni och"))
    }

    @Test("An AI route that acts needs an Uzbek verb for that kind of action, as in English and Russian")
    func guard_() {
        #expect(Intent(tool: .appControl, args: ["quit", "Telegram"]).guarded(for: "Telegramni yop").tool == .appControl)
        #expect(Intent(tool: .webSearch, args: ["dollar kursi"]).guarded(for: "Internetdan dollar kursini top").tool
            == .webSearch)
        #expect(Intent(tool: .browserOpen, args: ["telegram"]).guarded(for: "Telegram haqida gapirib ber").tool == .answer)
        #expect(Intent(tool: .browserOpen, args: ["safari"]).guarded(for: "Qaysi dasturlar ochiq").tool == .answer)
        #expect(Intent(tool: .webSearch, args: ["movies"]).guarded(for: "What are the top movies?").tool == .answer)
    }
}

/// "Close the deal with Akmal" quit an app (owner's test, 2026-12-14): close / quit / закрой / yop act on an app only
/// when an app's name follows — by rule, and when the AI routes it.
@Suite("Quit needs an app")
struct QuitNeedsAppTests {
    @Test("Running apps count by their name or a whole word of it, so \"Quit Word\" and \"Quit Code\" still quit — \"the chat\" is not ChatGPT")
    func runningApps() {
        let running = ["Microsoft Word", "Code", "ChatGPT"]
        #expect(AppLauncher.isAppName("Word", running: running))
        #expect(AppLauncher.isAppName("code", running: running))
        #expect(AppLauncher.isAppName("Microsoft Word", running: running))
        #expect(!AppLauncher.isAppName("the chat", running: running))
        #expect(!AppLauncher.isAppName("the deal", running: running))
        // Said in Russian, Word and Excel are names we know even when they aren't running.
        #expect(AppLauncher.isAppName("Ворд", running: []))
        #expect(RuleRouter.route("Закрой Ворд") == Intent(tool: .appControl, args: ["quit", "ворд"]))
    }

    @Test("The rules quit, hide or switch to an app by name, and leave everything else to the AI")
    func rules() {
        #expect(RuleRouter.route("Quit Safari") == Intent(tool: .appControl, args: ["quit", "safari"]))
        #expect(RuleRouter.route("Закрой Телеграм") == Intent(tool: .appControl, args: ["quit", "телеграм"]))
        #expect(RuleRouter.route("Close the deal with Akmal") == nil)
        #expect(RuleRouter.route("Закрой сделку с Акмалем") == nil)
        #expect(RuleRouter.route("Switch to the next slide") == nil)
        #expect(RuleRouter.route("Bitimni yopib qo'y") == nil)
    }

    @Test("An AI route to app_control without an app's name becomes a question, in English, Russian and Uzbek")
    func guarded() {
        #expect(Intent(tool: .appControl, args: ["quit", "the deal"]).guarded(for: "Close the deal with Akmal").tool
            == .answer)
        #expect(Intent(tool: .appControl, args: ["quit", "сделка"]).guarded(for: "Закрой сделку").tool == .answer)
        #expect(Intent(tool: .appControl, args: ["quit", "bitim"]).guarded(for: "Bitimni yopib qo'y").tool == .answer)
        #expect(Intent(tool: .appControl, args: ["quit", "Chrome"]).guarded(for: "Закрой Хром").tool == .appControl)
    }
}
