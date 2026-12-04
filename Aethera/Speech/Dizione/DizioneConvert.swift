// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/convert.py.
import Foundation

/// One word: CMUdict pronunciation → phones of the inventory (flaps, glottal stop before syllabic n, r-coloured
/// vowels, syllabic l, reduced vowels chosen from the spelling via the alignment). Citation form; neighbours are
/// handled in DizioneSentence.
enum DizioneConvert {
    static let arpaVowels: Set<String> = Set("AA AE AH AO AW AY EH ER EY IH IY OW OY UH UW".split(separator: " ").map(String.init))
    static let consonants: [String: String] = [
        "B": "b", "CH": "tʃ", "D": "d", "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l",
        "M": "m", "N": "n", "NG": "ŋ", "P": "p", "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v",
        "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ"]
    static let fullVowels: [String: String] = [
        "AA": "ɑː", "AE": "æ", "AH": "ʌ", "AO": "ɔː", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER": "ɜː", "EY": "eɪ",
        "IH": "ɪ", "IY": "iː", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "uː"]
    static let arpabet: Set<String> = Set(consonants.keys).union(arpaVowels.flatMap { v in ["0", "1", "2"].map { v + $0 } })
    static let sibilants: Set<String> = ["S", "Z", "SH", "ZH", "CH", "JH"]
    static let vowelLetters = Set("aeiouy".unicodeScalars)
    static let forceSpellings = ["forc", "ford", "sword", "worn", "torn", "sworn", "borne", "shorn", "pork", "divorc"]
    static let prefixes: Set<String> = ["dis", "mis", "un", "in", "re", "non", "over", "pre"]
    static let weakPrefixes = ["be", "de", "re", "pre"]
    static let ireEndings: Set<String> = ["ing", "ings", "ingly", "able", "y", "er", "ers", "est"]
    static let vowelSet = DizioneSymbols.vowelSet

    static func isArpabet(_ symbols: [String]) -> Bool { !symbols.isEmpty && symbols.allSatisfy(arpabet.contains) }

    static func vowelLetterRun(_ run: String) -> String {
        String(String.UnicodeScalarView(run.unicodeScalars.filter(vowelLetters.contains)))
    }

    /// `"h ə l ˈoʊ"` → phones; throws on a symbol outside the inventory.
    static func fromText(_ text: String) throws -> Phones {
        var out: Phones = []
        for unit in text.split(whereSeparator: { $0.unicodeScalars.allSatisfy(Py.isSpaceChar) }) {
            let scalars = Array(unit.unicodeScalars)
            let stress = scalars[0] == "ˈ" ? 1 : scalars[0] == "ˌ" ? 2 : 0
            let phone = stress > 0 ? String(String.UnicodeScalarView(scalars.dropFirst())) : String(unit)
            guard DizioneSymbols.phoneSet.contains(phone) else { throw DizioneError.badData("\(phone) is not a phone") }
            if stress > 0, !vowelSet.contains(phone) { throw DizioneError.badData("stress mark on \(phone)") }
            out.append(Ph(phone, stress))
        }
        return out
    }

    /// The aligned pronunciation of one word and the questions the rules ask of it.
    struct Word {
        let word: String
        let bases: [String]
        let stress: [Int?]
        let aligned: Bool
        let runs: [String]
        let starts: [Int]
        var count: Int { bases.count }

        init(_ word: String, _ arpabet: [String], _ runs: [String]?) throws {
            self.word = word
            bases = arpabet.map(DizioneAligner.base)
            stress = arpabet.map { s in s.last.flatMap { "012".contains($0) ? Int(String($0)) : nil } }
            for (symbol, name) in zip(arpabet, bases) where consonants[name] == nil && !arpaVowels.contains(name) {
                throw DizioneError.badData("\(symbol) is not an ARPABET symbol")
            }
            aligned = runs != nil
            self.runs = runs ?? [String](repeating: "", count: arpabet.count)
            var position = 0, starts: [Int] = []
            for run in self.runs {
                starts.append(position)
                position += run.pyLen
            }
            self.starts = starts
        }

