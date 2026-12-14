// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/normalize.py (signs, acronyms, Latin words,
// powers, symbols, standalone units, homoglyphs).
import Foundation

extension RuNormalize {
    private static let minusSign = RuRegex(#"(?:(?<=[\s(\"])|^)[-–](?=\d)"#)
    private static let plusSign = RuRegex(#"(?:(?<=[\s(\"])|^)\+(?=\d)"#)
    private static let plusBetween = RuRegex(#"(?<=[A-Za-z\#(T.letter)\d)+])\+(?=\d)"#)
    private static let about = RuRegex(#"[~≈]\s?(?=\d)"#)
    private static let timesSign = RuRegex(#"(?<=\d)\s?[×xхX*]\s?(?=\d)"#)
    private static let currencyFirst = RuRegex(
        #"(?P<c>[$€£₽¥₴])\s?(?P<n>\#(T.numberPattern))(?:\s?(?P<s>тыс\.|млн|млрд|трлн))?"#)

    /// -5, +5, ~5, 2×3, $5.
    static func signs(_ text: String) -> String {
        var t = minusSign.sub(text, template: "минус ")
        t = plusSign.sub(t, template: "плюс ")
        t = plusBetween.sub(t, template: " плюс ")
        t = about.sub(t, template: "около ")
        t = timesSign.sub(t, template: " на ")
        return currencyFirst.sub(t) { m in
            let s = m.group("s").map { $0.isEmpty ? "" : " " + $0 } ?? ""
            return "\(m.g("n"))\(s) \(m.g("c"))"
        }
    }

    private static let threeConsonants = RuRegex(#"[^\#(T.vowels)]{3}"#)
    private static let upperBefore = RuRegex(#"(?<![\w+])([\#(T.upper)]+)\s+$"#)
    private static let upperAfter = RuRegex(#"\s+([\#(T.upper)]+)(?![\w+])"#)
    private static let acronymRe = RuRegex(#"(?<![\w+])(?P<a>[\#(T.upper)]{2,})(?P<s>[а-яё]+)?(?![\w+])"#)

    static func wordLike(_ token: String) -> Bool {
        let length = token.unicodeScalars.count
        let vowels = token.unicodeScalars.filter { T.vowels.unicodeScalars.contains($0) }.count
        if length >= 5 { return Double(vowels) / Double(length) >= 0.25 }
        return length == 4 && vowels > 0 && threeConsonants.search(token) == nil
    }

    /// ФСБ is spelled out, МИД is read as a word.
    static func acronyms(_ text: String) -> String {
        acronymRe.sub(text) { m in
            let token = m.g("a"), suffix = m.group("s") ?? ""
            let key = RuText.lower(token)
            let before = upperBefore.search(RuText.head(m.string, m.start()))
            let after = upperAfter.match(RuText.tail(m.string, m.end()))
            let shouting = [before, after].contains { n in
                guard let n else { return false }
                return wordLike(n.g(1)) && !T.acronymWords.contains(RuText.lower(n.g(1)))
            }
            if T.acronymWords.contains(key) || wordLike(token) || (shouting && suffix.isEmpty) {   // ЭТО ОЧЕНЬ ВАЖНО
                return key + suffix
            }
            return key.unicodeScalars.map { T.letters[String($0)] ?? "" }.joined(separator: " ")
                + (suffix.isEmpty ? "" : " " + suffix)
        }
    }

    private static let latinDot = RuRegex(#"(?<=[A-Za-z])\.(?=[A-Za-z])"#)
    private static let latinWord = RuRegex(#"(?<![\w])[A-Za-z]+(?:[-'][A-Za-z]+)*(?![\w])"#)

    /// Latin words and acronyms into Cyrillic.
    static func latin(_ text: String) -> String {
        func word(_ token: String) -> String {
            let key = RuText.lower(token)
            if let known = T.latinWords[key] { return known }
            if Py.isUpper(token) && token.unicodeScalars.count <= 5 {
                return key.unicodeScalars.map { T.latinLetters[String($0)] ?? "" }.joined(separator: " ")
            }
            return transliterate(key)
        }
        let t = latinDot.sub(text, template: " точка ")   // example.com
        return latinWord.sub(t) { m in
            if let known = T.latinWords[RuText.lower(m.g(0))] { return known }
            return RuText.split(m.g(0), "-").map { word(RuText.replace($0, "'", "")) }.joined(separator: " ")
        }
    }

    /// Rule-based Latin -> Cyrillic for one lowercase word.
    static func transliterate(_ text: String) -> String {
        let w = Array(text.unicodeScalars), n = w.count
        func at(_ i: Int) -> String { i >= 0 && i < n ? String(w[i]) : (i < 0 && n + i >= 0 ? String(w[n + i]) : "") }
        func slice(_ a: Int, _ b: Int) -> String { a < min(b, n) ? RuText.string(w[a..<min(b, n)]) : "" }
        func isIn(_ c: String, _ set: String) -> Bool { RuText.contains(set, c) }
        func starts(_ p: String, _ i: Int) -> Bool { RuText.startsWith(w, p, at: i) }
        let hasVowel = w.contains { "aeiouy".unicodeScalars.contains($0) }
        var out = ""
        var i = 0
        while i < n {
            if i == 0 && (starts("kn", 0) || starts("wr", 0)) {
                out += w[0] == "k" ? "н" : "р"
                i += 2
                continue
            }
            if i == n - 1 && w[i] == "e"
                && ((n > 4 && !isIn(at(i - 1), "aeiouy"))
                    || (n == 4 && w[1] == "u" && !isIn(at(2), "aeiouyr"))
                    || (n == 3 && w[0] == "u" && !isIn(at(1), "aeiouyr"))
                    || (n == 4 && RuText.hasSuffix(text, "dge"))) {
                break
            }
            if starts("ation", i) && !starts("ational", i) { out += "ейшн"; i += 5; continue }
            if starts("ssion", i) { out += "шн"; i += 5; continue }
            if starts("sion", i) { out += i > 0 && isIn(at(i - 1), "aeiouy") ? "жн" : "шн"; i += 4; continue }
            if starts("dg", i) && ["e", "i", "y"].contains(slice(i + 2, i + 3)) { out += "дж"; i += 2; continue }
            if w[i] == "c" && ["e", "i", "y"].contains(slice(i + 1, i + 2)) { out += "с"; i += 1; continue }
            if w[i] == "y" && i == 0 && ["a", "e", "i", "o", "u"].contains(slice(1, 2)) { out += "й"; i += 1; continue }
            if w[i] == "e" && i == 0 && !["ee", "ea", "ew", "ey"].contains(where: { starts($0, 0) }) {
                out += "э"; i += 1; continue
            }
            if w[i] == "e" && starts("ation", i + 1) && !starts("ational", i + 1) { out += "и"; i += 1; continue }
            if w[i] == "u" && (i == 0 || !isIn(at(i - 1), "aeiouyrlj")) && i + 2 < n
                && !isIn(at(i + 1), "aeiouyr") && isIn(at(i + 2), "aeiouy") {
                out += "ю"; i += 1; continue
            }
            if hasVowel && i + 1 < n && w[i] == w[i + 1] && "bdfglmnprst".unicodeScalars.contains(w[i])
                && !(w[i] == "s" && slice(i + 2, i + 3) == "h") {
                if let rule = T.latinRules.first(where: { $0.0 == String(w[i]) }) { out += rule.1 }
                i += 2
                continue
            }
            if let rule = T.latinRules.first(where: { starts($0.0, i) }) {
                out += rule.1
                i += rule.0.unicodeScalars.count
            } else {
                i += 1
            }
        }
        return out
    }

    private static let powerRe = RuRegex(#"(?<![\d,])(\d+)\s?\^\s?(\d+)(?!\d)"#)

    /// 10^6 -> 10 в степени 6.
    static func powers(_ text: String) -> String { powerRe.sub(text, template: "\\1 в степени \\2") }

    private static let stressMark = RuRegex(#"\+(?=[\#(T.vowels)])"#)

    /// Remaining spoken symbols into words, keeping "+" stress marks.
    static func symbols(_ text: String) -> String {
        var t = stressMark.sub(text, template: "\u{0}")
        for (symbol, words) in T.symbols { t = RuText.replace(t, symbol, words) }
        return RuText.replace(t, "\u{0}", "+")
    }

    private static let standaloneRes: [(RuRegex, String, Bool)] = [
        ("тыс.", "тысяча"), ("млн", "миллион"), ("млрд", "миллиард"), ("трлн", "триллион"), ("руб.", "рубль"),
        ("коп.", "копейка"), ("км", "километр"), ("кг", "килограмм"),
    ].map { short, lemma in
        (RuRegex(#"(?<![\w.])"# + PyRegex.escape(short) + #"(?![\w])"#), T.stressed[lemma]!.plural[1],
         RuText.hasSuffix(short, "."))
    }

    /// тыс., млн, руб. without a number before them.
    static func standalone(_ text: String) -> String {
        var t = text
        for (re, long, dotted) in standaloneRes {
            t = re.sub(t) { m in long + (dotted && sentenceEnd(m.string, m.end()) ? "." : "") }
        }
        return t
    }

    private static let homoglyphMap: [Unicode.Scalar: Unicode.Scalar] = Dictionary(uniqueKeysWithValues:
        zip("ABCEHKMOPTXaceopxy".unicodeScalars, "АВСЕНКМОРТХасеорху".unicodeScalars).map { ($0, $1) })
    private static let mixedToken = RuRegex(#"[\#(T.letter)A-Za-z0-9+]+"#)
    private static let hasCyrillic = RuRegex(#"[\#(T.letter)]"#)
    private static let hasLatin = RuRegex(#"[A-Za-z]"#)
    private static let leadingLatinAcronym = RuRegex(#"^[A-Z]{2,}"#)

    /// Latin look-alikes inside mixed Cyrillic + Latin words (no digits): Pyccкий -> Русский.
    static func homoglyphs(_ text: String) -> String {
        mixedToken.sub(text) { m in
            let token = m.g(0)
            if token.unicodeScalars.contains(where: Py.isDigitChar) || hasCyrillic.search(token) == nil
                || hasLatin.search(token) == nil || leadingLatinAcronym.match(token) != nil {
                return token
            }
            let latinLetters = token.unicodeScalars.filter { ("A"..."Z").contains($0) || ("a"..."z").contains($0) }
            guard latinLetters.allSatisfy({ homoglyphMap[$0] != nil }) else { return token }
            return RuText.string(token.unicodeScalars.map { homoglyphMap[$0] ?? $0 })
        }
    }
}
