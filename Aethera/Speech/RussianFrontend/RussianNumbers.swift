// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/numbers.py.
import Foundation

/// Russian cardinal, ordinal, decimal and fractional numerals (unmarked; the normaliser adds stress marks).
/// Python indexes its tables without a guard and raises IndexError from 10^15 up (`HUNDREDS[h]`, `UNITS[n]`);
/// here those lookups throw `RussianFrontendError.unreadable` instead, so the same inputs fail, without a trap.
enum RuNumbers {
    static let cases = ["nom", "gen", "dat", "acc", "ins", "prep"]

    static let one: [String: [String]] = [
        "m": ["один", "одного", "одному", "один", "одним", "одном"],
        "f": ["одна", "одной", "одной", "одну", "одной", "одной"],
        "n": ["одно", "одного", "одному", "одно", "одним", "одном"],
        "pl": ["одни", "одних", "одним", "одни", "одними", "одних"],
    ]
    static let few: [Int: [String]] = [
        2: ["два", "двух", "двум", "два", "двумя", "двух"],
        3: ["три", "трёх", "трём", "три", "тремя", "трёх"],
        4: ["четыре", "четырёх", "четырём", "четыре", "четырьмя", "четырёх"],
    ]
    static let collective: [Int: [String]] = [
        2: ["двое", "двоих", "двоим", "двое", "двоими", "двоих"],
        3: ["трое", "троих", "троим", "трое", "троими", "троих"],
        4: ["четверо", "четверых", "четверым", "четверо", "четверыми", "четверых"],
    ]
    static let units = ["ноль", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять",
                        "десять", "одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать",
                        "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
    static let tens = ["", "", "двадцать", "тридцать", "сорок", "пятьдесят", "шестьдесят", "семьдесят", "восемьдесят",
                       "девяносто"]
    static let hundreds = ["", "сто", "двести", "триста", "четыреста", "пятьсот", "шестьсот", "семьсот", "восемьсот",
                           "девятьсот"]
    static let zero = ["ноль", "ноля", "нолю", "ноль", "нолём", "ноле"]
    /// Scale nouns, largest first; тысяча is feminine, the others masculine.
    static let scales: [(Int, String)] = [(1_000_000_000_000, "триллион"), (1_000_000_000, "миллиард"),
                                          (1_000_000, "миллион"), (1000, "тысяча")]
    static let scaleForms: [String: (singular: [String], plural: [String])] = {
        var forms: [String: (singular: [String], plural: [String])] = [
            "тысяча": (["тысяча", "тысячи", "тысяче", "тысячу", "тысячей", "тысяче"],
                       ["тысячи", "тысяч", "тысячам", "тысячи", "тысячами", "тысячах"]),
        ]
        for w in ["миллион", "миллиард", "триллион"] {
            forms[w] = ([w, w + "а", w + "у", w, w + "ом", w + "е"],
                        [w + "ы", w + "ов", w + "ам", w + "ы", w + "ами", w + "ах"])
        }
        return forms
    }()
    static let ordinalUnits = ["нулев", "перв", "втор", "трет", "четвёрт", "пят", "шест", "седьм", "восьм", "девят",
                               "десят", "одиннадцат", "двенадцат", "тринадцат", "четырнадцат", "пятнадцат",
                               "шестнадцат", "семнадцат", "восемнадцат", "девятнадцат"]
    static let ordinalTens = ["", "", "двадцат", "тридцат", "сороков", "пятидесят", "шестидесят", "семидесят",
                              "восьмидесят", "девяност"]
    static let stressedStems: Set<String> = ["нулев", "втор", "шест", "седьм", "восьм", "сороков"]
    static let hardEndings: [String: [String]] = [
        "m": ["ый", "ого", "ому", "ый", "ым", "ом"],
        "f": ["ая", "ой", "ой", "ую", "ой", "ой"],
        "n": ["ое", "ого", "ому", "ое", "ым", "ом"],
        "pl": ["ые", "ых", "ым", "ые", "ыми", "ых"],
    ]
    static let softEndings: [String: [String]] = [
        "m": ["ий", "ьего", "ьему", "ий", "ьим", "ьем"],
        "f": ["ья", "ьей", "ьей", "ью", "ьей", "ьей"],
        "n": ["ье", "ьего", "ьему", "ье", "ьим", "ьем"],
        "pl": ["ьи", "ьих", "ьим", "ьи", "ьими", "ьих"],
    ]

    /// `CASES.index(case)`.
    static func index(_ c: String) -> Int { cases.firstIndex(of: c) ?? 0 }

    /// `table[i]` where Python would raise IndexError.
    static func at(_ table: [String], _ i: Int) throws -> String {
        guard i >= 0, i < table.count else { throw RussianFrontendError.unreadable("index \(i)") }
        return table[i]
    }

    static func dropLast(_ s: String, _ n: Int) -> String { RuText.string(s.unicodeScalars.dropLast(n)) }

    /// Plural form from (1, 2–4, 5+): рубль / рубля / рублей.
    static func pluralForm(_ n: Int, _ forms: [String]) -> String {
        let n = n.magnitude
        if n % 10 == 1 && n % 100 != 11 { return forms[0] }
        if [2, 3, 4].contains(n % 10) && ![12, 13, 14].contains(n % 100) { return forms[1] }
        return forms[2]
    }

    /// пять…двадцать/тридцать: -ью in the instrumental, -и in gen/dat/prep.
    static func iDeclension(_ word: String, _ c: String) -> String {
        if c == "nom" || c == "acc" { return word }
        if word == "восемь" { return c == "ins" ? "восемью" : "восьми" }
        return dropLast(word, 1) + (c == "ins" ? "ью" : "и")
    }

    static func unit(_ n: Int, _ c: String, _ gender: String = "m") throws -> String {
        if let forms = few[n] {
            if gender == "f" && (c == "nom" || c == "acc") { return n == 2 ? "две" : forms[0] }
            return forms[index(c)]
        }
        return iDeclension(try at(units, n), c)
    }

    static func tensWord(_ t: Int, _ c: String) throws -> String {
        if c == "nom" || c == "acc" { return try at(tens, t) }
        if t == 4 { return "сорока" }
        if t == 9 { return "девяноста" }
        if t == 2 || t == 3 { return iDeclension(try at(tens, t), c) }
        let first = iDeclension(try at(units, t), c)   // пятьдесят -> пятидесяти, пятьюдесятью
        return first + (c == "ins" ? "десятью" : "десяти")
    }

    static func hundredsWord(_ h: Int, _ c: String) throws -> String {
        if c == "nom" || c == "acc" { return try at(hundreds, h) }
        if h == 1 { return "ста" }
        let tail = ["gen": "сот", "dat": "стам", "ins": "стами", "prep": "стах"][c] ?? ""
        return try unit(h, c) + tail
    }

    static func group(_ n: Int, _ c: String, _ gender: String,
                      last: ((Int, Bool) throws -> String)? = nil) throws -> [String] {
        var words: [String] = []
        let hundredsCount = n / 100
        var rest = n % 100
        if hundredsCount != 0 { words.append(try hundredsWord(hundredsCount, c)) }
        if rest >= 20 {
            words.append(try tensWord(rest / 10, c))
            rest %= 10
        }
        if rest != 0 {
            if let last, rest <= 4 {
                words.append(try last(rest, !words.isEmpty))
            } else if rest == 1 {
                words.append(one[gender]![index(c)])
            } else {
                words.append(try unit(rest, c, gender))
            }
        }
        return words
    }

    static func split(_ n: Int) -> [(Int, String?)] {
        var parts: [(Int, String?)] = []
        var n = n
        for (size, noun) in scales where n >= size {
            parts.append((n / size, noun))
            n %= size
        }
        if n != 0 { parts.append((n, nil)) }
        return parts
    }

    static func scaleNoun(_ count: Int, _ noun: String, _ c: String) -> String {
        let (singular, plural) = scaleForms[noun]!
        let i = index(c)
        if c == "nom" || c == "acc" { return pluralForm(count, [singular[i], singular[1], plural[1]]) }
        return count % 10 == 1 && count % 100 != 11 ? singular[i] : plural[i]
    }

    static func scaleWords(_ count: Int, _ noun: String, _ c: String, leading: Bool) throws -> [String] {
        let gender = noun == "тысяча" ? "f" : "m"
        let words = count == 1 && leading ? [] : try group(count, c, gender)
        return words + [scaleNoun(count, noun, c)]
    }

    /// Cardinal `n` in the case and gender asked for.
    static func cardinal(_ n: Int, _ c: String = "nom", _ gender: String = "m", _ animate: Bool = false,
                         plural: Bool = false) throws -> String {
        if n < 0 {
            guard n != Int.min else { throw RussianFrontendError.unreadable("\(n)") }
            return "минус " + (try cardinal(-n, c, gender, animate, plural: plural))
        }
        if n == 0 { return zero[index(c)] }
        guard one[gender] != nil else { throw RussianFrontendError.unreadable("gender \(gender)") }
        let i = index(c)
        let asGenitive = c == "acc" && animate
        func last(_ ones: Int, _ compound: Bool) throws -> String {
            if ones == 1 {
                let form = one[plural ? "pl" : gender]!
                return asGenitive && (plural || gender == "m") ? form[1] : form[i]
            }
            if plural { return collective[ones]![asGenitive ? 1 : i] }
            if asGenitive && gender != "n" && !compound { return few[ones]![1] }
            return try unit(ones, c == "acc" ? "nom" : c, gender)
        }
        var words: [String] = []
        let parts = split(n)
        for (count, noun) in parts {
            if let noun {
                words += try scaleWords(count, noun, c, leading: words.isEmpty)
            } else {
                words += try group(count, c, gender) { ones, compound in try last(ones, compound || parts.count > 1) }
            }
        }
        return words.joined(separator: " ")
    }

    static func adjective(_ stem: String, _ c: String, _ gender: String, _ plural: Bool, _ animate: Bool) throws -> String {
        let key = plural ? "pl" : gender
        let lastWord = stem.components(separatedBy: " ").last ?? stem
        guard let endings = (lastWord == "трет" ? softEndings : hardEndings)[key] else {
            throw RussianFrontendError.unreadable("gender \(key)")   // Python: KeyError
        }
        var i = index(c)
        if c == "acc" && (key == "m" || key == "pl") { i = animate ? 1 : 0 }
        var ending = endings[i]
        if ending == "ый" && stressedStems.contains(lastWord) { ending = "ой" }
        return stem + ending
    }

    /// Combining form for 0 < n < 1000 (двухтысячный, пятилетний).
    static func compoundPrefix(_ n: Int) throws -> String {
        var words: [String] = []
        let hundredsCount = n / 100
        var rest = n % 100
        if hundredsCount != 0 { words.append(hundredsCount == 1 ? "сто" : try hundredsWord(hundredsCount, "gen")) }
        if rest >= 20 {
            words.append(rest / 10 == 9 ? "девяносто" : try tensWord(rest / 10, "gen"))
            rest %= 10
        }
        if rest == 1 {
            words.append("одно")
        } else if rest != 0 {
            words.append(try unit(rest, "gen"))
        }
        return words.joined()
    }

    static func ordinalGroup(_ n: Int) throws -> ([String], String) {
        let hundredsCount = n / 100, rest = n % 100
        var words: [String] = []
        if rest == 0 { return (words, hundredsCount == 1 ? "сот" : try hundredsWord(hundredsCount, "gen")) }
        if hundredsCount != 0 { words.append(try at(hundreds, hundredsCount)) }
        if rest < 20 { return (words, ordinalUnits[rest]) }
        let (t, ones) = rest.quotientAndRemainder(dividingBy: 10)
        if ones == 0 { return (words, ordinalTens[t]) }
        words.append(tens[t])
        return (words, ordinalUnits[ones])
    }

    /// Ordinal `n` (1999 -> тысяча девятьсот девяносто девятый).
    static func ordinal(_ n: Int, _ c: String = "nom", _ gender: String = "m", _ plural: Bool = false,
                        _ animate: Bool = false) throws -> String {
        guard n >= 0 else { throw RussianFrontendError.unreadable("ordinal of \(n)") }
        if n == 0 { return try adjective("нулев", c, gender, plural, animate) }
        let parts = split(n)
        var words: [String] = []
        for (count, noun) in parts.dropLast() {
            words += try scaleWords(count, noun!, "nom", leading: words.isEmpty)
        }
        let (count, noun) = parts[parts.count - 1]
        if let noun {
            let prefix = count == 1 ? "" : try compoundPrefix(count)
            let stem = prefix + (noun == "тысяча" ? dropLast(noun, 1) : noun) + "н"
            words.append(try adjective(stem, c, gender, plural, animate))
        } else {
            let (before, stem) = try ordinalGroup(count)
            words += before + [try adjective(stem, c, gender, plural, animate)]
        }
        return words.joined(separator: " ")
    }

    /// 10 ** k, saturated (Python's int is unbounded; ordinal() raises on anything that large anyway).
    static func power10(_ k: Int) -> Int {
        var v = 1
        for _ in 0..<k {
            let (m, o) = v.multipliedReportingOverflow(by: 10)
            if o { return Int.max }
            v = m
        }
        return v
    }

    /// Decimal: ("3", "05") -> три целых пять сотых.
    static func decimal(_ whole: String, _ fractionDigits: String, _ c: String = "nom") throws -> String {
        if fractionDigits.isEmpty { return try cardinal(RuText.int(whole), c) }
        let w = RuText.int(whole), f = RuText.int(fractionDigits)
        var words = [try cardinal(w, c, "f"), try share("цел", w, c)]
        words.append(try cardinal(f, c, "f"))
        words.append(try share(dropLast(try ordinal(power10(fractionDigits.unicodeScalars.count)), 2), f, c))
        return words.joined(separator: " ")
    }

    /// Fraction: (3, 4) -> три четвёртых.
    static func fraction(_ numerator: Int, _ denominator: Int, _ c: String = "nom") throws -> String {
        "\(try cardinal(numerator, c, "f")) \(try share(dropLast(try ordinal(denominator), 2), numerator, c))"
    }

    static func share(_ stem: String, _ count: Int, _ c: String) throws -> String {
        if count % 10 == 1 && count % 100 != 11 { return try adjective(stem, c, "f", false, false) }
        return try adjective(stem, c == "nom" || c == "acc" ? "gen" : c, "f", true, true)
    }

    /// Digit by digit: "007" -> ноль ноль семь.
    static func digits(_ text: String) -> String {
        text.unicodeScalars.map { units[Py.digitValue($0)] }.joined(separator: " ")
    }
}