        func base(_ i: Int) -> String? { i >= 0 && i < count ? bases[i] : nil }
        func vowel(_ i: Int) -> Bool { i >= 0 && i < count && arpaVowels.contains(bases[i]) }
        func unstressed(_ i: Int) -> Bool { vowel(i) && (stress[i] ?? 0) == 0 }
        func letters(_ i: Int) -> String { vowelLetterRun(runs[i]) }
        func before(_ i: Int) -> String { aligned ? word.py(0, starts[i]) : "" }
        func after(_ i: Int) -> String { aligned ? word.py(starts[i] + runs[i].pyLen) : "" }
        func endsWith(_ i: Int, _ symbols: String...) -> Bool { Array(bases.dropFirst(i + 1)) == symbols }
        func firstVowel(_ i: Int) -> Bool { !bases.prefix(i).contains(where: arpaVowels.contains) }
        func nextVowelStress(_ i: Int) -> Int? {
            for j in (i + 1)..<Swift.max(i + 1, count) where arpaVowels.contains(bases[j]) { return stress[j] }
            return nil
        }
        func weakPrefix(_ i: Int) -> Bool {
            aligned && firstVowel(i) && letters(i) == "e" && weakPrefixes.contains(where: word.hasPrefix)
                && ["b", "d", "r", "pr"].contains(before(i))
        }
    }

    static func northOrForce(_ w: Word, _ i: Int, _ beforeVowel: Bool) -> String {
        guard w.aligned else { return "ɔː" }
        let spelled = w.letters(i)
        if ["oa", "oo", "ou"].contains(spelled) { return "oː" }
        if spelled != "o" { return "ɔː" }
        let run = w.runs[i]
        let found = run.range(of: "o").map { run.unicodeScalars.distance(from: run.unicodeScalars.startIndex, to: $0.lowerBound) } ?? -1
        let tail = run.py(found + 1) + w.after(i)
        let rest = tail.py(1)
        if !beforeVowel {
            if rest.hasPrefix("e") { return "oː" }
            if w.before(i).hasSuffix("p") && rest.hasPrefix("t") { return "oː" }
            return forceSpellings.contains(where: { w.word.contains($0) }) ? "oː" : "ɔː"
        }
        if rest.hasPrefix("r") { return "ɔː" }
        if ["y", "ies", "ied", "a", "as", "ah", "er", "ers"].contains(rest)
            || ["ia", "io", "iu", "ing", "age"].contains(where: rest.hasPrefix) { return "oː" }
        return "ɔː"
    }

    static func weakI(_ w: Word, _ i: Int) -> String {
        let nxt = w.base(i + 1), nxt2 = w.base(i + 2)
        if nxt == "F" && nxt2 == "AH" && w.base(i + 3) == "L" { return "i" }
        if (nxt == "T" && nxt2 == "IY") || (nxt == "B" && (nxt2 == "AH" || nxt2 == "L")) || (nxt == "F" && nxt2 == "AY") {
            return "ᵻ"
        }
        if nxt == "T" && w.endsWith(i, "T") && ["R", "ER"].contains(w.base(i - 1)) && w.word.hasSuffix("ite") { return "ᵻ" }
        return "ɪ"
    }

    static func weakE(_ w: Word, _ i: Int) -> String {
        let nxt = w.base(i + 1), prev = w.base(i - 1)
        if nxt == "T" && (w.endsWith(i, "T") || w.endsWith(i, "T", "S")) { return prev == "L" ? "ə" : prev == "R" ? "ᵻ" : "ɪ" }
        if nxt == "S" && (w.endsWith(i, "S", "T") || w.endsWith(i, "S", "T", "L", "IY")) { return "ɪ" }
        if nxt == "JH" { return "ɪ" }
        if nxt == "K" && w.base(i + 2) == "T" { return "ɛ" }
        if nxt == "D" && w.endsWith(i, "D") { return "ɪ" }
        return "ə"
    }

