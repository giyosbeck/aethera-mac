import Foundation
import Testing
@testable import Aethera

/// The Uzbek voice is Gapiring Edge, ported from its Swift package onto Aethera's own ONNX Runtime. The model only knows
/// the token ids its own runtimes give, so the text front and the tokenizer must match them exactly; the reference
/// cases are upstream's (Islomov49/gapiring-ios 0.2.0, Tests/GapiringTests/Reference, MIT). The tokenizer and model
/// come from scripts/install-gapiring.sh (models/ is gitignored: those tests are skipped, and say so, without it).
struct GapiringTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let model = root.appendingPathComponent("models/gapiring")
    static let fixtures = root.appendingPathComponent("AetheraTests/Fixtures/gapiring")
    static let installed = GapiringSynth.isComplete(model)

    static func cases(_ name: String) throws -> [[String: Any]] {
        let text = try String(contentsOf: fixtures.appendingPathComponent("\(name).jsonl"), encoding: .utf8)
        return try text.split(separator: "\n").map {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    @Test("Role and manner symbols, the text front and the token ids equal upstream's on all 368 reference cases",
          .enabled(if: installed, "models/gapiring missing"))
    func textAndTokens() throws {
        let tokenizer = try GapiringTokenizer(json: Data(contentsOf: Self.model.appendingPathComponent("tokenizer.json")))
        let all = try Self.cases("public_cases")
        #expect(all.count == 368)
        var wrong: [String] = []
        for c in all {
            let raw = try #require(c["raw"] as? String), want = try #require(c["tags"] as? String)
            let full = try #require(c["full"] as? String)
            let tags = try GapiringText.tags(role: try #require(c["role"] as? String), manner: c["manner"] as? String,
                                             pace: c["pace"] as? String, serious: c["serious"] as? Bool ?? false,
                                             hesitant: c["hesitant"] as? Bool ?? false)
            let ids = try #require(c["ids"] as? [NSNumber]).map(\.intValue)
            let text = try #require(c["text"] as? String)
            // Scalar by scalar: Swift's String equality would let canonically equal apostrophes pass.
            if Array(tags.unicodeScalars) != Array(want.unicodeScalars)
                || Array(GapiringText.pocketText(raw, tags: want).unicodeScalars) != Array(text.unicodeScalars)
                || Array(GapiringText.full(raw, tags: want).unicodeScalars) != Array(full.unicodeScalars)
                || tokenizer.encode(full) != ids {
                wrong.append(String(raw.prefix(50)))
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) cases differ: \(wrong.prefix(5))")
    }

    @Test("Long texts are cut into upstream's pieces (165 cases): a different cut is a different pause and delivery")
    func splitText() throws {
        let all = try Self.cases("split_cases")
        #expect(all.count == 165)
        let wrong = try all.filter { c in
            let text = try #require(c["text"] as? String), want = try #require(c["pieces"] as? [String])
            let got = GapiringText.splitText(text, limit: (c["limit"] as? NSNumber)?.intValue ?? 150,
                                             hard: (c["hard"] as? NSNumber)?.intValue ?? 240)
            return got.map { Array($0.unicodeScalars) } != want.map { Array($0.unicodeScalars) }
        }
        #expect(wrong.isEmpty, "\(wrong.count) texts cut differently")
    }

    @Test("The noise generator gives the other runtimes' numbers, so a seed sounds the same everywhere")
    func random() {
        var r = Mulberry32(3)
        #expect([r.next(), r.next(), r.next(), r.next()]
                == [0.7202267837710679, 0.03866216051392257, 0.4561921926215291, 0.07492800964973867])
    }

    @Test("A line comes out as speech: not silent, and ended by the model before the length limit",
          .enabled(if: installed, "models/gapiring missing"))
    func speaks() throws {
        let synth = try GapiringSynth(directory: Self.model)
        let audio = try synth.render("Taymer besh daqiqaga qoʻyildi.")
        #expect(audio.contains { abs($0) > 0.05 })
        #expect((1.0...4.0).contains(Double(audio.count) / GapiringSynth.sampleRate))
    }

    @Test("A streamed line starts after one frame and adds up to the whole line: the voice starts sooner, sounds the same",
          .enabled(if: installed, "models/gapiring missing"))
    func streamIsTheWholeLine() async throws {
        let synth = try GapiringSynth(directory: Self.model)
        // A short line, digits read as words, and one long enough to be cut into pieces with a pause between them.
        for text in ["Xoʻp, taymer oʻn daqiqaga qoʻyildi.", "Uchrashuv 14:30 da, batareya 87%, xabarni Telegramga yubordim.",
                     "Bugun sizda uchta uchrashuv bor: birinchisi soat oʻnda direktor bilan, ikkinchisi tushdan keyin "
                     + "soat ikkida mijozlar bilan, uchinchisi esa kechqurun soat oltida butun jamoa bilan oʻtadi."] {
            let whole = try synth.render(text)
            var chunks: [[Float]] = []
            for try await chunk in synth.stream(text).chunks { chunks.append(chunk) }
            let first = Double(chunks.first?.count ?? 0) / GapiringSynth.sampleRate
            #expect(first > 0 && first <= 0.1, "first chunk \(first) s: the voice would wait for more than one frame")
            let joined = chunks.flatMap { $0 }
            #expect(joined.count == whole.count)
            if (whole.map(abs).max() ?? 0) < GapiringSynth.peak {   // render scaled nothing down: same samples
                let diff = zip(joined, whole).map { abs($0 - $1) }.max() ?? 1
                #expect(diff < 1e-4, "\(text): streamed audio differs from the whole line by \(diff)")
            } else {
                #expect((joined.map(abs).max() ?? 1) <= GapiringSynth.peak)
            }
        }
    }

    @Test("Stopping a streamed line ends it within a chunk or two and frees the voice for the next reply at once",
          .enabled(if: installed, "models/gapiring missing"))
    func streamStops() async throws {
        let synth = try GapiringSynth(directory: Self.model)
        let text = "Toshkentda hozir oʻn ikki daraja issiq, kechqurun yomgʻir yogʻishi mumkin."
        let full = try synth.render(text).count
        let stream = synth.stream(text)
        var got = 0
        for try await chunk in stream.chunks {
            got += chunk.count
            stream.stop()
        }
        #expect(got > 0 && got < full / 2, "\(got) of \(full) samples made after the stop")
        #expect(!(await synth.synthesize("Salom.")).isEmpty)
    }
}

/// Gapiring reads no digits (owner's check sentence: «Uchrashuv 14:30 da, batareya 87%, …»), so every number in an
/// Uzbek reply is turned into the words a person would say, with the case ending glued on as Uzbek writes it.
struct UzbekSpokenNumberTests {
    @Test("Times, percentages and the endings written after them read as one Uzbek word group")
    func timesAndPercent() {
        #expect(UzbekNumbers.spoken("Uchrashuv 14:30 da, batareya 87%, xabarni Telegramga yubordim.")
                == "Uchrashuv o'n to'rt o'ttizda, batareya sakson yetti foiz, xabarni Telegramga yubordim.")
        #expect(UzbekNumbers.spoken("14:00-15:30") == "o'n to'rtdan o'n besh o'ttizgacha")
        #expect(UzbekNumbers.spoken("Soat 9:00 da") == "Soat to'qqizda")
        #expect(UzbekNumbers.spoken("Hajm 50% ga") == "Hajm ellik foizga")
    }

    @Test("-ga after k/q is -ka/-qa, and 'ta' makes counters — the forms a wrong guess at letters breaks")
    func endings() {
        #expect(UzbekNumbers.spoken("50 ga") == "ellikka")
        #expect(UzbekNumbers.spoken("40 ga") == "qirqqa")
        #expect(UzbekNumbers.spoken("3 ta olma, 1 ta nok") == "uchta olma, bitta nok")
        #expect(UzbekNumbers.spoken("Soat 5-da keling.") == "Soat beshda keling.")
        #expect(UzbekNumbers.spoken("14 da") == "o'n to'rtda")   // never «o'n to'ru»
    }

    @Test("Ordinals before a word, ranges, signs, decimals and grouped thousands")
    func forms() {
        #expect(UzbekNumbers.spoken("15-dekabr 2026-yil") == "o'n beshinchi dekabr ikki ming yigirma oltinchi yil")
        #expect(UzbekNumbers.spoken("3-4 kun") == "uch-to'rt kun")
        #expect(UzbekNumbers.spoken("-5 daraja, +18") == "minus besh daraja, plus o'n sakkiz")
        #expect(UzbekNumbers.spoken("2,5 kilo") == "ikki yarim kilo")
        #expect(UzbekNumbers.spoken("3,14") == "uch butun yuzdan o'n to'rt")
        #expect(UzbekNumbers.spoken("1 500 000 so'm") == "bir million besh yuz ming so'm")
        #expect(UzbekNumbers.words(1100) == "ming yuz")
        #expect(UzbekNumbers.words(2100) == "ikki ming yuz")
        #expect(UzbekNumbers.spoken("Hech qanday raqam yo'q.") == "Hech qanday raqam yo'q.")
    }

    @Test("Uzbek in Cyrillic is read in Latin letters, the only ones the Uzbek voice reads")
    func cyrillic() {
        #expect(UzbekText.latin("Салом, дўстим! Қўнғироқ қилинг.") == "Salom, do'stim! Qo'ng'iroq qiling.")
        #expect(UzbekText.latin("Ер юзи, концерт") == "Yer yuzi, konsert")
        #expect(UzbekText.latin("Salom") == "Salom")
    }
}
