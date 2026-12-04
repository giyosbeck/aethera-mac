// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/engine.py and src/dizione/__init__.py (phonemize).
import Foundation

/// English text → phoneme ids and stress for tiny-voca. Order of authority for one word: inline pronunciation,
/// the exception list (and multi-word names there), function words and groups, the CMUdict lexicon, regular
/// endings / prefixes / compounds, "-leigh" and "-virus" words, then the unknown-word model.
/// (The user override list of the Python version, `DIZIONE_OVERRIDES`, is not ported.)
/// Not thread-safe: call it from one queue (it caches words and the normaliser keeps per-text state).
final class DizionePhonemizer: @unchecked Sendable {
    typealias Entry = DizioneTables.Pronunciation

    let lexicon: [String: String]
    let aligner: DizioneAligner
    let model: DizioneG2P?
    let homographs: DizioneHomographs?
    let functions: [String: (String, Phones, Phones?)]
    let phrases: [[String]: (String, [Phones], Phones?)]
    let phraseLength: Int
    let exceptions: [String: Entry]
    let names: [[String]: [Entry]]
    let nameStarts: Set<String>
    let nameLength: Int
    let letterNames: [String: Phones]
    private(set) var normalizer: DizioneNormalizer!
    private var cache: [String: (Phones, String)] = [:]
    static let leigh = PyRegex.make("(?<=[a-z]{2})leigh(?=s?$)")

