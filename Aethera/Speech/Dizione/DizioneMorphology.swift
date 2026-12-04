// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/morphology.py.
import Foundation

/// Words the dictionary lacks but can be built from words it has: plurals, possessives, -ed, -ing, -ly and other
/// regular endings, a few prefixes, compounds and British spellings, with the adjustments at the seam.
enum DizioneMorphology {
    static let shortStem = PyRegex.make("(?:^|[^aeiou])[aeiou](?:[bcdfgklmnprstvz]|th)$")
    static let sibilant: Set<String> = ["s", "z", "ʃ", "ʒ", "tʃ", "dʒ"]
    static let voiceless: Set<String> = ["p", "t", "k", "f", "θ", "ʔ"]
    static let split: [String: String] = ["ɑːɹ": "ɑː", "ɔːɹ": "ɔː", "oːɹ": "oː", "ɪɹ": "ɪ", "ɛɹ": "ɛ"]
    static let rhotic: Set<String> = ["ɚ", "ɜː", "aɪɚ", "ʊɹ"]
    static let consonantLetters = Set("bcdfghjklmnpqrstvwxz")
    static let vowelSet = DizioneSymbols.vowelSet

    static func P(_ phones: String...) -> Phones { phones.map { Ph($0) } }

    /// Endings that leave the stem's stress alone: spelling, phones.
    static let endings: [(String, Phones)] = [
        ("fully", P("f", "əl", "i")), ("lessly", P("l", "ə", "s", "l", "i")), ("ness", P("n", "ə", "s")),
        ("less", P("l", "ə", "s")), ("ments", P("m", "ə", "n", "t", "s")), ("ment", P("m", "ə", "n", "t")),
        ("ful", P("f", "əl")), ("ship", [Ph("ʃ"), Ph("ɪ", 2), Ph("p")]), ("hood", [Ph("h"), Ph("ʊ", 2), Ph("d")]),
        ("like", [Ph("l"), Ph("aɪ", 2), Ph("k")]), ("dom", P("d", "ə", "m")), ("ish", P("ɪ", "ʃ")),
        ("able", P("ə", "b", "əl")), ("ism", P("ɪ", "z", "ə", "m")), ("ist", P("ɪ", "s", "t")),
        ("wards", P("w", "ɚ", "d", "z")), ("ward", P("w", "ɚ", "d")), ("age", P("ɪ", "dʒ")),
        ("ers", P("ɚ", "z")), ("er", P("ɚ")), ("est", P("ɪ", "s", "t")), ("y", P("i")),
    ]
    /// Prefix spelling → (form before a stem stressed on its first syllable, form otherwise).
    static let prefixes: [(String, (Phones, Phones))] = {
        func both(_ p: Phones) -> (Phones, Phones) { (p, p) }
        return [
            ("under", both([Ph("ʌ", 2), Ph("n"), Ph("d"), Ph("ɚ")])), ("over", both([Ph("oʊ", 2), Ph("v"), Ph("ɚ")])),
            ("anti", both([Ph("æ", 2), Ph("n"), Ph("t"), Ph("i")])), ("semi", both([Ph("s"), Ph("ɛ", 2), Ph("m"), Ph("i")])),
            ("non", both([Ph("n"), Ph("ɑː", 2), Ph("n")])), ("out", both([Ph("aʊ", 2), Ph("t")])),
            ("dis", (P("d", "ɪ", "s"), [Ph("d"), Ph("ɪ", 2), Ph("s")])),
            ("mis", (P("m", "ɪ", "s"), [Ph("m"), Ph("ɪ", 2), Ph("s")])),
            ("un", (P("ʌ", "n"), [Ph("ʌ", 2), Ph("n")])), ("in", (P("ɪ", "n"), [Ph("ɪ", 2), Ph("n")])),
            ("re", (P("ɹ", "ᵻ"), [Ph("ɹ"), Ph("iː", 2)])), ("pre", both([Ph("p"), Ph("ɹ"), Ph("iː", 2)])),
        ]
    }()
    static let british: [(String, String)] = [
        ("isation", "ization"), ("ising", "izing"), ("ised", "ized"), ("ises", "izes"), ("ise", "ize"), ("yse", "yze"),
        ("our", "or"), ("ourable", "orable"), ("ours", "ors"), ("oured", "ored"), ("ouring", "oring"),
        ("tre", "ter"), ("tres", "ters"), ("bre", "ber"), ("ence", "ense"), ("ogue", "og"), ("mme", "m"),
        ("lled", "led"), ("lling", "ling"), ("ller", "ler"), ("oul", "ol"), ("ae", "e"), ("enqui", "inqui")]