    static func inflection(_ w: Word, _ i: Int) -> Bool {
        if i + 1 >= w.count || (w.aligned && !(w.runs[i] + w.runs[i + 1]).contains("e")) { return false }
        let nxt = w.base(i + 1), prev = w.base(i - 1)
        if nxt == "D" && (prev == "T" || prev == "D") && (w.endsWith(i, "D") || w.endsWith(i, "D", "L", "IY")) { return true }
        return nxt == "Z" && prev.map(sibilants.contains) == true && w.endsWith(i, "Z")
    }

    static func firstSyllable(_ w: Word, _ i: Int) -> String? {
        guard w.aligned, w.firstVowel(i), let next = w.nextVowelStress(i), next != 0 else { return nil }
        let word = w.word
        if i == 0 && word.hasPrefix("e") {
            if word.hasPrefix("ex") { return "ɛ" }
            let c1 = word.py(1, 2), c2 = word.py(2, 3)
            if ["n", "m", "s"].contains(c1) && !c2.isEmpty && !vowelLetters.contains(c2.unicodeScalars.first!) && c2 != c1 {
                return "ɛ"
            }
            return "ɪ"
        }
        if w.weakPrefix(i) {
            if word.hasPrefix("pre") || (word.hasPrefix("be") && ["c", "g"].contains(word.py(2, 3))) { return "ɪ" }
            return "ᵻ"
        }
        if w.letters(i) == "i" && word.hasPrefix("di") && word.pyLen > 3 {
            let c2 = word.pyAt(2), c3 = word.pyAt(3)
            if !vowelLetters.contains(c2.unicodeScalars.first!) && c2 != "s" && vowelLetters.contains(c3.unicodeScalars.first!) {
                return "ᵻ"
            }
        }
        return nil
    }

    static func reduced(_ w: Word, _ i: Int) -> String {
        let name = w.bases[i], spelled = w.letters(i)
        let nxt = w.base(i + 1), prev = w.base(i - 1)
        if name == "IH" && nxt == "NG" { return "ɪ" }
        if inflection(w, i) { return "ᵻ" }
        if name == "AH" {
            if prev == "Y" && (w.runs[i - 1] + w.runs[i]).contains("u") { return "ʊ" }
            if i == 0 && w.word.hasPrefix("a") { return "ɐ" }
            if i == 0 && nxt == "N" && w.word.hasPrefix("un") { return "ʌ" }
            if spelled == "a" && prefixes.contains(w.before(i)) && w.runs[i].hasPrefix("a") { return "ɐ" }
        }
        if let prefix = firstSyllable(w, i) { return prefix }
        if spelled == "e" && (nxt == "K" || nxt == "G") && w.runs[i + 1].hasPrefix("x"),
           let s = w.nextVowelStress(i), s != 0 { return "ɛ" }
        if ["i", "ai", "ui", "y"].contains(spelled) { return weakI(w, i) }
        if spelled == "e" { return weakE(w, i) }
        if spelled == "a" {
            if nxt == "JH" || (nxt == "N" && w.base(i + 2) == "JH") { return "ɪ" }
            if nxt == "S" && w.endsWith(i, "S") && w.word.hasSuffix("ace") { return "ɪ" }
            if name == "IH" && !(nxt == "T" && w.endsWith(i, "T")) { return "ɪ" }
            return "ə"
        }
        if name == "AH" && nxt == "M" && w.endsWith(i, "M") && w.word.hasSuffix("ome") { return "ʌ" }
        return name == "IH" && !["o", "u", "ou"].contains(spelled) ? "ɪ" : "ə"
    }

    static func unstressedIY(_ w: Word, _ i: Int) -> Ph {
        let nxt = w.base(i + 1)
        if nxt == nil || w.endsWith(i, "Z") || w.endsWith(i, "D") { return Ph("i") }
        if w.vowel(i + 1) { return Ph(nxt == "IH" && w.base(i + 2) == "NG" ? "i" : "ɪ") }
        if w.weakPrefix(i) { return w.nextVowelStress(i) == 1 ? Ph("ᵻ") : Ph("iː", 2) }
        return Ph("ɪ")
    }

