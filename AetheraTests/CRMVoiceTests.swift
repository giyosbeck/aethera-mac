import Foundation
import Testing
@testable import Aethera

// Owner 2026-11-19: Russian voice notes in the AETHERA group should reach the CRM in Cyrillic. The Uzbek model writes
// Russian speech in Uzbek Latin, so the Russian/English one gets a say — but only where it cannot spoil the Uzbek
// majority: it is asked only when the Uzbek text does not read as Uzbek, and wins only when Cyrillic.
@Suite("CRMVoice language")
struct CRMVoiceTests {
    private func russian(_ text: String) -> Transcriber.Output {
        Transcriber.Output(text: text, confidence: 1, seconds: 0.1)
    }

    @Test("The Uzbek model's Latin rendering of Russian speech sends the voice to the Russian model")
    func russianInLatinAsksRussian() {
        #expect(CRMVoice.asksRussian(uzbek: "koroche, ya khochu, chtoby u menya rabotala avtomatizatsiya, vot naprimer"))
        #expect(CRMVoice.asksRussian(uzbek: "da, proshliye mesyatsi toje nujno xranit, minimum dvenadtsat mesyatsev"))
    }

    @Test("Uzbek speech stays with the Uzbek model alone: the Russian one is not even run on it")
    func uzbekStaysUzbek() {
        #expect(!CRMVoice.asksRussian(uzbek: "Bugun mijoz bilan gaplashdim, ertaga narxini yuboraman, keyin ko'ramiz"))
    }

    @Test("A voice the Uzbek model heard nothing in gets a second chance with the Russian one")
    func emptyUzbekAsks() {
        #expect(CRMVoice.asksRussian(uzbek: nil))
        #expect(CRMVoice.asksRussian(uzbek: "  "))
    }

    @Test("A Cyrillic Russian-model text replaces the Uzbek model's Latin one")
    func sureCyrillicWins() {
        let text = CRMVoice.text(uzbek: "koroche, ya khochu", russian: russian(" Короче, я хочу "))
        #expect(text == "Короче, я хочу")
    }

    @Test("Uzbek speech with many Russian words keeps the Uzbek text: the Russian model, which lost the Uzbek half of such a voice, isn't asked")
    func mixedSpeechKeepsUzbek() {
        #expect(!CRMVoice.asksRussian(uzbek: "bugun soat to'qqizda texnicheskiy otdel, marketing otdel, hammasi yig'iladi"))
    }

    @Test("A Russian-model text without Russian letters does not replace the Uzbek one (the request was Cyrillic for Russian)")
    func latinRussianLoses() {
        #expect(CRMVoice.text(uzbek: "mayli", russian: russian("my lee")) == "mayli")
    }

    @Test("Short Russian voices the Uzbek model missed get the Russian text instead of failing")
    func emptyUzbekTakesRussian() {
        #expect(CRMVoice.text(uzbek: "", russian: russian("Да, хорошо")) == "Да, хорошо")
    }

    @Test("Nothing heard by either model is no text, so the CRM marks the voice failed")
    func nothingIsNil() {
        #expect(CRMVoice.text(uzbek: nil, russian: nil) == nil)
        #expect(CRMVoice.text(uzbek: " ", russian: russian("")) == nil)
    }
}
