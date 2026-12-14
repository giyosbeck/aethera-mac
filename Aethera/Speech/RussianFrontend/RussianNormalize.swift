// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/normalize.py (helpers, phones, groups, dates,
// times and the pass order; the other passes are in RussianNormalize*.swift).
import Foundation

/// A number as the normaliser holds it: Python's `int | str` ("3,5" stays text).
enum RuValue: Sendable {
    case int(Int)
    case text(String)

    var intValue: Int? { if case .int(let n) = self { n } else { nil } }
}

/// Written Russian -> spoken Cyrillic words and punctuation (`rules`).
enum RuNormalize {
    typealias T = RuTables
    static let cases = RuNumbers.cases

    // MARK: numerals with stress marks (`_marked`)

    static func marked(_ words: String) -> String {
        RuText.split(words, " ").map { T.numeralStress[$0] ?? $0 }.joined(separator: " ")
    }
    static func cardinal(_ n: Int, _ c: String = "nom", _ gender: String = "m", _ animate: Bool = false,
                         plural: Bool = false) throws -> String {
        marked(try RuNumbers.cardinal(n, c, gender, animate, plural: plural))
    }
    static func ordinal(_ n: Int, _ c: String = "nom", _ gender: String = "m", _ plural: Bool = false,
                        _ animate: Bool = false) throws -> String {
        marked(try RuNumbers.ordinal(n, c, gender, plural, animate))
    }
    static func decimal(_ whole: String, _ part: String, _ c: String = "nom") throws -> String {
        marked(try RuNumbers.decimal(whole, part, c))
    }
    static func fraction(_ numerator: Int, _ denominator: Int, _ c: String = "nom") throws -> String {
        marked(try RuNumbers.fraction(numerator, denominator, c))
    }

    // MARK: helpers

    static func noun(_ lemma: String, stressed: Bool = false) throws -> RuNoun {
        guard let n = (stressed ? T.stressed : T.nouns)[lemma] else { throw RussianFrontendError.unreadable(lemma) }
        return n
    }