    /// Citation form of `word` from a CMUdict pronunciation and the letters aligned to each symbol (or nil).
    static func convert(_ word: String, _ arpabet: [String], _ runs: [String]? = nil) throws -> Phones {
        let w = try Word(word, arpabet, runs)
        var out: Phones = []
        func emit(_ phone: String, _ stress: Int = 0) { out.append(Ph(phone, stress)) }
        var i = 0
        while i < w.count {
            let name = w.bases[i], stress = w.stress[i] ?? 0
            let nxt = w.base(i + 1)
            if !arpaVowels.contains(name) {
                if name == "Y" && nxt == "AH" && w.unstressed(i + 1) && ["N", "L"].contains(w.base(i - 1)) && w.base(i + 2) != "L"
                    && (!w.aligned || (w.runs[i] + w.runs[i + 1]).contains("i")) {
                    emit("iə")
                    i += 2
                    continue
                }
                emit(consonants[name]!)
                i += 1
                continue
            }
            let beforeVowel = w.vowel(i + 2)
            let rVowels: Set<String> = ["AA", "AO", "IH", "IY", "EH", "UH", "UW", "AY"]
            if name == "ER" {
                emit(stress != 0 ? "ɜː" : "ɚ", stress)
                if nxt == "R" { i += 1 }
                if w.vowel(i + 1) { emit("ɹ") }
            } else if nxt == "R" && name == "AW" {
                emit("aʊ", stress)
                emit("ɚ")
                if beforeVowel { emit("ɹ") }
                i += 1
            } else if nxt == "R" && rVowels.contains(name) {
                let quality: String, single: String
                if name == "AA" {
                    (quality, single) = ("ɑː", "ɑːɹ")
                } else if name == "AO" {
                    quality = northOrForce(w, i, beforeVowel)
                    single = quality + "ɹ"
                } else if name == "IH" || name == "IY" {
                    quality = stress != 0 && ["e", "eo"].contains(w.letters(i)) ? "iə" : "ɪ"
                    single = "ɪɹ"
                } else if name == "EH" {
                    let doubled = (w.runs[i + 1] + w.after(i + 1)).hasPrefix("rr")
                        || (w.runs[i].hasSuffix("r") && w.runs[i + 1].hasPrefix("r"))
                    (quality, single) = (w.letters(i) == "a" && doubled ? "æ" : "ɛ", "ɛɹ")
                } else if name == "UH" || name == "UW" {
                    (quality, single) = ("ʊɹ", "ʊɹ")
                } else {
                    quality = !w.aligned || ireEndings.contains(w.after(i + 1)) ? "aɪɚ" : "aɪ"
                    single = "aɪɚ"
                }
                if beforeVowel {
                    emit(quality, stress)
                    emit("ɹ")
                } else {
                    emit(single, stress)
                }
                i += 1
            } else if name == "AY" && nxt == "ER" && w.unstressed(i + 1) && w.runs[i + 1] == "er" && w.runs[i] != "i" {
                emit("aɪ", stress)
            } else if name == "AY" && nxt == "ER" && w.unstressed(i + 1) {
                emit("aɪɚ", stress)
                i += 1
                if w.vowel(i + 1) { emit("ɹ") }
            } else if name == "AY" && nxt == "AH" && w.unstressed(i + 1) {
                emit("aɪə", stress)
                i += 1
            } else if name == "IY" && nxt == "AH" && w.unstressed(i + 1) && !w.weakPrefix(i) {
                let after = w.base(i + 2)
                if stress != 1 && (["L", "D", "T"].contains(after) || (after == "N" && w.base(i + 3) == "S")) {
                    emit("ɪ")
                } else {
                    emit("iə", stress)
                    i += 1
                }
            } else if stress == 0 && name == "AH" && nxt == "N" && w.base(i - 1) == "T" && w.base(i + 2) != "T"
                        && out.count >= 2 && out[out.count - 1].phone == "t" && vowelSet.contains(out[out.count - 2].phone)
                        && out[out.count - 2].stress != 0 {
                out[out.count - 1].phone = "ʔ"
                emit("n̩")
                i += 1
            } else if stress == 0 && name == "AH" && nxt == "W" && w.base(i + 2) == "AH" && w.unstressed(i + 2)
                        && (w.runs[i] + w.runs[i + 1]).contains("u") {
                emit("uː")
                i += 1
            } else if stress == 0 && name == "AH" && nxt == "L" && i > 0 && !(w.vowel(i + 2) && (w.stress[i + 2] ?? 0) != 0) {
                if w.letters(i) == "i" && w.vowel(i + 2) {
                    emit("ɪ")
                } else if w.base(i - 1) == "Y" && (w.runs[i - 1] + w.runs[i]).contains("u") {
                    emit("ʊ")
                } else {
                    emit("əl")
                    i += 1
                }
            } else if stress == 0 && (name == "AH" || name == "IH") {
                emit(reduced(w, i))
            } else if name == "IY" && (stress == 0 || (stress == 2 && nxt == nil)) {
                out.append(unstressedIY(w, i))
            } else if stress == 0 && name == "AE" && i == 0 && (w.word.hasPrefix("ad") || w.word.hasPrefix("acc"))
                        && (nxt == "D" || nxt == "K") {
                emit("ɐ")
            } else if stress == 0 && name == "ER" {
                emit("ɚ")
            } else if (name == "AA" || name == "AO") && w.letters(i) == "a"
                        && (w.before(i).hasSuffix("w") || w.before(i).hasSuffix("qu")) && nxt == "N" {
                emit("ɔ", stress)
            } else if name == "AO" && w.letters(i) == "o" {
                emit("ɔ", stress)
            } else {
                emit(fullVowels[name]!, stress)
            }
            i += 1
        }
        flap(&out)
        if out.count > 1 {
            for k in 0..<(out.count - 1) where out[k].phone == "n" && (out[k + 1].phone == "k" || out[k + 1].phone == "ɡ") {
                out[k].phone = "ŋ"
            }
        }
        settleStressInPlace(&out)
        return out
    }

