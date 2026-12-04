import Foundation
import Testing
@testable import Aethera

/// Uzbek in texts everywhere — read aloud with the Russian voice in Cyrillic, never as English gibberish.
struct UzbekTextTests {
    @Test("Uzbek text is recognized, Latin or Cyrillic, with any apostrophe", arguments: [
        "Salom dada, qachon kelasiz?", "Bugun ishlar yaxshi, rahmat", "Oʻgʻlim maktabga bordi",
        "Ertaga soat 3 da uchrashamiz", "Ҳозир келаман", "Assalomu alaykum aka",
    ])
    func uzbek(_ text: String) {
        #expect(UzbekText.isUzbek(text))
    }

    @Test("English and Russian are not taken for Uzbek", arguments: [
        "See you tomorrow at three", "Review of your submission is complete", "Привет, как дела? Буду через час",
        "Send the invoice to Anvar",
    ])
    func notUzbek(_ text: String) {
        #expect(!UzbekText.isUzbek(text))
    }

    @Test("Latin Uzbek becomes Cyrillic the Russian voice can say")
    func cyrillic() {
        #expect(UzbekText.forRussianVoice("Salom dada, qachon kelasiz?") == "Салом дада, качон келасиз?")
        #expect(UzbekText.forRussianVoice("Oʻgʻlim shu yerda") == "Оглим шу ерда")  // Russian е at a word start already sounds "ye"
        #expect(UzbekText.forRussianVoice("Ҳозир") == "Хозир")
    }

    @Test("'Saida wrote: <Uzbek>' — the lead-in in the reply language, the message in the Russian voice")
    func pieces() {
        let p = UzbekText.pieces("Saida wrote: Salom dada, qachon kelasiz?")
        #expect(p.count == 2 && !p[0].uzbek && p[1].uzbek)
        #expect(UzbekText.pieces("All good, see you.").allSatisfy { !$0.uzbek })
    }
}
