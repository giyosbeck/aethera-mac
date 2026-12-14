// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/normalize.py (numbers with units, currencies,
// scales, ordinal endings and agreeing nouns).
import Foundation

extension RuNormalize {
    static func countingCase(_ preposition: String, _ value: RuValue) -> String {
        if preposition == "по" {   // по одному рублю (dat) vs по пять рублей (acc)
            if case .int(let n) = value, n % 10 == 1 && n % 100 != 11 { return "dat" }
            return "acc"
        }
        return casesFor(preposition)[0]
    }

    static func ordinalAgreeing(_ n: Int, _ lemma: String, _ word: String, _ wanted: [String]) throws -> (String, String?) {
        let plain = try noun(lemma), stressed = try noun(lemma, stressed: true)
        for (stressedForms, forms, isPlural) in [(stressed.singular, plain.singular, plain.gender == "p"),
                                                 (stressed.plural, plain.plural, true)] {
            for c in wanted + cases where forms[RuNumbers.index(c)] == word {
                return (try ordinal(n, c, isPlural ? "m" : plain.gender, isPlural, plain.animate),
                        stressedForms[RuNumbers.index(c)])
            }
        }
        return (try ordinal(n, wanted[0]), nil)
    }

    static func cardinalEnding(_ n: Int, _ ending: String, _ preposition: String, _ word: String) -> Bool {
        switch ending {
        case "х": return [2, 3, 4].contains(n % 10) && ![12, 13, 14].contains(n % 100)
        case "м": return preposition == "к" || preposition == "ко"
        case "ю": return ["с", "со", "между", "над", "перед"].contains(preposition)
            || RuText.hasSuffix(word, anyOf: ["ами", "ями", "ьми"])
        default: return true
        }
    }

    /// A number with a written ending: 5-летний, 2-хкомнатная, 3-й, 90-е, к 5-м.
    static func suffixed(_ n: Int, _ ending: String, _ lemma: String?, _ word: String,
                         _ preposition: String) throws -> (String, String?) {
        let wanted = casesFor(preposition)
        if T.ordinalEndings[ending] == nil && !T.cardinalEndings.contains(ending) {
            let prefix = 0 < n && n < 1000 ? try RuNumbers.compoundPrefix(n) : try RuNumbers.cardinal(n, "gen") + " "
            let e = Array(ending.unicodeScalars)
            let overlap = (0...e.count).last { RuText.hasSuffix(prefix, RuText.string(e[0..<$0])) } ?? 0
            return (prefix + RuText.string(e[overlap...]), nil)
        }
        var gender = "m", animate = false
        if let lemma { let n = try noun(lemma); gender = n.gender; animate = n.animate }
        if gender == "p" { gender = "m" }
        if T.cardinalEndings.contains(ending) && cardinalEnding(n, ending, preposition, word) {
            var nounCases: [String] = []
            if let lemma { nounCases = try cases.filter { try nounForm(lemma, .int(n), $0) == word } }
            for c in nounCases + wanted + ["gen", "dat", "prep", "ins"] where c != "nom" && c != "acc" {
                if RuText.hasSuffix(try RuNumbers.cardinal(n, c, gender), ending) {
                    let stressed = lemma != nil && nounCases.contains(c)
                        ? try nounForm(lemma!, .int(n), c, stressed: true) : nil
                    return (try cardinal(n, c, gender, animate), stressed)
                }
            }
        }
        guard let readings = T.ordinalEndings[ending], !readings.isEmpty else { return (try cardinal(n), nil) }
        if let lemma {
            let plain = try noun(lemma), stressed = try noun(lemma, stressed: true)
            for (c, reading) in readings {
                for (stressedForms, isPlural, forms) in [(stressed.singular, false, plain.singular),
                                                         (stressed.plural, true, plain.plural)] {
                    let own = isPlural ? "pl" : plain.gender
                    let fits = RuText.rstrip(reading, "*") == own || (reading == "m" && own == "n" && c != "nom" && c != "acc")
                    if fits && forms[RuNumbers.index(c)] == word && (plain.animate || !RuText.hasSuffix(reading, "*")) {
                        return (try ordinal(n, c, isPlural ? "m" : plain.gender, isPlural, plain.animate),
                                stressedForms[RuNumbers.index(c)])
                    }
                }
            }
        }
        var filtered = readings.filter { !RuText.hasSuffix($0.1, "*") }
        if ["е", "ое", "ье"].contains(ending) && lemma == nil && n % 10 == 0 && n >= 20 {
            filtered = filtered.filter { $0.1 == "pl" }   // 90-е, 2000-е
        }
        var chosen: (String, String)?
        for c in wanted { if let r = filtered.first(where: { $0.0 == c }) { chosen = r; break } }
        guard let (c, reading) = chosen ?? filtered.first else {
            throw RussianFrontendError.unreadable("no reading for -\(ending)")   // Python: IndexError
        }
        return (try ordinal(n, c, reading == "pl" ? "m" : reading, reading == "pl"), nil)
    }