    /// `directory`: the phonemizer folder of tiny-voca (lexicon.tsv, align.json, g2p.*, homographs.json, tables/).
    init(directory: URL) throws {
        func text(_ name: String) throws -> String { try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) }
        lexicon = try Self.readLexicon(directory.appendingPathComponent("lexicon.tsv"))
        guard let align = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("align.json")))
                as? [String: [String: NSNumber]] else { throw DizioneError.badData("align.json") }
        aligner = DizioneAligner(table: align.mapValues { $0.mapValues(\.doubleValue) })
        model = FileManager.default.fileExists(atPath: directory.appendingPathComponent("g2p.bin").path)
            ? try DizioneG2P(directory: directory) : nil
        homographs = FileManager.default.fileExists(atPath: directory.appendingPathComponent("homographs.json").path)
            ? try DizioneHomographs(json: directory.appendingPathComponent("homographs.json"),
                                    rules: try text("tables/homograph_rules.txt")) : nil
        functions = try DizioneTables.functionWords(try text("tables/function_words.txt"))
        phrases = try DizioneTables.phrases(try text("tables/phrases.txt"))
        phraseLength = phrases.keys.map(\.count).max() ?? 1
        let exceptionText = try text("tables/exceptions.txt")
        exceptions = try DizioneTables.pronunciations(exceptionText)
        names = try DizioneTables.names(exceptionText)
        nameStarts = Set(names.keys.compactMap(\.first))
        nameLength = names.keys.map(\.count).max() ?? 1
        letterNames = try DizioneTables.mapping(try text("tables/letters.txt")).mapValues(DizioneConvert.fromText)
        let tables = DizioneNormalizer.Tables(abbreviations: try text("tables/abbreviations.txt"), units: try text("tables/units.txt"),
                                              chat: try text("tables/chat.txt"), endings: try text("tables/endings.txt"))
        let lexicon = self.lexicon, functions = self.functions, exceptions = self.exceptions
        normalizer = try DizioneNormalizer(tables: tables) { word in
            lexicon[word] != nil || functions[word] != nil || exceptions[word] != nil
        }
        _ = (DZP.token, DZP.grouped, DZP.emoticon, DZP.letterPlaces, DZP.symbols, DZ.letterRun, DizioneMorphology.shortStem,
             DizioneTables.columns, Self.leigh)
        if !PyRegex.failures.isEmpty { throw DizioneError.badData("patterns: \(PyRegex.failures)") }
    }

    /// lexicon.tsv: `word<TAB>phones`, one per line (124,926 words).
    static func readLexicon(_ url: URL) throws -> [String: String] {
        let data = try Data(contentsOf: url)
        var out: [String: String] = [:]
        out.reserveCapacity(130_000)
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            let bytes = buf.bindMemory(to: UInt8.self)
            var start = 0
            let n = bytes.count
            while start < n {
                var end = start
                while end < n && bytes[end] != 0x0A { end += 1 }
                if end > start, let tab = (start..<end).first(where: { bytes[$0] == 0x09 }) {
                    let key = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<tab]), as: UTF8.self)
                    var valueEnd = end
                    if valueEnd > tab + 1 && bytes[valueEnd - 1] == 0x0D { valueEnd -= 1 }
                    out[key] = String(decoding: UnsafeBufferPointer(rebasing: bytes[(tab + 1)..<valueEnd]), as: UTF8.self)
                }
                start = end + 1
            }
        }
        return out
    }

    // MARK: single words

    func entry(_ word: String, _ e: Entry) -> Phones? {
        switch e {
        case .phones(let p): return p
        case .arpabet(let symbols): return try? DizioneConvert.convert(word, symbols, aligner.align(word, symbols))
        }
    }

    /// Pronunciation from the exceptions or the dictionary.
    func known(_ word: String) -> Phones? {
        if let e = exceptions[word] { return entry(word, e) }
        guard let text = lexicon[word] else { return nil }
        return try? DizioneConvert.fromText(text)
    }

    /// A dictionary word that may be half of a compound (also listed with a regular ending).
    func ordinary(_ word: String) -> Phones? {
        if word.pyLen < 3 || !["s", "es", "ed", "ing"].contains(where: { lexicon[word + $0] != nil }) { return nil }
        return known(word)
    }

    /// The unknown-word model, then the conversion rules, on one spelling.
    func guess(_ word: String) -> Phones {
        guard let model else { return spell(word) }
        let spelling = model.spellable(word)
        var symbols = model.predict(spelling)
        func stressed(_ s: String) -> Bool { s.last.map { "012".contains($0) } ?? false }
        for k in symbols.indices where symbols[k] == "R" {
            let beside = [k - 1, k + 1].contains { $0 >= 0 && $0 < symbols.count && stressed(symbols[$0]) }
            if !beside { symbols[k] = "ER0" }
        }
        if !symbols.contains(where: stressed) { return spell(word) }
        guard let phones = try? DizioneConvert.convert(spelling, symbols, aligner.align(spelling, symbols)) else { return spell(word) }
        return DizioneSentence.promote(phones)
    }

    /// Letter names, joined: the last letter carries the main stress.
    func spell(_ letters: String) -> Phones {
        let possessive = letters.lowercased().hasSuffix("'s")
        let body = (possessive ? letters.py(0, -2) : letters).lowercased()
        let names = body.unicodeScalars.compactMap { letterNames[String($0)] }
        var out: Phones = []
        for (index, name) in names.enumerated() {
            out += name.map { Ph($0.phone, $0.stress != 0 && index < names.count - 1 ? 2 : $0.stress) }
        }
        return possessive && !out.isEmpty ? DizioneMorphology.plural(out) : out
    }

    func isWord(_ word: String) -> Bool {
        lexicon[word] != nil || functions[word] != nil || exceptions[word] != nil
    }

    /// "-leigh" names said like "-ley"; "-virus" words as their first part + "virus".
    func fromParts(_ word: String) -> (Phones, String)? {
        if word.hasSuffix("'s") && word.pyLen > 3 {
            guard let found = fromParts(word.py(0, -2)) else { return nil }
            return (DizioneMorphology.plural(found.0), found.1)
        }
        if Self.leigh.search(word) != nil { return self.word(Self.leigh.sub(word, template: "ley")) }
        for tail in ["viruses", "virus"] where word.hasSuffix(tail) && word.pyLen - tail.pyLen > 2 {
            guard let second = known(tail) else { continue }
            let (first, source) = self.word(word.py(0, -tail.pyLen))
            let phones = DizioneSentence.promote(DizioneConvert.settleStress(DizioneMorphology.compound(first, second)))
            return (phones, source == "model" ? "model" : "ending")
        }
        return nil
    }

    /// (phones, source) for one spelling in lower case.
    func word(_ word: String) -> (Phones, String) {
        if let hit = cache[word] { return hit }
        var phones = known(word), source = "dictionary"
        if phones == nil {
            phones = DizioneMorphology.derive(word, known, ordinary)
            source = "ending"
            if let p = phones { phones = DizioneConvert.settleStress(p) }
        }
        if phones == nil, let found = fromParts(word) { (phones, source) = (found.0, found.1) }
        if phones == nil && word.hasSuffix("'s") && word.pyLen > 3 {
            (phones, source) = (DizioneMorphology.plural(guess(word.py(0, -2))), "model")
        }
        if phones == nil { (phones, source) = (guess(word), "model") }
        let result = (phones ?? [], source)
        cache[word] = result
        return result
    }

    // MARK: sentences

    private func nameSize(_ words: [NWord], _ index: Int) -> Int {
        var size = min(nameLength, words.count - index)
        while size > 1 {
            let span = words[index..<(index + size)]
            let key = span.map(\.text)
            if names[key] != nil && span.allSatisfy({ $0.phones == nil && !$0.spell }) && !span.dropFirst().contains(where: \.attach) {
                return size
            }
            size -= 1
        }
        return 0
    }

    private func phraseSize(_ words: [NWord], _ index: Int) -> Int {
        var size = min(phraseLength, words.count - index)
        while size > 1 {
            let span = words[index..<(index + size)]
            if span.dropFirst().allSatisfy({ $0.phones == nil && !$0.spell && !$0.attach }) && span.first!.phones == nil
                && !span.first!.spell && phrases[span.map(\.text)] != nil {
                return size
            }
            size -= 1
        }
        return 0
    }

    /// Units of one clause; `written` is the whole text as tokens and `places` where each word sits in it.
    func units(_ words: [NWord], _ places: [Int], _ written: [String]) -> [DizioneUnit] {
        var units: [DizioneUnit] = []
        var index = 0
        while index < words.count {
            let token = words[index]
            if let phones = token.phones {
                units.append(DizioneUnit(token.text, phones, "p", attach: token.attach, source: "inline"))
            } else if token.spell {
                units.append(DizioneUnit(token.text, spell(token.text), "p", attach: token.attach, source: "letters"))
            } else {
                let size = nameStarts.contains(token.text) ? nameSize(words, index) : 0
                if size > 0 {
                    let key = words[index..<(index + size)].map(\.text)
                    for (position, (text, e)) in zip(key, names[key]!).enumerated() {
                        units.append(DizioneUnit(text, entry(text, e) ?? [], "p", attach: token.attach && position == 0, source: "name"))
                    }
                    index += size
                    continue
                }
                let phraseCount = phraseSize(words, index)
                if phraseCount > 0 {
                    let key = words[index..<(index + phraseCount)].map(\.text)
                    let (kind, forms, final) = phrases[key]!
                    if forms.count == 1 {
                        units.append(DizioneUnit(key.joined(separator: " "), forms[0], kind, final: final, attach: token.attach,
                                                 source: "phrase"))
                    } else {
                        for (position, (text, form)) in zip(key, forms).enumerated() {
                            units.append(DizioneUnit(text, form, kind, attach: token.attach && position == 0, source: "phrase"))
                        }
                    }
                    index += phraseCount
                    continue
                }
                if let homographs, !written.isEmpty, homographs.covers(token.text), exceptions[token.text] == nil {
                    let (text, ending) = homographs.pronounce(token.text, written, places[index], token.attach)
                    let base = (try? DizioneConvert.fromText(text)) ?? []
                    let phones = ending && !base.isEmpty ? DizioneMorphology.plural(base) : base
                    units.append(DizioneUnit(token.text, phones, "c", attach: token.attach, source: "homograph"))
                } else if let f = functions[token.text] {
                    let (kind, form, final) = f
                    units.append(DizioneUnit(token.text, form, kind, final: final, attach: token.attach, source: "function"))
                } else {
                    let (phones, source) = word(token.text)
                    units.append(DizioneUnit(token.text, phones, "c", attach: token.attach, source: source))
                }
            }
            index += 1
        }
        return units
    }

    /// Clauses and marks in order.
    func pieces(_ text: String) -> [Piece] {
        let stream = normalizer.tokens(text)
        let written = stream.map { t -> String in
            switch t {
            case .punct(let m): return m
            case .word(let w): return !w.raw.isEmpty ? w.raw : !w.text.isEmpty ? w.text : "x"
            }
        }
        var out: [Piece] = []
        var words: [NWord] = [], places: [Int] = []
        func flush() {
            guard !words.isEmpty else { return }
            let u = units(words, places, written)
            DizioneSentence.stressClause(u)
            DizioneSentence.joinClause(u)
            out.append(.words(DizioneSentence.groups(u)))
            words = []
            places = []
        }
        for (place, token) in stream.enumerated() {
            switch token {
            case .punct(let m):
                flush()
                out.append(.mark(m))
            case .word(let w):
                words.append(w)
                places.append(place)
            }
        }
        flush()
        return out
    }

    /// Text → symbols, ids and stress. Throws `nothingToPronounce` for text with nothing to say.
    func phonemize(_ text: String) throws -> Phonemized {
        guard !Py.strip(text).isEmpty else { throw DizioneError.nothingToPronounce }
        return try DizioneSymbols.tokenize(pieces(text))
    }
}
