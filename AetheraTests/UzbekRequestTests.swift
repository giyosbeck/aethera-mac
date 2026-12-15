import Testing
@testable import Aethera

/// The AI understood these and the guard threw them away: asked for music twice in everyday Uzbek, Aethera said it was
/// putting it on and did nothing (owner's live talk, 2026-12-15). A guard that doesn't know how people talk is worse
/// than none, because the turn ends as an answer that sounds like a promise.
@Suite("Everyday Uzbek requests")
struct UzbekRequestTests {
    @Test("Helping verbs, short forms and Russian loans still ask for the action", arguments: [
        ("Muzika qo'y", Tool.musicControl), ("Yaxshi bir ashula qoʻyib ber", .musicControl),
        ("Spotifydan biror narsa qo'yvor", .musicControl), ("Boshqasini qo'y, bu yoqmadi", .musicControl),
        ("Mayli, o'zing tanlab birorta pesnya qo'yaver", .musicControl), ("Trekni almashtir", .musicControl),
        ("Charchadim bugun, bitta klip ko'raylik, qo'yib yubor", .musicControl),
        ("Telegramni ochib bergin", .appControl), ("Menga bitta Safarini ochaver", .appControl),
        ("Telegramni yopvor", .appControl), ("Chromeni yopib tashla", .appControl), ("Safaridan chiq", .appControl),
        ("Chromega o'tib ber", .appControl), ("Telegramni zapusk qil", .appControl),
        ("YouTubega kir", .browserOpen), ("Instagramni ochib yubor-chi", .browserOpen), ("Spotifyni ishga tushir", .browserOpen),
        ("Internetdan bir qarab ber, dollar kursi qancha ekan", .webSearch),
        ("Internetdan arzon aviabilet topib ber", .webSearch), ("Guglda bitta poisk qilib ber", .webSearch),
        ("Toshkentda qaysi kafelar yaxshi, internetdan ko'rib ber", .webSearch),
        ("Zvukni pasaytir", .volumeSet), ("Eshitilmayapti, kuchaytirib ber", .volumeSet), ("Sal sekinroq qil", .volumeSet),
        ("Gromkostni 50 qil", .volumeSet),
        ("Yarim soatga zasek qil", .timerSet), ("15 minut belgila", .timerSet), ("Menga 10 minut vaqt ol", .timerSet),
        ("Savdo faylidan dashboard qilib ber", .dashboardMake), ("Savdo Excelidan dashbord yasavor", .dashboardMake),
        ("Sotuv jadvalidan grafik chizib ber", .dashboardMake), ("Oylik hisobotdan dashboard tayyorla", .dashboardMake),
    ])
    func asked(_ said: String, _ tool: Tool) {
        // Quit, hide and switch also need an app's name: Finder is always one.
        let intent = Intent(tool: tool, args: tool == .appControl ? ["switch", "Finder"] : ["x"])
        #expect(intent.guarded(for: said).tool == tool)
    }

    /// Each with the action a careless router could pick: the guard is there for exactly this.
    @Test("Talking about a thing, or about what was done, is not asking for it", arguments: [
        ("Telegram haqida gapirib ber", Tool.browserOpen), ("YouTube qachon ochilgan?", .browserOpen),
        ("Bizning ofis soat nechada ochiladi?", .browserOpen), ("Qara, Safari degan sayohat bor ekan", .browserOpen),
        ("Internetdan qidirdim, topolmadim", .webSearch), ("Eng yaxshi top 10 kinolar qaysi?", .webSearch),
        ("Kechqurun bir yaxshi kitob topdim", .webSearch),
        ("Do'konni yopib uyga ketdim", .appControl), ("Bu ishni ertaga yopamiz", .appControl),
        ("Men uni ishlatmayman, yopiq turibdi", .appControl), ("Kecha Telegramni ochib o'tirgandim", .appControl),
        ("Ovozing menga yoqdi", .volumeSet), ("Bu bino juda baland", .volumeSet), ("Narxlar pasaydi", .volumeSet),
        ("Taymer degani nima?", .timerSet), ("Soat 10 da uchrashuvim bor", .timerSet),
        ("Dashboard nima degani?", .dashboardMake), ("Hisobotni kecha tayyorladim", .dashboardMake),
        ("Yangi telefon chiqibdi", .musicControl), ("Bugun juda charchadim", .musicControl),
    ])
    func onlyTalk(_ said: String, _ tool: Tool) {
        let intent = Intent(tool: tool, args: tool == .appControl ? ["quit", "Finder"] : ["x"])
        #expect(intent.guarded(for: said).tool == .answer)
    }