    static let next = RuRegex(#"\s+([\#(T.letter)+]+)"#)
    private static let sentenceEndRe = RuRegex(#"\s*$|\s+[\#(T.upper)A-Z\"(—]"#)
    private static let prepositionRe = RuRegex(#"(?:^|(?<=[\s(\"]))((?![\d_])\w[\w+-]*)\s+$"#)
    static let lettersBefore = RuRegex(#"([\#(T.letter)]+)\s+$"#)

    static func sentenceEnd(_ text: String, _ end: Int) -> Bool { sentenceEndRe.match(RuText.tail(text, end)) != nil }

    /// The preposition right before `start` (skipping минус/плюс), "" when the word there is not one.
    static func preposition(_ text: String, _ start: Int) -> String {
        var head = RuText.head(text, start)
        while true {
            guard let m = prepositionRe.search(head) else { return "" }
            let word = T.plainWord(m.g(1))
            if word != "минус" && word != "плюс" { return T.prepositions[word] != nil ? word : "" }
            head = RuText.head(head, m.start())
        }
    }

    static func casesFor(_ preposition: String, _ table: [String: [String]]? = nil) -> [String] {
        if let table, !table.isEmpty, let found = table[preposition] { return found }
        return T.prepositions[preposition] ?? ["nom"]
    }

    static func nextWord(_ text: String, _ end: Int) -> String {
        guard let m = next.match(text, at: end) else { return "" }
        return T.plainWord(m.g(1))
    }

    /// Copy the "+" of `stressed` onto `word` when they are the same word.
    static func restress(_ word: String, _ stressed: String) -> String {
        if RuText.contains(word, "+") || !RuText.same(T.plainWord(stressed), RuText.lower(word)) { return word }
        var letters = word.unicodeScalars.makeIterator()
        var out = ""
        for c in stressed.unicodeScalars {
            if c == "+" { out.unicodeScalars.append(c) } else if let l = letters.next() { out.unicodeScalars.append(l) }
        }
        return out
    }

    /// Form of `lemma` after `count` (an int or a decimal) in `case`.
    static func nounForm(_ lemma: String, _ count: RuValue, _ c: String, stressed: Bool = false) throws -> String {
        let n = try noun(lemma, stressed: stressed)
        let i = RuNumbers.index(c)
        guard case .int(let count) = count else { return n.gender == "p" ? n.plural[1] : n.singular[1] }
        let one = count % 10 == 1 && count % 100 != 11
        if count != 0 && count % 1000 == 0 { return n.plural[1] }   // тысяча рублей
        if n.gender == "p" { return one || (c != "nom" && c != "acc") ? n.plural[i] : n.plural[1] }
        if c != "nom" && c != "acc" { return one ? n.singular[i] : n.plural[i] }
        if one { return n.singular[i] }
        if [2, 3, 4].contains(count % 10) && ![12, 13, 14].contains(count % 100) {
            return c == "acc" && n.animate && count < 5 ? n.plural[1] : n.few
        }
        return n.plural[1]
    }

    static func say(_ count: RuValue, _ lemma: String?, _ c: String) throws -> String {
        switch count {
        case .text(let text):
            let parts = text.components(separatedBy: ",")
            let whole = parts[0], part = parts.count > 1 ? parts.dropFirst().joined(separator: ",") : ""
            return try decimal(whole, part, c)
        case .int(let n):
            var gender = "m", animate = false
            if let lemma { let noun = try noun(lemma); gender = noun.gender; animate = noun.animate }
            if gender == "p" { return try cardinal(n, c, "m", animate, plural: true) }
            return try cardinal(n, c, gender, animate)
        }
    }

    static func countCase(_ count: RuValue, _ lemma: String, _ word: String, _ preferred: [String]) throws -> String? {
        for c in preferred + cases where RuText.same(try nounForm(lemma, count, c), word) { return c }
        return nil
    }

    static func value(_ text: String) -> RuValue { RuText.contains(text, ",") ? .text(text) : .int(RuText.int(text)) }

    static func amount(_ value: RuValue, _ lemma: String?, _ c: String, scale: String? = nil) throws -> String {
        if let scale {
            let words = "\(try say(value, scale, c)) \(try nounForm(scale, value, c, stressed: true))"
            return words + (lemma != nil ? " \(try noun(lemma!, stressed: true).plural[1])" : "")
        }
        guard let lemma else { return try say(value, nil, c) }
        return "\(try say(value, lemma, c)) \(try nounForm(lemma, value, c, stressed: true))"
    }

    static func numberWords(_ value: String) throws -> String {
        let n = value.unicodeScalars.count
        if (n > 1 && value.unicodeScalars.first == "0") || n > 15 { return RuNumbers.digits(value) }
        return try cardinal(RuText.int(value))
    }

    // MARK: phone numbers

    private static let digitRun = RuRegex(#"\d+"#)
    private static let separated = #"[\s-]?\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}"#
    private static let phoneSeparated = RuRegex(#"(?<![\d+])(?:\+\d{1,3}|8)"# + separated + #"(?!\d)"#)
    private static let phoneSolid = RuRegex(#"(?<![\d+])(?:\+7|8)\d{10}(?!\d)"#)
    private static let phoneShort = RuRegex(#"(?<![\d.,:-])\d{3}-\d{2}-\d{2}(?![\d-])"#)

    /// +7 (999) 123-45-67 -> плюс семь девятьсот девяносто девять …
    static func phones(_ text: String) throws -> String {
        func sayPhone(_ m: PyMatch) throws -> String {
            var groups = digitRun.findall(m.g(0))
            if groups.count == 1 {   // 89991234567
                let whole = groups[0]
                groups = [whole.py(nil, -10), whole.py(-10, -7), whole.py(-7, -4), whole.py(-4, -2), whole.py(-2)]
            }
            var words = RuText.hasPrefix(m.g(0), "+") ? ["плюс"] : []
            for group in groups {
                let stripped = RuText.lstrip(group, "0")
                words += Array(repeating: "ноль", count: group.unicodeScalars.count - stripped.unicodeScalars.count)
                if !stripped.isEmpty { words.append(try cardinal(RuText.int(group))) }
            }
            return words.joined(separator: " ")
        }
        var t = try phoneSeparated.sub(text, sayPhone)
        t = try phoneSolid.sub(t, sayPhone)
        return try phoneShort.sub(t, sayPhone)
    }

    // MARK: groups and versions

    private static let thousandsSpaced = RuRegex(#"(?<![\d,.])\d{1,3}(?: \d{3})+(?![\d,]|\.\d)"#)
    private static let thousandsDotted = RuRegex(#"(?<![\d,.])\d{1,3}(?:\.\d{3}){2,}(?![\d,]|\.\d)"#)
    private static let version = RuRegex(#"(?<![\d.])\d+(?:\.\d+){2,}(?!\d|\.\d)"#)
    private static let decimalPoint = RuRegex(#"(?<![\d,.])(\d+)\.(\d+)(?!\d|\.\d)"#)

    /// Thousands separators out, decimal point -> comma, dotted versions spoken.
    static func groups(_ text: String) throws -> String {
        var t = thousandsSpaced.sub(text) { RuText.replace($0.g(0), " ", "") }
        t = thousandsDotted.sub(t) { RuText.replace($0.g(0), ".", "") }
        t = try version.sub(t) { m in
            try RuText.split(m.g(0), ".").map(numberWords).joined(separator: " точка ")
        }
        return decimalPoint.sub(t, template: "\\1,\\2")
    }

    // MARK: dates

    private static let year = #"(?P<y>\d{4})(?!\d)(?:\s*(?P<g>г\.|года\b))?"#
    private static let ending = #"(?:-(?P<s>го|е|ое|ого|му|ому|м|ом))?"#
    private static let monthNames = T.months.joined(separator: "|")
    private static let numericDate = RuRegex(#"(?<![\d.])(?P<d>\d{1,2})\.(?P<m>\d{1,2})\."# + year)
    private static let isoDate = RuRegex(#"(?<![\d-])(?P<y>\d{4})-(?P<m>\d{2})-(?P<d>\d{2})(?![\d-])(?P<g>)"#)
    private static let dateRangeStart = RuRegex(
        #"\b(?P<p>[сС]о?|[оО]т)\s+(?P<d>\d{1,2})(?=\s+(?:по|до)\s+\d{1,2}(?:-[а-я]+)?\s+"#
            + #"(?:\#(monthNames))\b)"#)
    private static let writtenDate = RuRegex(
        #"(?<![\d,.])(?P<d>\d{1,2})"# + ending + #"(?:\s?[-–—]\s?(?P<d2>\d{1,2})(?:-[а-я]+)?)?"#
            + #"\s+(?P<month>\#(monthNames))\b(?:\s+"# + year + ")?")
    private static let monthYear = RuRegex(#"(?P<month>\b\#(T.monthAny))\s+"# + year)

    static func dates(_ text: String) throws -> String {
        func dayCase(_ m: PyMatch, _ ending: String? = nil) -> String {
            let preposition = preposition(m.string, m.start())
            let before = lettersBefore.search(RuText.head(m.string, m.start()))
            if preposition.isEmpty, let before, T.today.contains(RuText.lower(before.g(1))) {
                return "nom"   // сегодня семнадцатое ноября
            }
            let options = preposition.isEmpty ? ["gen"] : casesFor(preposition, T.datePrepositions)
            let readings = (T.ordinalEndings[ending ?? ""] ?? []).filter { $0.1 == "m" || $0.1 == "n" }.map(\.0)
            return options.first { readings.contains($0) } ?? readings.first ?? options[0]
        }
        func yearWords(_ m: PyMatch) throws -> String {
            guard let y = m.group("y"), !y.isEmpty else { return "" }
            let dot = m.group("g") == "г." && sentenceEnd(m.string, m.end()) ? "." : ""
            return " \(try ordinal(RuText.int(y), "gen")) года\(dot)"
        }
        func numeric(_ m: PyMatch) throws -> String {
            let day = RuText.int(m.g("d")), month = RuText.int(m.g("m"))
            guard (1...31).contains(day), (1...12).contains(month) else { return m.g(0) }
            return "\(try ordinal(day, dayCase(m), "n")) \(T.months[month - 1])\(try yearWords(m))"
        }
        func written(_ m: PyMatch) throws -> String {
            let c = dayCase(m, m.group("s"))
            let days = try [m.group("d"), m.group("d2")].compactMap { $0 }.filter { !$0.isEmpty }
                .map { try ordinal(RuText.int($0), c, "n") }.joined(separator: " — ")
            return "\(days) \(m.g("month"))\(try yearWords(m))"
        }
        var t = try numericDate.sub(text, numeric)
        t = try isoDate.sub(t, numeric)   // ISO
        t = try dateRangeStart.sub(t) { m in   // с 1 по 5 мая -> с первого
            let d = RuText.int(m.g("d"))
            return (1...31).contains(d) ? "\(m.g("p")) \(try ordinal(d, "gen", "n"))" : m.g(0)
        }
        t = try writtenDate.sub(t, written)
        return try monthYear.sub(t) { m in m.g("month") + (try yearWords(m)) }
    }

    // MARK: times

    private static let clock = RuRegex(#"(?<![\d:.,])(?P<h>\d{1,2}):(?P<m>\d{2})(?::(?P<s>\d{2}))?(?![\d:])"#)

    /// 14:30, в 9:05, с 9:00 до 18:00.
    static func times(_ text: String) throws -> String {
        try clock.sub(text) { m in
            let hour = RuText.int(m.g("h")), minute = m.g("m"), second = m.group("s")
            if hour > 24 || RuText.int(minute) > 59 || (second.map { !$0.isEmpty && RuText.int($0) > 59 } ?? false) {
                return m.g(0)
            }
            let c = casesFor(preposition(m.string, m.start()))[0]
            if minute == "00" && (second ?? "").isEmpty {
                return "\(try cardinal(hour, c)) \(try nounForm("час", .int(hour), c, stressed: true))"
            }
            var words = [try cardinal(hour, c)]
            for part in [minute, second ?? ""] where !part.isEmpty {   // в 21:01 -> в двадцать один ноль одна
                let minutes = try cardinal(RuText.int(part), c == "acc" ? "nom" : c, "f")
                if part.unicodeScalars.first == "0" { words.append("ноль") }
                words.append(minutes)
            }
            return words.joined(separator: " ")
        }
    }

    // MARK: all passes

    private static let fractionGlyph = RuRegex(#"(?<=\d)(?=[½¼¾⅓⅔])"#)
    private static let latinDigit = RuRegex(#"(?<=[A-Za-z])(?=\d)|(?<=\d)(?=[A-Za-z])"#)
    private static let hyphenDigit = RuRegex(#"(?<=[\#(T.letter)A-Za-z])-(?=\d)|(?<=\d)-(?=[A-Za-z])"#)
    private static let blanks = RuRegex(#"[ \t]+"#)

    /// Every normalisation pass, in Python's order. Throws `unreadable` where Python raises (numbers ≥ 10^15).
    static func rules(_ text: String) throws -> String {
        var t = RuClean.unify(fractionGlyph.sub(text, template: " и "))
        t = homoglyphs(t)
        t = latinDigit.sub(t, template: " ")   // MP3, 4K
        t = hyphenDigit.sub(t, template: " ")   // Ту-154, COVID-19
        t = blanks.sub(t, template: " ")
        t = try phones(t)
        t = try dates(t)
        t = try times(t)
        t = try groups(t)
        t = try years(t)
        t = try romans(t)
        t = abbreviations(t)
        t = places(t)
        t = signs(t)
        t = try fractions(t)
        t = powers(t)
        t = try quantities(t)
        t = standalone(t)
        t = acronyms(t)
        t = latin(t)
        t = symbols(t)
        return RuClean.tidy(t)
    }
}
