import Testing
@testable import Aethera

/// The quick commands in everyday spoken Uzbek. What is asked for in longer words is the AI's to understand, and is checked
/// by `bench/voice_requests.py`: a list of verbs here turned right choices into empty promises (owner's talk, 2026-12-15).
@Suite("Everyday Uzbek requests")
struct UzbekRequestTests {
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
}

/// An answer only talks. One that says "I'm putting it on now" leaves the user waiting for music that never comes.
@Suite("No promises in answers")
struct PromiseTests {
    @Test("\"What can you do?\" in Uzbek gets the list from code, so no skill that is gone can be in it")
    func skillList() {
        for q in ["Nimalar qila olasan?", "Qoʻlingdan nimalar keladi?", "Nima ishlar qila olasiz", "Qanday buyruqlarni bilasan?"] {
            #expect(Conversation.asksForSkillList(q), "\(q)")
        }
        #expect(!Conversation.asksForSkillList("Bu haqda nima deysan?"))
    }
}
