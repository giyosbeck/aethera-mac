// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/stress.py (LiteStress: dictionary + accent.onnx;
// the homograph model of FullStress is not ported). Stress data from ruaccent (MIT), Copyright 2026 Denis Petrov.
import Foundation

/// Word lists of stress.py (copied by script from the pinned source).
enum RuStressTables {
    /// Function words normally unstressed.
    static let clitics: Set<String> = [
        "а", "б", "без", "безо", "бы", "в", "во", "для", "до", "ж",
        "же", "за", "и", "из", "изо", "к", "ко", "ли", "ль", "на",
        "над", "не", "ни", "но", "о", "об", "обо", "от", "ото", "по",
        "под", "подо", "пред", "предо", "при", "про", "с", "со", "у",
    ]
    static let enclitics: Set<String> = ["ка", "либо", "нибудь", "таки", "то"]
    static let proclitics: Set<String> = ["кое", "кой"]
    static let neStressed: Set<String> = ["был", "были", "было"]
    static let patronymics: [String: String] = [
        "андреевич": "андр+еевич", "алексеевна": "алекс+еевна", "константинович": "констант+инович",
        "романович": "ром+анович", "иванович": "ив+анович", "павлович": "п+авлович",
        "игоревич": "+игоревич", "дмитриевич": "дм+итриевич", "глебович": "гл+ебович",
    ]
    static let preferred: [String: String] = [
        "после": "п+осле", "года": "г+ода", "году": "год+у", "дома": "д+ома",
        "времени": "вр+емени", "воды": "вод+ы", "гости": "г+ости", "самого": "с+амого",
        "самом": "с+амом", "самой": "с+амой", "потом": "пот+ом", "пора": "пор+а",
        "саду": "сад+у", "берегу": "берег+у", "вечера": "в+ечера", "моем": "моём",
        "нем": "нём", "семью": "с+емью", "лесу": "лес+у", "семьи": "семь+и",
        "объем": "объём", "подъем": "подъём", "пятой": "п+ятой", "полу": "пол+у",
        "еды": "ед+ы", "века": "в+ека", "такая": "так+ая", "тому": "том+у",
        "должно": "должн+о", "мало": "м+ало", "начал": "н+ачал", "передал": "п+ередал",
        "светло": "светл+о", "широко": "широк+о", "части": "ч+асти", "соли": "с+оли",
        "боли": "б+оли", "кости": "к+ости", "женя": "ж+еня", "андреевич": "андр+еевич",
        "алексеевна": "алекс+еевна", "константинович": "констант+инович", "романович": "ром+анович", "иванович": "ив+анович",
        "павлович": "п+авлович", "игоревич": "+игоревич", "дмитриевич": "дм+итриевич", "глебович": "гл+ебович",
    ]
    static let vowels = Set("аеёиоуыэюя".unicodeScalars)
}