    /// t between a vowel (or r) and an unstressed vowel: water, city, party.
    static func flap(_ out: inout Phones) {
        guard out.count > 2 else { return }
        for k in 1..<(out.count - 1) where out[k].phone == "t" {
            let before = out[k - 1].phone, after = out[k + 1].phone, stress = out[k + 1].stress
            if (!vowelSet.contains(before) && before != "ɹ") || before == "n̩" || before == "əl"
                || !vowelSet.contains(after) || after == "n̩" { continue }
            let finalO = after == "oʊ" && (k + 2 == out.count || (k + 3 == out.count && out[k + 2].phone == "z"))
            if stress != 0 && !finalO { continue }
            if (after == "ə" || after == "ɚ") && k + 2 < out.count && out[k + 2].phone == "n" { continue }
            out[k].phone = "ɾ"
        }
    }

    static func settleStress(_ phones: Phones) -> Phones {
        var out = phones
        settleStressInPlace(&out)
        return out
    }

    /// One primary stress per word, and no secondary stress next to the primary one.
    static func settleStressInPlace(_ out: inout Phones) {
        let vowels = out.indices.filter { vowelSet.contains(out[$0].phone) }
        let primaries = vowels.filter { out[$0].stress == 1 }
        for k in primaries.dropLast() { out[k].stress = 2 }
        for (position, k) in vowels.enumerated() where out[k].stress == 2 {
            let neighbours = [position - 1, position + 1].filter { $0 >= 0 && $0 < vowels.count }.map { vowels[$0] }
            if neighbours.contains(where: { out[$0].stress == 1 }) { out[k].stress = 0 }
        }
    }
}
