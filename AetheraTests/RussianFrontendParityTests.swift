import Foundation
import Testing
@testable import Aethera

/// tiny-voca-ru was trained on the ids and stress its Python frontend writes. A token that differs is a sound the
/// model never learned for that text, so the Swift port must give exactly what Python gives: the utterances the
/// real `synthesize()` sends to the model, and every stage before them (normalised sentences, stressed text, words
/// for the accent model, numerals). The fixture comes from the pinned Python (bench/tinyvocaru_parity.py); the
/// data from scripts/install-tiny-voca-ru.sh (models/ is gitignored, so these tests are skipped — and say so — on a
/// checkout without it). Serialized: the frontend is used from one queue in the app (its accent cache is not
/// thread-safe), and so here.
@Suite(.serialized)
struct RussianFrontendParityTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let model = root.appendingPathComponent("models/tiny-voca-ru")
    static let data = model.appendingPathComponent("frontend")
    static let fixtureURL = root.appendingPathComponent("AetheraTests/Fixtures/tinyvocaru-parity.json")
    static let installed = FileManager.default.fileExists(atPath: data.appendingPathComponent("stress.txt.gz").path)

    // Loaded once for the suite (400k dictionary lines, the accent model).
    static let frontend: RussianFrontend? = try? RussianFrontend(directory: data)
    nonisolated(unsafe) static let fixture: [String: Any] =
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL))) as? [String: Any] ?? [:]

    /// Python's `synthesize()` reading: one call per sentence; over `max_tokens - 12` ids the sentence is split at
    /// clause marks (or in half by words) and each part read the same way; a part with nothing to say is dropped.
    static func read(_ frontend: RussianFrontend, _ piece: String, limit: Int, into out: inout [Phonemized]) throws {
        let phones: Phonemized
        do { phones = try frontend.phonemize(piece) } catch DizioneError.nothingToPronounce { return }
        if phones.ids.count <= limit { out.append(phones); return }
        let parts = frontend.splitClause(piece)
        if parts.isEmpty { throw RussianFrontendError.tooLong(piece) }
        for part in parts { try read(frontend, part, limit: limit, into: &out) }
    }

    /// The Python exception each Swift error stands for.
    static func pythonName(_ error: Error) -> String {
        switch error {
        case DizioneError.nothingToPronounce: "NothingToPronounce"
        case RussianFrontendError.unreadable: "IndexError"   // numerals from 10^15 up
        case RussianFrontendError.tooLong, RussianFrontendError.emptyText: "ValueError"
        case RussianFrontendError.notNormalized: "NotNormalized"
        default: "\(error)"
        }
    }

    static func maxTokens() throws -> Int {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: model.appendingPathComponent("model.json")))
        return try #require((json as? [String: Any])?["max_tokens"] as? Int)
    }

    /// WHY: these ids and stress levels are exactly what the model hears; one different token is a sound it never
    /// learned there. Errors count too: Python refusing a text (huge number, one endless word, nothing to say) must
    /// not turn into noise in Swift, and a long text must split into the same utterances.
    @Test("Every fixture text gives the utterances Python's synthesize() sends to the model (100 %), and fails where it fails",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func utterances() throws {
        let frontend = try #require(Self.frontend)
        let cases = try #require(Self.fixture["cases"] as? [[String: Any]])
        #expect(cases.count > 400)
        let limit = try Self.maxTokens() - 12
        var differences: [String] = []
        var multiUtterance = 0
        for c in cases {
            let text = c["text"] as! String
            var out: [Phonemized] = []
            do {
                for sentence in try frontend.normalizedSentences(text) { try Self.read(frontend, sentence, limit: limit, into: &out) }
                if out.isEmpty { throw DizioneError.nothingToPronounce }
                let want = c["utterances"] as? [[[Int]]]
                if want != out.map({ [$0.ids, $0.stress] }) { differences.append(text) }
                if out.count > 1 { multiUtterance += 1 }
            } catch {
                if c["error"] as? String != Self.pythonName(error) { differences.append("\(text) (\(error))") }
            }
        }
        #expect(multiUtterance >= 10, "the long texts must reach the split_clause path")
        #expect(differences.isEmpty, "\(differences.count) of \(cases.count) differ: \(differences.prefix(10))")
        #expect(RuRegex.failures.all.isEmpty, "a pattern did not compile, so it matched nothing: \(RuRegex.failures.all)")
    }

    /// WHY: when an utterance differs, this says whether the normaliser (numbers, dates, abbreviations, Latin) or
    /// the stress step (dictionary, accent model, не был rule) went wrong first.
    @Test("Each stage matches Python: normalised sentences, then their stressed text",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func stages() throws {
        let frontend = try #require(Self.frontend)
        let cases = try #require(Self.fixture["cases"] as? [[String: Any]])
        var differences: [String] = []
        for c in cases {
            let text = c["text"] as! String
            guard let want = c["sentences"] as? [String] else {   // Python raised while normalising
                do {
                    let got = try frontend.normalizedSentences(text)
                    differences.append("\(text): \(got), Python raised \(c["sentences_error"] ?? "?")")
                } catch {
                    if Self.pythonName(error) != c["sentences_error"] as? String { differences.append("\(text): \(error)") }
                }
                continue
            }
            let got = (try? frontend.normalizedSentences(text)) ?? ["<error>"]
            if got != want { differences.append("\(text): \(got) vs \(want)"); continue }
            for (sentence, accented) in zip(want, c["accented"] as? [Any] ?? []) {
                let stressed = (try? frontend.accentuate(sentence)) ?? "<error>"
                if stressed != accented as? String { differences.append("\(sentence): \(stressed) vs \(accented)") }
            }
        }
        #expect(differences.isEmpty, "\(differences.count) differ: \(differences.prefix(10))")
    }

    /// WHY: a word missing from the dictionary (names, slang, typos) gets its stress from accent.onnx; a different
    /// vowel there is a wrongly stressed word, which the sentences above only touch a few times.
    @Test("The accent model (accent.onnx) stresses the same vowel as Python on every word, unknown ones included",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func accentWords() throws {
        let frontend = try #require(Self.frontend)
        let items = try #require(Self.fixture["accent"] as? [[Any]])
        #expect(items.count > 5000)
        // accent.onnx is int8-quantised on the fly; onnxruntime 1.32 rounds differently from the embedded 1.28 and
        // moved 4 made-up words' stress, so the fixture must come from the same minor version as the app's library.
        let fixtureVersion = try #require(Self.fixture["onnxruntime"] as? String)
        #expect(fixtureVersion.split(separator: ".").prefix(2) == RuAccentModel.runtimeVersion.split(separator: ".").prefix(2),
                "fixture from onnxruntime \(fixtureVersion), app embeds \(RuAccentModel.runtimeVersion)")
        var differences: [String] = []
        for item in items {
            let word = item[0] as! String
            let got = try frontend.stress.model.predict(word)
            if got != item[1] as? String { differences.append("\(word): \(got ?? "nil") vs \(item[1])") }
        }
        #expect(differences.isEmpty, "\(differences.count) of \(items.count) differ: \(differences.prefix(10))")
    }

    /// WHY: numbers are read in the case, gender and number of the words around them (5 этажей, на пятом этаже);
    /// every form the normaliser may ask for must be spelled as Python spells it. Needs no model files.
    @Test("Numerals in every case, gender and number match Python's (cardinals, ordinals, decimals, fractions)")
    func numerals() throws {
        let rows = try #require(Self.fixture["numerals"] as? [[Any]])
        #expect(rows.count > 300)
        var differences: [String] = []
        for row in rows {
            let c = row[1] as! String
            var got: [String] = []
            if let n = row[0] as? Int {
                for (g, animate, plural) in [("m", false, false), ("f", false, false), ("n", false, false),
                                             ("m", true, false), ("m", false, true), ("m", true, true)] {
                    got.append(try RuNumbers.cardinal(n, c, g, animate, plural: plural))
                }
                for (g, plural, animate) in [("m", false, false), ("f", false, false), ("n", false, false),
                                             ("m", true, false), ("m", false, true), ("m", true, true)] {
                    got.append(try RuNumbers.ordinal(n, c, g, plural, animate))
                }
            } else if let s = row[0] as? String, s.contains(",") {
                let parts = s.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                got.append(try RuNumbers.decimal(parts[0], parts[1], c))
            } else if let s = row[0] as? String {
                let parts = s.split(separator: "/").compactMap { Int($0) }
                got.append(try RuNumbers.fraction(parts[0], parts[1], c))
            }
            if got != row[2...].map({ $0 as! String }) { differences.append("\(row[0]) \(c): \(got)") }
        }
        #expect(differences.isEmpty, "\(differences.prefix(10))")
    }

    /// WHY: the model only knows ids; if the symbol list drifts from model.json, every phone maps to another sound.
    @Test("tiny-voca-ru's symbols are the port's: the ids are positions in model.json's list",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func symbols() throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.model.appendingPathComponent("model.json")))
        let symbols = try #require((json as? [String: Any])?["symbols"] as? [String])
        #expect(symbols.count == 61)
        #expect(symbols == RuSymbols.symbols)
        #expect(symbols.enumerated().allSatisfy { RuSymbols.symbolToID[$0.element] == $0.offset })
    }

    /// WHY: the one place the port departs from Python on purpose: synthesize() fails the whole text there, the app
    /// should still speak the rest of the reply.
    @Test("A number Python cannot say (10^15 and more) drops only its sentence from sentences(), not the reply",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func unreadableNumber() throws {
        let frontend = try #require(Self.frontend)
        let text = "Ровно 1000000000000000 человек. Всё готово."
        #expect(throws: RussianFrontendError.self) { try frontend.normalizedSentences(text) }   // as Python raises
        #expect(frontend.sentences(text) == ["Всё готово."])
    }

    /// WHY: the caller's split_clause recursion relies on [] for "cannot split further" (Python then raises), and
    /// on nothingToPronounce for text with no sounds, which Python silently skips.
    @Test("A word too long for one call is refused, not cut or spoken as noise",
          .enabled(if: installed, "models/tiny-voca-ru missing"))
    func tooLong() throws {
        let frontend = try #require(Self.frontend)
        #expect(frontend.splitClause(String(repeating: "а", count: 600) + ".").isEmpty)
        #expect(frontend.splitClause("раз, два") == ["раз,", "два"])
        #expect(throws: DizioneError.nothingToPronounce) { try frontend.phonemize("ъ ь.") }
    }
}