    static func unknownNoun(_ word: String, _ count: RuValue, _ wanted: [String]) -> (String?, String) {
        guard word.unicodeScalars.count >= 4, case .int(let count) = count else { return (nil, "m") }
        if count % 10 == 1 && count % 100 != 11 {
            if wanted.contains("ins") {
                for (ending, gender) in T.singularInstrumental where RuText.hasSuffix(word, ending) { return ("ins", gender) }
            }
            return (nil, RuText.hasSuffix(word, "о") ? "n" : "m")
        }
        for (ending, c) in T.obliquePlural where RuText.hasSuffix(word, ending) { return (c, "m") }
        if [2, 3, 4].contains(count % 10) && ![12, 13, 14].contains(count % 100) {
            if RuText.hasSuffix(word, anyOf: ["ов", "ев", "ёв"]) { return ("gen", "m") }
            if RuText.hasSuffix(word, anyOf: ["ы", "и"]) { return (nil, "f") }
        }
        return (nil, "m")
    }

    private static let digitAhead = RuRegex(#"\s*\d"#)

    static func bareNumber(_ text: String, _ value: String, _ values: [RuValue], _ preposition: String,
                           _ end: Int) throws -> (String, String?) {
        let word = nextWord(text, end)
        let lemma = T.forms[word]
        let last = values[values.count - 1]
        let wanted = casesFor(preposition)
        let lone = values.count == 1 && Py.isDigit(value)
        guard let lemma else {
            if (preposition == "в" || preposition == "во") && lone, let year = last.intValue, (1800...2099).contains(year),
               digitAhead.match(RuText.tail(text, end)) == nil {
                return (try ordinal(year, "prep"), nil)   // в 1999 (году)
            }
            let length = value.unicodeScalars.count
            if lone && (length > 15 || (length > 1 && value.unicodeScalars.first == "0")) {
                return (RuNumbers.digits(value), nil)
            }
            let (c, gender) = unknownNoun(word, last, wanted)
            let said = try values.map { v -> String in
                if let c, let n = v.intValue { return try cardinal(n, c, gender) }
                if gender == "m" || v.intValue == nil { return try say(v, nil, countingCase(preposition, v)) }
                return try cardinal(v.intValue!, countingCase(preposition, v), gender)
            }
            return (said.joined(separator: " — "), nil)
        }
        if (lemma == "век" || lemma == "число"), last.intValue != nil {
            let said = try values.compactMap(\.intValue).map { try ordinalAgreeing($0, lemma, word, wanted) }
            return (said.map(\.0).joined(separator: " — "), said[said.count - 1].1)
        }
        guard let c = try countCase(last, lemma, word, [countingCase(preposition, last)] + wanted) else {
            if let n = last.intValue, values.count == 1 { return try ordinalAgreeing(n, lemma, word, wanted) }   // на 5 этаже
            return (try values.map { try say($0, lemma, wanted[0]) }.joined(separator: " — "), nil)
        }
        return (try values.map { try say($0, lemma, c) }.joined(separator: " — "),
                try nounForm(lemma, last, c, stressed: true))
    }

    static func withNoun(_ text: String, _ end: Int, _ said: String, _ noun: String?) -> (String, Int) {
        guard let noun, !noun.isEmpty, let m = next.match(text, at: end) else { return (said, end) }
        return (said + text.u(end, m.start(1)) + restress(m.g(1), noun), m.end())
    }

    private static let quantityRe: RuRegex = {
        let units = T.unitList.map(\.0).filter { !T.bare.contains($0) }.enumerated()
            .sorted { a, b in
                let la = a.element.unicodeScalars.count, lb = b.element.unicodeScalars.count
                return la != lb ? la > lb : a.offset < b.offset
            }
            .map { PyRegex.escape($0.element) }.joined(separator: "|")
        let n = T.numberPattern
        return RuRegex(
            #"(?<![\d,])(?P<n>\#(n))(?:\s?[-–—]\s?(?P<n2>\#(n)))?(?:-(?P<suf>[а-яё]+))?"#
                + #"(?:\s?(?P<scale>\#(T.scales.map(\.0).joined(separator: "|")))\.?(?![\#(T.letter)]))?"#
                + #"(?:\s?(?P<unit>\#(units))(?P<dot>\.)?(?![\#(T.letter)A-Za-z])"#
                + #"|\s(?P<bare>\#(T.bare.sorted().joined(separator: "|")))(?=\s*(?:[\#(T.punctuationClass)]|$)))?"#)
    }()
    private static let fromAhead = RuRegex(#"\s+от\b"#)
    private static let casesAhead = RuRegex(#"\s+случа"#)

    static func quantity(_ m: PyMatch) throws -> (String, Int) {
        let src = m.string, end = m.end()
        let unit = m.group("unit") ?? m.group("bare")
        let scale = m.group("scale").flatMap { T.scaleTable[$0] }
        let ending = m.group("suf") ?? ""
        let values = [value(m.g("n"))] + (m.group("n2").map { [value($0)] } ?? [])
        let prep = preposition(src, m.start())
        if !ending.isEmpty && unit == nil && scale == nil {
            if values.contains(where: { $0.intValue == nil }) { return (m.g(0), end) }
            let word = nextWord(src, end)
            let said = try values.compactMap(\.intValue).map { try suffixed($0, ending, T.forms[word], word, prep) }
            return withNoun(src, end, said.map(\.0).joined(separator: " — "), said[said.count - 1].1)
        }
        if unit == nil && scale == nil {
            let (said, noun) = try bareNumber(src, m.g("n"), values, prep, end)
            return withNoun(src, end, said, noun)
        }
        let lemma = unit.map { T.units[$0]!.lemma }
        let tail = unit.map { T.units[$0]!.tail } ?? ""
        var c = scale == nil ? countingCase(prep, values[values.count - 1]) : casesFor(prep)[0]
        if prep == "в" || prep == "во",
           ((lemma == "километр" || lemma == "метр") && fromAhead.match(RuText.tail(src, end)) != nil)
            || (lemma == "процент" && casesAhead.match(RuText.tail(src, end)) != nil) {
            c = "prep"   // в 5 км от города, в 15% случаев
        }
        let dot = m.group("dot") != nil && (!T.dotted.contains(unit ?? "") || sentenceEnd(src, end)) ? "." : ""
        if let lemma, let cents = T.cents[lemma], scale == nil, values.count == 1, case .text(let text) = values[0] {
            let parts = RuText.split(text, ",")
            if parts[1].unicodeScalars.count == 2 {   // 12,50 руб.
                let whole = RuText.int(parts[0]), part = RuText.int(parts[1])
                let words = try amount(.int(part), cents, c)
                let main = try amount(.int(whole), lemma, c) + (tail.isEmpty ? "" : " \(tail)")
                return ((whole != 0 ? "\(main) \(words)" : words) + dot, end)
            }
        }
        var words = try values.dropLast().map { v in
            try say(v, scale ?? lemma, c) + (scale != nil ? " \(try nounForm(scale!, v, c, stressed: true))" : "")
        }
        words.append(try amount(values[values.count - 1], lemma, c, scale: scale))
        return (words.joined(separator: " — ") + (tail.isEmpty ? "" : " \(tail)") + dot, end)
    }

    /// Numbers with units, currencies, scales, ordinal endings and agreeing nouns. A replacement may take the
    /// next word too (на 5 этаже -> на пятом этаже), so the text is put together by hand, as in Python.
    static func quantities(_ text: String) throws -> String {
        var out = ""
        var done = 0
        for m in quantityRe.finditer(text) {
            let (said, end) = try quantity(m)
            out += text.u(done, m.start()) + said
            done = end
        }
        return out + text.u(done)
    }
}