/// `LiteStress`: normalised Russian text -> "+"-stressed text.
final class RuLiteStress: @unchecked Sendable {
    let dictionary: RuStressDictionary
    let model: RuAccentModel
    private static let word = RuRegex(#"[а-яё+]+(?:-[а-яё+]+)*"#, ignoreCase: true)

    init(dictionary: RuStressDictionary, model: RuAccentModel) {
        self.dictionary = dictionary
        self.model = model
    }

    /// Lowercase key without "+", ё folded to е.
    static func fold(_ word: String) -> String { RuText.replace(RuText.replace(RuText.lower(word), "+", ""), "ё", "е") }

    /// Remove a "+" before ё.
    static func canonical(_ stressed: String) -> String { RuText.replace(RuText.replace(stressed, "+ё", "ё"), "+Ё", "Ё") }

    /// Stress implied by ё or by a single vowel, else nil.
    static func implied(_ word: String) -> String? {
        let word = RuText.lower(word)
        if RuText.contains(word, "ё") { return word }
        let vowels = word.unicodeScalars.enumerated().filter { RuStressTables.vowels.contains($0.element) }.map(\.offset)
        guard vowels.count == 1 else { return nil }
        return word.py(nil, vowels[0]) + "+" + word.py(vowels[0])
    }

    /// Copy the "+" marks and ё of lowercase `reading` onto `word`, keeping its case.
    static func apply(_ word: String, _ reading: String) -> String {
        var letters = word.unicodeScalars.makeIterator()
        var out = ""
        for c in reading.unicodeScalars {
            if c == "+" { out.unicodeScalars.append(c); continue }
            guard let l = letters.next() else { break }   // same letters by construction (equal fold)
            out += Py.isUpper(String(l)) ? RuText.upper(String(c)) : String(c)
        }
        return out
    }

    func lexicon(_ key: String) -> [String]? { dictionary.readings(folded: key) }

    /// Stressed readings of `word`, most frequent first, or [].
    func readings(_ word: String) -> [String] {
        let word = RuText.replace(RuText.lower(word), "+", "")
        if RuStressTables.clitics.contains(word) { return [] }
        var found = lexicon(Self.fold(word)) ?? []
        if RuText.contains(word, "ё") { found = found.filter { RuText.same(RuText.replace($0, "+", ""), word) } }
        if !found.isEmpty { return found }
        return Self.implied(word).map { [$0] } ?? []
    }

    func known(_ part: String) -> String? { readings(part).first }

    /// Lowercase hyphen parts, "" for clitic parts.
    static func parts(_ word: String) -> [String] {
        let parts = RuText.split(RuText.lower(word), "-")
        return parts.enumerated().map { i, p in
            RuStressTables.clitics.contains(p) || (i > 0 && RuStressTables.enclitics.contains(p))
                || (i < parts.count - 1 && RuStressTables.proclitics.contains(p)) ? "" : p
        }
    }

    /// Output policy: clitics unmarked, no "+" before ё.
    static func finish(_ word: String) -> String {
        let lowers = parts(RuText.replace(word, "+", ""))
        return zip(RuText.split(word, "-"), lowers).map { p, lower in
            lower.isEmpty ? RuText.replace(p, "+", "") : canonical(p)
        }.joined(separator: "-")
    }

    func stressSpan(_ word: String) throws -> String {
        if RuText.contains(word, "+") { return word }
        if RuText.contains(word, "-"), let full = lexicon(Self.fold(word)), let first = full.first {
            return Self.apply(word, first)
        }
        var out: [String] = []
        for (part, lower) in zip(RuText.split(word, "-"), Self.parts(word)) {
            var stressed: String?
            if !lower.isEmpty { stressed = try known(lower) ?? model.predict(lower) }
            if let stressed, !stressed.isEmpty, Self.fold(stressed) == Self.fold(part) {
                out.append(Self.apply(part, stressed))
            } else {
                out.append(part)
            }
        }
        return out.joined(separator: "-")
    }

    /// Stress every word, then the не был rule (н+е был, н+е было).
    func accentuate(_ text: String) throws -> String {
        let matches = Self.word.finditer(text)
        var words = try matches.map { Self.finish(try stressSpan($0.g(0))) }
        if words.count > 1 {
            for i in 1..<words.count {
                let between = text.u(matches[i - 1].end(), matches[i].start())
                if Self.fold(words[i - 1]) == "не", RuStressTables.neStressed.contains(Self.fold(words[i])),
                   Py.isSpace(between), !RuText.contains(matches[i - 1].g(0) + matches[i].g(0), "+") {
                    words[i - 1] = Self.apply(matches[i - 1].g(0), "н+е")
                    words[i] = RuText.replace(words[i], "+", "")
                }
            }
        }
        var out = ""
        var end = 0
        for (m, word) in zip(matches, words) {
            out += text.u(end, m.start()) + word
            end = m.end()
        }
        return out + text.u(end)
    }
}
