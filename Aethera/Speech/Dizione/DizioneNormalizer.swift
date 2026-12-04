// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (Normalizer: tables, tokens, words).
import Foundation

/// A word to say: letters and apostrophes in lower case, or letters to name, or a pronunciation given inline.
struct NWord: Equatable {
    var text: String
    var attach = false
    var raw = ""
    var spell = false
    var phones: Phones?
}

enum NToken: Equatable {
    case word(NWord)
    case punct(String)

    var word: NWord? { if case .word(let w) = self { return w } else { return nil } }
    var mark: String? { if case .punct(let m) = self { return m } else { return nil } }
}

/// Text → the words to say and the punctuation marks between them. Numbers, money, dates, times, units,
/// abbreviations, codes, addresses and chat spellings become words by rule; emoji and emoticons are dropped.
/// Not thread-safe (it keeps the inline pronunciations and the date order of the text being read).
final class DizioneNormalizer: @unchecked Sendable {
    struct Tables {
        let abbreviations: String, units: String, chat: String, endings: String
    }

    let isWord: (String) -> Bool
    var abbreviations: [String: (String, String)] = [:]
    var units: [String: (String, String)] = [:]
    var exactUnits: [String: (String, String)] = [:]
    var chat: [String: String] = [:]
    var replies: Set<String> = []
    var endings: [String: String] = [:]
    let unitNames: String
    let unit: PyRegex
    let unitAfter: PyRegex       // `\s?(?:units)(?![A-Za-z])`, case-insensitive (_grouped)
    let dotTimesAfter: PyRegex   // `\s?(?:%|percent|million|billion|units)(?![A-Za-z])` (_dot_times)
    var inline: [(String, Phones)] = []
    var dayFirst = false
    var dated = false

