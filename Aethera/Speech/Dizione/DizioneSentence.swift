// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/sentence.py.
import Foundation

/// One unit of a clause: a word or a joined function-word group, with its stress class.
final class DizioneUnit {
    var word: String          // spelling in lower case; several words for a phrase
    var phones: Phones
    let kind: String          // stress class of function_words.txt; "c" = stress as given
    let final: Phones?        // form to use when the word is promoted
    let attach: Bool          // no word boundary before this unit (hyphenated compound)
    let source: String

    init(_ word: String, _ phones: Phones, _ kind: String = "c", final: Phones? = nil, attach: Bool = false,
         source: String = "") {
        self.word = word
        self.phones = phones
        self.kind = kind
        self.final = final
        self.attach = attach
        self.source = source
    }

    var lastWord: String { word.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? word }
    var firstWord: String { word.split(separator: " ", omittingEmptySubsequences: false).first.map(String.init) ?? word }
}

/// Sentence rules: sentence stress, "the"/"to" before a vowel, linking r, the flap of "it"/"at" before a vowel.
enum DizioneSentence {
    static let split: [String: String] = ["ɑːɹ": "ɑː", "ɔːɹ": "ɔː", "oːɹ": "oː", "ɪɹ": "ɪ", "ɛɹ": "ɛ", "ʊɹ": "ʊ"]
    static let rhotic: Set<String> = ["ɚ", "ɜː", "aɪɚ"]
    static let noLinkBefore: Set<String> = ["and", "or", "if"]
    static let flapBeforeVowel: Set<String> = ["it", "at"]
    static let vowelSet = DizioneSymbols.vowelSet

    static func unstress(_ phones: Phones) -> Phones { phones.map { Ph($0.phone) } }

    /// Give the word a primary stress: on its marked vowel, else on the first vowel.
    static func promote(_ phones: Phones) -> Phones {
        let marks = phones.map(\.stress)
        if marks.contains(1) { return phones }
        let target: Int?
        if let last2 = marks.lastIndex(of: 2) {
            target = last2
        } else {
            target = phones.firstIndex { vowelSet.contains($0.phone) }
        }
        return phones.enumerated().map { i, p in Ph(p.phone, i == target ? 1 : p.stress) }
    }

    /// Resolve the stress class of every unit of a clause, right to left.
    static func stressClause(_ units: [DizioneUnit]) {
        var primaryFollows = false
        for index in stride(from: units.count - 1, through: 0, by: -1) {
            let unit = units[index]
            let promoted = { unit.final ?? promote(unit.phones) }
            let isLast = index == units.count - 1
            let phones: Phones
            switch unit.kind {
            case "u": phones = unstress(unit.phones)
            case "uf": phones = isLast ? promoted() : unstress(unit.phones)
            case "ur": phones = primaryFollows ? unstress(unit.phones) : promoted()
            case "s": phones = primaryFollows ? unit.phones : promoted()
            case "si": phones = !primaryFollows ? promoted() : index == 0 ? unit.phones : unstress(unit.phones)
            case "pf": phones = isLast ? promoted() : unit.phones
            default: phones = unit.phones
            }
            unit.phones = phones
            primaryFollows = primaryFollows || unit.phones.contains { $0.stress == 1 }
        }
        if !units.isEmpty && !units.contains(where: { $0.phones.contains { $0.stress != 0 } }) {
            for unit in units.reversed() where unit.phones.contains(where: { vowelSet.contains($0.phone) }) {
                unit.phones = promote(unit.phones)
                break
            }
        }
    }

    /// Adjust the end of each word to the beginning of the next.
    static func joinClause(_ units: [DizioneUnit]) {
        guard units.count > 1 else { return }
        for k in 0..<(units.count - 1) {
            let unit = units[k], following = units[k + 1]
            guard let lastPh = unit.phones.last, let firstPh = following.phones.first, vowelSet.contains(firstPh.phone)
            else { continue }
            let last = lastPh.phone, stress = lastPh.stress
            if unit.lastWord == "the" && last == "ə" {
                unit.phones = unit.phones.dropLast() + [Ph("ɪ", stress)]
            } else if unit.lastWord == "to" && last == "ə" {
                unit.phones = unit.phones.dropLast() + [Ph("ʊ", stress)]
            } else if noLinkBefore.contains(following.firstWord) {
                continue
            } else if let s = split[last] {
                unit.phones = unit.phones.dropLast() + [Ph(s, stress), Ph("ɹ")]
            } else if rhotic.contains(last) {
                unit.phones = unit.phones + [Ph("ɹ")]
            } else if last == "t" && flapBeforeVowel.contains(unit.word) && unit.phones.count > 1
                        && vowelSet.contains(unit.phones[unit.phones.count - 2].phone) {
                unit.phones = unit.phones.dropLast() + [Ph("ɾ")]
            }
        }
    }

    /// Units of a clause as spoken words: an attached unit continues the one before.
    static func groups(_ units: [DizioneUnit]) -> [Phones] {
        var out: [Phones] = []
        for unit in units {
            if unit.attach && !out.isEmpty {
                out[out.count - 1] += unit.phones
            } else {
                out.append(unit.phones)
            }
        }
        return out.filter { !$0.isEmpty }
    }
}