    /// Stem + ending, adjusted at the seam.
    static func join(_ stemIn: Phones, _ ending: Phones) -> Phones {
        var stem = stemIn
        guard let lastPh = stem.last, let firstPh = ending.first else { return stem + ending }
        let last = lastPh.phone, stress = lastPh.stress, first = firstPh.phone, firstStress = firstPh.stress
        if vowelSet.contains(first) {
            if let s = split[last] {
                stem.removeLast()
                stem += [Ph(s, stress), Ph("ɹ")]
            } else if rhotic.contains(last) {
                stem.append(Ph("ɹ"))
            } else if last == "t" && stem.count > 1
                        && (vowelSet.contains(stem[stem.count - 2].phone) || stem[stem.count - 2].phone == "ɹ")
                        && firstStress == 0 && !(first == "ə" && ending.count > 1 && ending[1].phone == "n") {
                stem[stem.count - 1] = Ph("ɾ")
            } else if last == "i" {
                stem[stem.count - 1] = first != "ɪ" ? Ph("ɪ", stress) : Ph("i", stress)
            }
        } else if last == "i" && ["n", "l", "f", "m"].contains(first) {
            stem[stem.count - 1] = Ph("ɪ", stress)
        } else if last == "n" && (first == "k" || first == "ɡ") {
            stem[stem.count - 1] = Ph("ŋ")
        }
        return stem + ending
    }

    static func plural(_ stem: Phones) -> Phones {
        let last = stem[stem.count - 1].phone
        return join(stem, sibilant.contains(last) ? P("ᵻ", "z") : voiceless.contains(last) ? P("s") : P("z"))
    }

    static func past(_ stem: Phones) -> Phones {
        let last = stem[stem.count - 1].phone
        if ["t", "d", "ɾ"].contains(last) { return join(stem, P("ᵻ", "d")) }
        return join(stem, voiceless.contains(last) || ["s", "ʃ", "tʃ"].contains(last) ? P("t") : P("d"))
    }

    static func adverb(_ stem: Phones) -> Phones {
        let last = stem[stem.count - 1].phone
        return join(stem, last == "əl" || last == "l" ? P("i") : P("l", "i"))
    }

    /// Spellings the stem may have had before an ending starting with a vowel.
    static func stems(_ body: String) -> [String] {
        var out = [body]
        let chars = Array(body)
        if chars.count > 2 && chars[chars.count - 1] == chars[chars.count - 2] && consonantLetters.contains(chars[chars.count - 1]) {
            out.append(body.py(0, -1))
        }
        if let last = chars.last, consonantLetters.contains(last) || last == "u" {
            let single = shortStem.search(body) != nil
            out.insert(body + "e", at: single ? 0 : out.count)
        }
        if body.hasSuffix("i") && body.pyLen > 2 { out.append(body.py(0, -1) + "y") }
        return out
    }

    static func secondary(_ phones: Phones) -> Phones { phones.map { Ph($0.phone, $0.stress == 1 ? 2 : $0.stress) } }

    /// Two words said as one: the second keeps only a lesser stress ("sandpiper").
    static func compound(_ first: Phones, _ second: Phones) -> Phones { join(first, secondary(second)) }

    typealias Lookup = (String) -> Phones?

