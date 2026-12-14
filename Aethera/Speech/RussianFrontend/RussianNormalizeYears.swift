// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/normalize.py (years, Roman numerals, places,
// abbreviations, fractions).
import Foundation

extension RuNormalize {
    private static let nounBefore = RuRegex(#"(?<![\w+-])([\#(T.letter)+]{3,})[ \t]+$"#)

    static func afterNoun(_ text: String, _ start: Int) -> Bool {
        guard let m = nounBefore.search(RuText.head(text, start)) else { return false }
        let word = T.plainWord(m.g(1))
        return !T.notNouns.contains(word) && !RuText.hasSuffix(word, anyOf: T.verbEndings)
    }

    /// The year forms without "лет", longest first (`sorted(set(...), key=len, reverse=True)`).
    static func longestFirst(_ forms: [String]) -> String {
        var seen = Set<String>(), unique: [String] = []
        for f in forms where !seen.contains(f) { seen.insert(f); unique.append(f) }
        return unique.enumerated().sorted { a, b in
            let la = a.element.unicodeScalars.count, lb = b.element.unicodeScalars.count
            return la != lb ? la > lb : a.offset < b.offset
        }.map(\.element).joined(separator: "|")
    }

    private static let god = T.nouns["год"]!
    private static let godStressed = T.stressed["год"]!
    private static let yearForms = longestFirst((god.singular + god.plural).filter { $0 != "лет" })
    private static let yearRangeStart = RuRegex(
        #"\b(?P<p>[сС]о?|[оО]т)\s+(?P<y>\d{3,4})(?=\s+(?:по|до)\s+\d{3,4}\s*(?:гг?\.|(?:\#(yearForms))\b))"#)
    private static let yearRe = RuRegex(
        #"(?<![\d,.])(?P<y>\d{3,4})(?:\s?[-–—]\s?(?P<y2>\d{3,4}))?(?P<suf>-[а-яё]+)?"#
            + #"\s*(?P<noun>гг\.|г\.|(?:\#(yearForms))\b)"#)

    /// в 1999 году, 2026 г., 1941–1945 гг.
    static func years(_ text: String) throws -> String {
        let t = try yearRangeStart.sub(text) { m in "\(m.g("p")) \(try ordinal(RuText.int(m.g("y")), "gen"))" }
        return try yearRe.sub(t) { m in
            let noun = m.g("noun"), suffix = m.group("suf")
            let prep = preposition(m.string, m.start())
            let pluralNoun = noun == "гг." || god.plural.contains(noun)
            let stressedForms = pluralNoun ? godStressed.plural : godStressed.singular
            let plainForms = pluralNoun ? god.plural : god.singular
            let c: String
            var word: String
            if noun == "г." || noun == "гг." {
                c = !prep.isEmpty ? casesFor(prep, T.yearPrepositions)[0]
                    : afterNoun(m.string, m.start()) ? "gen" : "nom"
                word = RuText.replace(stressedForms[RuNumbers.index(c)], "л+ет", "год+ов")   // до 1995 гг.
                if sentenceEnd(m.string, m.end()) { word += "." }
            } else {
                let options = cases.filter { plainForms[RuNumbers.index($0)] == noun }
                c = casesFor(prep, T.yearPrepositions).first { options.contains($0) } ?? options[0]
                word = restress(noun, stressedForms[RuNumbers.index(c)])
            }
            let plural = !(suffix ?? "").isEmpty && pluralNoun
            let yearList = [m.g("y")] + ((m.group("y2") ?? "").isEmpty ? [] : [m.g("y2")])
            return try yearList.map { try ordinal(RuText.int($0), c, "m", plural) }.joined(separator: " — ") + " " + word
        }
    }

    static func toRoman(_ n: Int) -> String {
        var n = n, out = ""
        for (value, symbol) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"),
                                (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] {
            while n >= value { out += symbol; n -= value }
        }
        return out
    }

    static func roman(_ token: String) -> Int? {
        let token = RuText.replace(token, "Х", "X")
        let valueOf: [Unicode.Scalar: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        var total = 0, previous = 0
        for c in token.unicodeScalars.reversed() {
            guard let value = valueOf[c] else { return nil }
            total = value < previous ? total - value : total + value
            previous = max(previous, value)
        }
        return 0 < total && total < 4000 && toRoman(total) == token ? total : nil
    }

    private static let vek = T.nouns["век"]!
    private static let vekStressed = T.stressed["век"]!
    private static let numeral = "[IVXLCХ]+"
    private static let centuryRe = RuRegex(
        #"(?<![\w-])(?P<n>\#(numeral))(?:\s?[-–—]\s?(?P<n2>\#(numeral)))?\s+"#
            + #"(?P<noun>вв\.|в\.|(?:\#(longestFirst(vek.singular + vek.plural)))\b)"#)
    private static let nameRe = RuRegex(#"(?P<name>\b[\#(T.upper)]?[а-яё]{2,})[ \t]+(?P<n>[IVX]+)\b(?![\w-])"#)

    /// Centuries, monarchs and section numbers in Roman numerals.
    static func romans(_ text: String) throws -> String {
        let t = try centuryRe.sub(text) { m in
            let noun = m.g("noun")
            let prep = preposition(m.string, m.start())
            let c: String
            var word: String
            if noun == "в." || noun == "вв." {
                c = casesFor(prep, T.yearPrepositions)[0]
                word = (noun == "вв." ? vekStressed.plural : vekStressed.singular)[RuNumbers.index(c)]
                if sentenceEnd(m.string, m.end()) { word += "." }
            } else {
                let isSingular = vek.singular.contains(noun)
                let plain = isSingular ? vek.singular : vek.plural
                let stressedForms = isSingular ? vekStressed.singular : vekStressed.plural
                let options = cases.filter { plain[RuNumbers.index($0)] == noun }
                c = casesFor(prep, T.yearPrepositions).first { options.contains($0) } ?? options[0]
                word = restress(noun, stressedForms[RuNumbers.index(c)])
            }
            let raw = [m.group("n"), m.group("n2")].compactMap { $0 }.filter { !$0.isEmpty }.map(roman)
            if raw.contains(where: { $0 == nil }) { return m.g(0) }
            return try raw.compactMap { $0 }.map { try ordinal($0, c) }.joined(separator: " — ") + " " + word
        }
        return try nameRe.sub(t) { m in
            var word = m.g("name")
            guard let value = roman(m.g("n")) else { return m.g(0) }
            let plain = T.plainWord(word)
            let first = RuText.string(word.unicodeScalars.prefix(1))
            guard T.forms[plain] != nil || Py.isUpper(first) else { return m.g(0) }
            let gender: String, c: String
            if let lemma = T.forms[plain] {   // глава IV, том II
                let n = try noun(lemma)
                gender = n.gender
                c = cases.first { n.singular[RuNumbers.index($0)] == plain } ?? "nom"
                word = restress(word, try noun(lemma, stressed: true).singular[RuNumbers.index(c)])
            } else {   // Пётр I, при Екатерине II
                gender = T.queens.contains { RuText.hasPrefix(plain, $0) } ? "f" : "m"
                let byEnding = T.nameEndings[gender]!.first { RuText.hasSuffix(plain, $0.0) }?.1 ?? ["nom"]
                let byPreposition = casesFor(preposition(m.string, m.start()))
                c = byPreposition.first { byEnding.contains($0) } ?? byEnding[0]
            }
            return "\(word) \(try ordinal(value, c, gender))"
        }
    }

    private static let digitBefore = RuRegex(#"\d\s*$"#)
    private static let placeRes: [(RuRegex, String)] = T.places.map { pattern, lemma, follows in
        let after = ["name": #"(?=\s*[\#(T.upper)])"#, "number": #"(?=\s*\d)"#, "any": #"(?=\s*\S)"#][follows]!
        return (RuRegex(#"(?<![\w.-])"# + pattern + after), lemma)
    }

    /// г. Москва, ул. Ленина, д. 5.
    static func places(_ text: String) -> String {
        var t = text
        for (re, lemma) in placeRes {
            t = re.sub(t) { m in
                if digitBefore.search(RuText.head(m.string, m.start())) != nil { return m.g(0) }   // 5 ч. 30 мин.
                let c = casesFor(preposition(m.string, m.start()), T.locativePrepositions)[0]
                return T.stressed[lemma]!.singular[RuNumbers.index(c)]
            }
        }
        return t
    }

    private static let digitJustBefore = RuRegex(#"\d\s?$"#)
    private static let abbreviationRes: [(RuRegex, String)] = T.abbreviations.map { pattern, long in
        let s = pattern.unicodeScalars
        let capitalised = RuText.upper(RuText.string(s.prefix(1))) + RuText.string(s.dropFirst())   // См. рис. 3
        return (RuRegex(#"(?<![\w.])(?:"# + pattern + "|" + capitalised + ")"), long)
    }

    /// т.е., проф., №.
    static func abbreviations(_ text: String) -> String {
        var t = text
        for (re, long) in abbreviationRes {
            t = re.sub(t) { m in
                if digitJustBefore.search(RuText.head(m.string, m.start())) != nil { return m.g(0) }   // 75 см.
                let final = T.sentenceFinal.contains(long) && sentenceEnd(m.string, m.end())
                return long + (final ? "." : "")
            }
        }
        return t
    }

    private static let fractionRe = RuRegex(#"(?<![\d/,])(\d+)/(\d+)(?![\d/])"#)

    /// 3/4 -> три четвёртых; дом 5/2 -> дом 5 дробь 2.
    static func fractions(_ text: String) throws -> String {
        try fractionRe.sub(text) { m in
            let numerator = RuText.int(m.g(1)), denominator = RuText.int(m.g(2))
            let prep = preposition(m.string, m.start())
            let before = lettersBefore.search(RuText.head(m.string, m.start()))
            let afterForm = before.map { T.forms[T.plainWord($0.g(1))] != nil } ?? false
            if 0 < numerator && numerator < denominator && denominator <= 100 && !afterForm {
                return try fraction(numerator, denominator, casesFor(prep)[0])
            }
            return "\(m.g(1)) дробь \(m.g(2))"
        }
    }
}