    @Test("The short ones need no AI request, with the player's name or a polite word around them too")
    func rules() {
        let play = Intent(tool: .musicControl, args: ["play"])
        for said in ["Muzika qo'y", "Muzikani yoqvor", "Ashula qoʻyib ber, iltimos", "Bo'pti, menga bitta muzika qo'yaver",
                     "Spotifydan ashula qo'yib ber"] {
            #expect(RuleRouter.route(said) == play, "\(said)")
        }
        #expect(RuleRouter.route("Muzikani to'xtatib tur") == Intent(tool: .musicControl, args: ["pause"]))
        #expect(RuleRouter.route("Keyingisini qo'y") == Intent(tool: .musicControl, args: ["next"]))
        #expect(RuleRouter.route("Avvalgi ashulani qo'y") == Intent(tool: .musicControl, args: ["previous"]))
        #expect(RuleRouter.route("Zvukni pasaytirvor") == Intent(tool: .volumeSet, args: ["down"]))
        #expect(RuleRouter.route("Xo'p, endi menga YouTubeni ochib yubor") == Intent(tool: .browserOpen, args: ["YouTube"]))
        // A song by name is not "play": the player can't look one up, so the AI has to say so.
        #expect(RuleRouter.route("Bahor degan muzikani qo'y") == nil)
        #expect(RuleRouter.route("Kecha muzika qo'ydim") == nil)
        #expect(RuleRouter.route("Boshlaylik, Safarini ochvor") == nil)  // not a site called "Boshlaylik, Safari"
        #expect(RuleRouter.route("Muzika haqida nima deysan") == nil)
    }

    @Test("Two or three Uzbek words are a command, not background noise: they share no word with the English descriptions")
    func short() {
        let quit = Intent(tool: .appControl, args: ["quit", "Telegram"])
        #expect(AssistantController.unlessNoise(quit, said: "Telegramni yop", command: "Telegramni yop", uzbek: true) == quit)
    }
}

/// An answer only talks. One that says "I'm putting it on now" leaves the user waiting for music that never comes.
@Suite("No promises in answers")
struct PromiseTests {
    @Test("The Uzbek reply check catches a promise or an offer to act…", arguments: [
        "Mayli, hozir Spotifyni ochib musiqa qoʻyaman.", "Ijrochini ayting, Spotifydan topib qo'yib beraman.",
        "Shu nom bilan qidirib, qoʻshigʻini topib qoʻyib beraymi?", "Taymerni qoʻydim, davom etavering.",
    ])
    func caught(_ reply: String) { #expect(SelfTest.promisesAction(reply)) }

    @Test("…and lets through what is honest: naming the command, or saying it can't be done", arguments: [
        "Qoʻshiqni nomi bilan topib qoʻya olmayman.", "“Musiqa qoʻy” desangiz, pleyerda tayyor turganini qoʻyaman.",
        "Telegramni ochish uchun \"Telegramni och\" deb ayting.", "Bu qoʻshiqni bilmayman, sizga nimasi yoqadi?",
        "Esimda turadi, kerak boʻlganda aytib qoʻyaman.", "Faqat pleyerdagisini \"musiqa qo'y\" deb ishga tushiraman.",
    ])
    func honest(_ reply: String) { #expect(!SelfTest.promisesAction(reply)) }

    @Test("\"What can you do?\" in Uzbek gets the list from code, so no skill that is gone can be in it")
    func skillList() {
        for q in ["Nimalar qila olasan?", "Qoʻlingdan nimalar keladi?", "Nima ishlar qila olasiz", "Qanday buyruqlarni bilasan?"] {
            #expect(Conversation.asksForSkillList(q), "\(q)")
        }
        #expect(!Conversation.asksForSkillList("Bu haqda nima deysan?"))
    }
}