    /// Pronunciation of `word` from a shorter dictionary word, or nil.
    static func derive(_ word: String, _ lookup: @escaping Lookup, _ partIn: Lookup? = nil, depth: Int = 0) -> Phones? {
        let part = partIn ?? lookup
        func stem(_ spelling: String) -> Phones? {
            if spelling.pyLen < 2 { return nil }
            if let found = lookup(spelling), !found.isEmpty { return found }
            return depth < 2 ? derive(spelling, lookup, part, depth: depth + 1) : nil
        }
        func first(_ candidates: [String], _ build: (Phones) -> Phones?) -> Phones? {
            for spelling in candidates {
                if let found = stem(spelling), !found.isEmpty { return build(found) }
            }
            return nil
        }
        func nonEmpty(_ p: Phones?) -> Phones? { p.flatMap { $0.isEmpty ? nil : $0 } }
        let n = word.pyLen
        if word.hasSuffix("'s") { return first([word.py(0, -2)], plural) }
        if word.hasSuffix("s'") { return first([word.py(0, -1)], { $0 }) }
        if word.hasSuffix("ies") && n > 4, let found = nonEmpty(first([word.py(0, -3) + "y"], plural)) { return found }
        if word.hasSuffix("ves") && n > 4,
           let found = nonEmpty(first([word.py(0, -3) + "f", word.py(0, -3) + "fe"], { f in
               f[f.count - 1].phone == "f" ? join(Array(f.dropLast()) + [Ph("v")], P("z")) : nil })) {
            return found
        }
        if word.hasSuffix("es") && n > 3,
           let found = nonEmpty(first("sxzh".contains(word.pyAt(-3)) && !word.pyAt(-3).isEmpty ? [word.py(0, -2)] : [], plural)) {
            return found
        }
        if word.hasSuffix("s") && !(word.hasSuffix("ss") || word.hasSuffix("us") || word.hasSuffix("is")) && n > 3,
           let found = nonEmpty(first([word.py(0, -1)], plural)) { return found }
        if word.hasSuffix("ied") && n > 4, let found = nonEmpty(first([word.py(0, -3) + "y"], past)) { return found }
        if word.hasSuffix("ed") && n > 3, let found = nonEmpty(first(stems(word.py(0, -2)), past)) { return found }
        if word.hasSuffix("ing") && n > 4,
           let found = nonEmpty(first(stems(word.py(0, -3)), { join($0, P("ɪ", "ŋ")) })) { return found }
        if word.hasSuffix("ily") && n > 4, let found = nonEmpty(first([word.py(0, -3) + "y"], adverb)) { return found }
        if word.hasSuffix("ly") && n > 3 {
            let candidates = word.hasSuffix("bly") || word.hasSuffix("ply")
                ? [word.py(0, -2), word.py(0, -2) + "le", word.py(0, -1) + "e"] : [word.py(0, -2)]
            if let found = nonEmpty(first(candidates, adverb)) { return found }
        }
        for (spelling, phones) in endings where word.hasSuffix(spelling) && n - spelling.pyLen > 2 {
            let body = word.py(0, -spelling.pyLen)
            if spelling == "y" && !consonantLetters.contains(Character(body.pyAt(-1))) { continue }
            let vowelFirst = vowelSet.contains(phones[0].phone)
            let candidates = vowelFirst ? stems(body) : body.hasSuffix("i") ? [body.py(0, -1) + "y", body] : [body]
            if let found = nonEmpty(first(candidates, { join($0, phones) })) { return found }
        }
        for (spelling, (plain, stressed)) in prefixes where word.hasPrefix(spelling) && n - spelling.pyLen > 2 {
            if let found = stem(word.py(spelling.pyLen)), !found.isEmpty {
                let vowels = found.filter { vowelSet.contains($0.phone) }.map(\.stress)
                return join(vowels.first == 1 ? plain : stressed, found)
            }
        }
        for (old, new) in british where word.contains(old) {
            if let found = stem(word.replacingFirst(old, with: new)), !found.isEmpty { return found }
        }
        if depth == 0 && n - 3 > 4 {
            // Two dictionary words of four letters or more: "sandpiper", "houseplant".
            var best: (Int, Phones, Phones)?
            for cut in 4..<(n - 3) {
                if let left = part(word.py(0, cut)), !left.isEmpty, let right = part(word.py(cut)), !right.isEmpty {
                    let score = min(cut, n - cut)
                    if best == nil || score > best!.0 { best = (score, left, right) }
                }
            }
            if let best { return compound(best.1, best.2) }
        }
        return nil
    }
}
