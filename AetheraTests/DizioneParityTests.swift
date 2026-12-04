import Foundation
import Testing
@testable import Aethera

/// tiny-voca was trained on the ids and stress the Python dizione phonemizer produces. Any token that differs is a
/// sound the model never learned for that text, so the Swift port must give exactly what Python gives — sentence by
/// sentence, word by word and for the unknown-word model. The fixture comes from the real dizione
/// (bench/tinyvoca_parity.py); the data from scripts/install-tiny-voca.sh (models/ is gitignored, so these tests
/// are skipped — and say so — on a checkout without it).
struct DizioneParityTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let data = root.appendingPathComponent("models/tiny-voca/phonemizer")
    static let fixtureURL = root.appendingPathComponent("AetheraTests/Fixtures/dizione-parity.json")
    static let installed = FileManager.default.fileExists(atPath: data.appendingPathComponent("g2p.bin").path)

    // Loaded once for the suite (the lexicon is 125k words).
    nonisolated(unsafe) static let phonemizer: DizionePhonemizer? = try? DizionePhonemizer(directory: data)
    nonisolated(unsafe) static let fixture: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL))) as? [String: Any] ?? [:]

    @Test("Every fixture sentence gives Python's ids and stress (100 %)", .enabled(if: installed, "models/tiny-voca missing"))
    func sentences() throws {
        let ph = try #require(Self.phonemizer)
        let cases = try #require(Self.fixture["cases"] as? [[String: Any]])
        #expect(cases.count > 400)
        var differences: [String] = []
        for c in cases {
            let text = c["text"] as! String
            let result = try? ph.phonemize(text)
            if let ids = c["ids"] as? [Int] {
                if result?.ids != ids || result?.stress != (c["stress"] as? [Int]) { differences.append(text) }
            } else if result != nil {
                differences.append("\(text) (Python: nothing to pronounce)")
            }
        }
        #expect(differences.isEmpty, "\(differences.count) of \(cases.count) differ: \(differences.prefix(10))")
    }

    @Test("The normaliser writes the same words as Python (numbers, dates, money, codes, addresses)",
          .enabled(if: installed, "models/tiny-voca missing"))
    func words() throws {
        let ph = try #require(Self.phonemizer)
        let cases = try #require(Self.fixture["cases"] as? [[String: Any]])
        var differences: [String] = []
        for c in cases {
            guard let want = c["words"] as? [String] else { continue }
            let got = ph.normalizer.tokens(c["text"] as! String).map { t -> String in
                switch t {
                case .punct(let m): return "|" + m
                case .word(let w): return (w.attach ? "+" : "") + w.text + (w.spell ? "*" : "") + (w.phones != nil ? "{}" : "")
                }
            }
            if got != want { differences.append(c["text"] as! String) }
        }
        #expect(differences.isEmpty, "\(differences.prefix(10))")
    }

    @Test("Single words: dictionary, endings, compounds and the model match Python",
          .enabled(if: installed, "models/tiny-voca missing"))
    func singleWords() throws {
        let ph = try #require(Self.phonemizer)
        let items = try #require(Self.fixture["words"] as? [[String]])
        #expect(items.count > 4000)
        var differences: [String] = []
        for item in items {
            let (phones, source) = ph.word(item[0])
            let text = phones.map { "\($0.phone)\($0.stress)" }.joined(separator: " ")
            if text != item[1] || source != item[2] { differences.append(item[0]) }
        }
        #expect(differences.isEmpty, "\(differences.count) differ: \(differences.prefix(10))")
    }

    @Test("The unknown-word model (float32 GRU) picks the same phonemes as numpy", .enabled(if: installed, "models/tiny-voca missing"))
    func g2p() throws {
        let model = try #require(Self.phonemizer?.model)
        let items = try #require(Self.fixture["g2p"] as? [[Any]])
        var differences: [String] = []
        for item in items where model.predict(item[0] as! String) != item[1] as! [String] { differences.append(item[0] as! String) }
        #expect(differences.isEmpty, "\(differences.count) of \(items.count) differ: \(differences.prefix(10))")
    }

    @Test("tiny-voca's vocab is dizione's symbol list: the ids are positions in it, append-only",
          .enabled(if: installed, "models/tiny-voca missing"))
    func vocab() throws {
        let config = Self.root.appendingPathComponent("models/tiny-voca/config.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        let vocab = try #require(json["vocab"] as? [String: Int])
        #expect(vocab.count == 76)
        #expect(vocab == DizioneSymbols.symbolToID)
    }

    @Test("Text with nothing English to say is refused, not spoken as noise", .enabled(if: installed, "models/tiny-voca missing"))
    func nothingToSay() throws {
        let ph = try #require(Self.phonemizer)
        for text in ["🙂🙂", "Привет, как дела?", "…", "   "] {
            #expect(throws: DizioneError.nothingToPronounce) { try ph.phonemize(text) }
        }
    }

    @Test("Python-style regex: \\w covers letters and digits only, the private markers are not word characters")
    func pythonRegex() throws {
        let w = try PyRegex(#"\w+"#)
        #expect(w.findall("a_1 é²\u{E000}x") == ["a_1", "é²", "x"])
        #expect(try PyRegex(#"\bk\b"#).search("ok k") != nil)
        #expect(try PyRegex(#"(?P<a>x)(?P=a)"#).search("xx")?.group("a") == "x")
        #expect(Py.isUpper("A7") && !Py.isUpper("7") && !Py.isAlpha(""))
    }

    @Test("Numbers of any length are read, not wrapped around (Python integers have no limit)")
    func bigNumbers() {
        #expect(DZ.cardinal(text: "1000000000000000000000") == "one zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero zero")
        #expect(DZ.cardinal(text: "999000000000000000001") == "nine hundred ninety nine quintillion one")
        #expect(DZ.cardinal(1234) == "one thousand two hundred thirty four")
    }
}

/// The English voice is tiny-voca when it ships with the app, and a missing voice never reaches a loader.
struct TinyVocaVoiceTests {
    @Test("English default is tiny-voca M2 when bundled; Apple (or Piper) otherwise")
    func defaults() {
        #expect(VoiceCatalog.defaultID(for: .english, tinyVoca: true) == "tinyvoca:m2")
        #expect(VoiceCatalog.defaultID(for: .english, tinyVoca: false)?.hasPrefix("tinyvoca:") != true)
        #expect(VoiceCatalog.defaultID(for: .russian, tinyVoca: true)?.hasPrefix("tinyvoca:") != true)
    }

    @Test("A saved tiny-voca voice is kept only while its files are there, and only for English")
    func resolve() {
        #expect(VoiceCatalog.resolve("tinyvoca:f2", for: .english, tinyVoca: true) == "tinyvoca:f2")
        #expect(VoiceCatalog.resolve("tinyvoca:f2", for: .english, tinyVoca: false)?.hasPrefix("tinyvoca:") != true)
        #expect(VoiceCatalog.resolve("tinyvoca:m2", for: .russian, tinyVoca: true)?.hasPrefix("tinyvoca:") != true)
        #expect(VoiceCatalog.resolve("tinyvoca:x9", for: .english, tinyVoca: true) == "tinyvoca:m2")
        #expect(VoiceCatalog.tinyVocaVoices(for: .english, installed: true).map(\.id) == ["tinyvoca:m2", "tinyvoca:f2"])
    }

    @Test("A sentence without a final mark gets one (without it tiny-voca cuts the last word off)")
    func finished() {
        #expect(TinyVocaSynth.finished("See you soon") == "See you soon.")
        #expect(TinyVocaSynth.finished("Done!") == "Done!")
        #expect(TinyVocaSynth.finished("She said \"go!\"") == "She said \"go!\"")
        #expect(TinyVocaSynth.finished("see you :)") == "see you :).")
        #expect(TinyVocaSynth.finished("Wait,") == "Wait,")
    }

    @Test("Too long for one call: cut after commas, else into halves; one word alone is not cut")
    func shorter() {
        #expect(TinyVocaSynth.shorter("one, two; three") == ["one,", "two;", "three"])
        #expect(TinyVocaSynth.shorter("a b c") == ["a b", "c"])
        #expect(TinyVocaSynth.shorter("word").isEmpty)
    }
}