    init(tables: Tables, isWord: @escaping (String) -> Bool) throws {
        self.isWord = isWord
        for (_, c) in DizioneTables.rows(tables.abbreviations) {
            guard c.count >= 3 else { throw DizioneError.badData("abbreviations.txt: \(c)") }
            abbreviations[c[0]] = (c[1], c[2])
        }
        for (_, c) in DizioneTables.rows(tables.units) {
            guard c.count >= 3 else { throw DizioneError.badData("units.txt: \(c)") }
            if c.count > 3 && c[3] == "exact" {
                exactUnits[c[0]] = (c[1], c[2])
            } else {
                units[c[0].lowercased()] = (c[1], c[2])
            }
        }
        for (number, c) in DizioneTables.rows(tables.chat) {
            if c.count > 2 && Array(c[2...]) != ["alone"] { throw DizioneError.badData("chat.txt line \(number)") }
            chat[c[0]] = c.count > 1 ? c[1] : "-"
            if c.count > 2 { replies.insert(c[0]) }
        }
        endings = DizioneTables.mapping(tables.endings)
        let names = Set((Array(units.keys) + Array(exactUnits.keys)).map(PyRegex.escape)).sorted { a, b in
            a.pyLen != b.pyLen ? a.pyLen > b.pyLen : Py.codePointLess(a, b)
        }
        unitNames = names.joined(separator: "|")
        unit = try PyRegex(#"(?<![\w.])(\d[\d,]*(?:\.\d+)?)(?:[-–](\d[\d,]*(?:\.\d+)?))?\s?("# + unitNames
                           + #")(?![A-Za-z])(\.(?=\s+(?-i:[a-z])))?"#, ignoreCase: true)
        unitAfter = try PyRegex(#"\s?(?:"# + unitNames + #")(?![A-Za-z])"#, ignoreCase: true)
        dotTimesAfter = try PyRegex(#"\s?(?:%|percent|million|billion|"# + unitNames + #")(?![A-Za-z])"#, ignoreCase: true)
    }

    // MARK: words

    /// Spellings a word stretched for emphasis may stand for ("sooo" → "so", "goood" → "good").
    static func unstretched(_ word: String) -> [String] {
        guard DZP.tripled.search(word) != nil else { return [] }
        let length = word.u16
        func cut(_ doubleInside: Bool, _ doubleFinal: Bool) -> String {
            DZP.stretched.sub(word) { m in
                let final = m.end() == length
                let twice = final ? doubleFinal : doubleInside
                return twice ? m.g(1) + m.g(1) : m.g(1)
            }
        }
        let liked = DZP.stretchedDoubling.search(word) != nil || Set(word) == ["m"]
            || DZP.stretchedEnd.sub(word, template: "\\1") == "to"
        var out: [String] = []
        for candidate in [cut(true, liked), cut(true, !liked), cut(false, liked), cut(false, !liked)] where !out.contains(candidate) {
            out.append(candidate)
        }
        return out
    }

    /// Tokens for one row of the chat table: words, letters to name, or nothing.
    static func chatWords(_ chat: String, _ raw: String) -> [NWord] {
        if chat == "-" { return [] }
        return DizioneTables.splitWords(chat).map { part in
            part.hasPrefix("*") ? NWord(text: part.py(1).lowercased(), raw: raw, spell: true)
                : NWord(text: part.lowercased(), raw: part)
        }
    }

    /// True when the word at `place` is a clause by itself and can be a reply ("k", "k, thanks").
    static func reply(_ out: [NToken], _ place: Int) -> Bool {
        var marks: [String] = []
        for step in [-1, 1] {
            var index = place + step
            while index >= 0 && index < out.count, let m = out[index].mark, "\"'()".contains(m) { index += step }
            if !(index >= 0 && index < out.count) {
                marks.append("")
            } else if out[index].word != nil {
                return false
            } else {
                let mark = out[index].mark!
                marks.append(mark)
                let b = index + step
                if mark == ",", b >= 0, b < out.count, let beyond = out[b].word, beyond.text.pyLen == 1, beyond.text != "i" {
                    return false
                }
            }
        }
        return marks != [",", ","]
    }

    /// Tokens for one run of letters and apostrophes as written.
    func wordTokens(_ raw: String, allCaps: Bool, previous: String, following: Bool = true, fresh: Bool = false) -> [NWord] {
        let lower = raw.lowercased()
        if let c = chat[lower], raw.pyLen > 1 || Py.isLower(raw), !replies.contains(lower) {
            return Self.chatWords(c, raw)
        }
        if let number = DZ.roman[raw], let f = previous.unicodeScalars.first, Py.isUpper(String(f)) {
            let words = DZ.cardinalAfter.contains(previous.lowercased()) ? DZ.cardinal(number) : "the " + DZ.ordinal(number)
            return words.split(separator: " ").map { NWord(text: String($0), raw: raw) }
        }
        let letters = raw.pyReplace("'", "")
        let possessive = lower.hasSuffix("'s")
        let stem = possessive ? raw.py(0, -2) : raw
        if stem.pyLen == 1 && Py.isAlpha(stem) {
            let label = stem == "A" && !previous.isEmpty
                && (!following || (!fresh && DZ.labelled.contains(previous.lowercased())))
            if ["a", "A", "I", "i"].contains(stem) && !possessive && !label { return [NWord(text: stem.lowercased(), raw: raw)] }
            return [NWord(text: lower, raw: raw, spell: true)]
        }
        if stem.pyLen > 2, "SsZz".contains(stem.pyAt(0)), Set(lower.unicodeScalars).count == 1, allCaps || !Py.isUpper(stem) {
            return [NWord(text: lower, raw: raw, phones: [Ph(lower.pyAt(0))])]
        }
        if Py.isUpper(stem) && Py.isAlpha(stem) && (2...5).contains(stem.pyLen) && (!allCaps || !isWord(stem.lowercased())) {
            if DZ.initialisms.contains(stem) || !isWord(stem.lowercased()) { return [NWord(text: lower, raw: raw, spell: true)] }
        }
        if !Py.isAlpha(letters) { return [] }
        let capitals = DZP.namedCapitals.fullmatch(raw) != nil
        if capitals || !isWord(lower) {
            for candidate in capitals ? [] : Self.unstretched(lower) where isWord(candidate) {
                return [NWord(text: candidate, raw: raw)]
            }
            let parts = DZP.wordParts.findall(raw)
            if parts.count > 1 && parts.joined() == raw {
                var out: [NWord] = []
                for part in parts {
                    let named = capitals && Py.isUpper(part) ? DZ.initialisms.contains(part) : false
                    let spelled = part.pyLen == 1 || named || (Py.isUpper(part) && !isWord(part.lowercased()))
                    if capitals, let last = out.last, last.spell, spelled || part == "'s" {
                        out[out.count - 1].text = last.text + part.lowercased()
                        out[out.count - 1].raw = last.raw + part
                    } else {
                        out.append(NWord(text: part.lowercased(), attach: !out.isEmpty, raw: part, spell: spelled))
                    }
                }
                return out
            }
        }
        return [NWord(text: lower, raw: raw)]
    }

    func tokens(_ input: String) -> [NToken] {
        let text = rewrite(input)
        let runs = DZP.letterRuns.findall(text)
        let allCaps = runs.count >= 3 && Double(runs.filter { Py.isUpper($0) }.count) >= 0.6 * Double(runs.count)
        var out: [NToken] = []
        var attach = false
        var previous = ""
        var fresh = true
        var short: [Int] = []
        var replyPlaces: [Int] = []
        let length = text.u16
        for m in DZP.token.finditer(text) {
            let before = m.start() > 0 ? text.uAt(m.start() - 1) : " "
            let after = text.u(m.end())
            if m.group(5) != nil {
                attach = out.last?.word != nil && !Py.isSpace(before) && m.end() < length && Py.isAlnum(text.uAt(m.end()))
                continue
            }
            var new: [NWord] = []
            if let spelled = m.group(1) {
                new = [NWord(text: spelled.pyReplace(" ", "").lowercased(), raw: spelled, spell: true)]
            } else if let inlineMark = m.group(2) {
                let index = Int(inlineMark.unicodeScalars.first!.value) - DZ.inlineBase
                if index >= 0 && index < inline.count {
                    let (written, phones) = inline[index]
                    new = [NWord(text: written.lowercased(), raw: written, phones: phones)]
                }
            } else if var word = m.group(3) {
                if word.hasPrefix("'") && !DZ.leadingApostrophe.contains(word.lowercased()) {
                    out.append(.punct("'"))
                    word = word.py(1)
                } else if word.hasPrefix("'") && !isWord(word.lowercased()) {
                    word = word.py(1)
                }
                new = wordTokens(word, allCaps: allCaps, previous: previous, following: DZP.letterFollows.match(after) != nil,
                                 fresh: fresh)
                previous = word
                if ["Ss", "ss", "Zz", "zz"].contains(word) && new.count == 1 && (Py.isSpace(before) || "\"'(".contains(before))
                    && DZP.hissEnd.match(after) != nil {
                    short.append(out.count)
                }
                if replies.contains(word.lowercased()) && (word.pyLen > 1 || Py.isLower(word)) && new.count == 1
                    && (Py.isSpace(before) || "\"'".contains(before)) && DZP.replyEnd.match(after) != nil {
                    replyPlaces.append(out.count)
                }
            } else if let number = m.group(4) {
                new = DZ.numberWords(number).split(separator: " ").map { NWord(text: String($0), raw: number) }
            } else if let other = m.group(6), DizioneSymbols.punctuationSet.contains(other) {
                if !(other == "'" && Py.isAlnum(before) && m.end() < length && Py.isAlnum(text.uAt(m.end()))) {
                    out.append(.punct(other))
                }
                if ".!?;…".contains(other) { fresh = true }
                attach = false
                continue
            }
            if !new.isEmpty && attach { new[0].attach = true }
            out += new.map(NToken.word)
            attach = false
            fresh = fresh && new.isEmpty
        }
        for place in short {
            var first = place, last = place + 1
            func soft(_ t: NToken) -> Bool { t.word != nil || "\"'()".contains(t.mark ?? "x") }
            while first > 0 && soft(out[first - 1]) { first -= 1 }
            while last < out.count && soft(out[last]) { last += 1 }
            let words = out[first..<last].compactMap(\.word)
            if words.allSatisfy({ DZ.sounds.contains($0.text) || ($0.phones != nil && Set($0.text).count == 1) }),
               var w = out[place].word {
                w.phones = [Ph(w.text.pyAt(0))]
                out[place] = .word(w)
            }
        }
        for place in replyPlaces.reversed() where Self.reply(out, place) {
            let raw = out[place].word!.raw
            out.replaceSubrange(place...place, with: Self.chatWords(chat[raw.lowercased()]!, raw).map(NToken.word))
        }
        return out
    }
}
