// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/tables.py.
import Foundation

/// The hand-written tables (`tables/*.txt` next to the phonemizer data): one entry per line, columns separated by
/// tabs or two or more spaces, `#` starts a comment line. Pronunciations are phones with stress marks or CMUdict.
enum DizioneTables {
    static let columns = PyRegex.make("\\t+| {2,}")
    static let stressClasses: Set<String> = ["u", "uf", "ur", "s", "ss", "si", "pf", "p"]

    enum Pronunciation {
        case arpabet([String])
        case phones(Phones)
    }

    /// (line number, columns) of every row of a table's text.
    static func rows(_ text: String) -> [(Int, [String])] {
        var out: [(Int, [String])] = []
        // Python's str.splitlines() boundaries.
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { c in
            c.unicodeScalars.contains { "\n\r\u{0B}\u{0C}\u{1C}\u{1D}\u{1E}\u{85}\u{2028}\u{2029}".unicodeScalars.contains($0) }
        })
        for (index, raw) in lines.enumerated() {
            let line = Py.strip(String(raw))
            if !line.isEmpty && !line.hasPrefix("#") {
                out.append((index + 1, columns.split(line).map { Py.strip($0) }))
            }
        }
        return out
    }

    static func functionWords(_ text: String) throws -> [String: (String, Phones, Phones?)] {
        var table: [String: (String, Phones, Phones?)] = [:]
        for (number, c) in rows(text) {
            guard (c.count == 3 || c.count == 4) && stressClasses.contains(c[1]) else {
                throw DizioneError.badData("function_words.txt line \(number)")
            }
            table[c[0]] = (c[1], try DizioneConvert.fromText(c[2]), c.count == 4 ? try DizioneConvert.fromText(c[3]) : nil)
        }
        return table
    }

    static func phrases(_ text: String) throws -> [[String]: (String, [Phones], Phones?)] {
        var table: [[String]: (String, [Phones], Phones?)] = [:]
        for (number, c) in rows(text) {
            guard (c.count == 3 || c.count == 4) && stressClasses.contains(c[1]) else {
                throw DizioneError.badData("phrases.txt line \(number)")
            }
            let forms = try c[2].components(separatedBy: "|").map(DizioneConvert.fromText)
            let words = splitWords(c[0])
            if forms.count > 1 && (c[1] != "p" || forms.count != words.count) {
                throw DizioneError.badData("phrases.txt line \(number): boundaries")
            }
            table[words] = (c[1], forms, c.count == 4 ? try DizioneConvert.fromText(c[3]) : nil)
        }
        return table
    }

    static func splitWords(_ s: String) -> [String] {
        s.split(whereSeparator: { $0.unicodeScalars.allSatisfy(Py.isSpaceChar) }).map(String.init)
    }

    static func pronunciation(_ text: String) throws -> Pronunciation {
        let symbols = splitWords(text)
        return DizioneConvert.isArpabet(symbols) ? .arpabet(symbols) : .phones(try DizioneConvert.fromText(text))
    }

    /// word → pronunciation, for the exception list and user overrides (rows of one word only).
    static func pronunciations(_ text: String) throws -> [String: Pronunciation] {
        var table: [String: Pronunciation] = [:]
        for (number, c) in rows(text) {
            guard c.count == 2 else { throw DizioneError.badData("line \(number): expected a word and its pronunciation") }
            if splitWords(c[0]).count == 1 { table[c[0].lowercased()] = try pronunciation(c[1]) }
        }
        return table
    }

    /// (word, word, …) → one pronunciation per word, for names of several words whose rhythm matters.
    static func names(_ text: String) throws -> [[String]: [Pronunciation]] {
        var table: [[String]: [Pronunciation]] = [:]
        for (number, c) in rows(text) {
            let words = splitWords(c[0].lowercased())
            if c.count != 2 || words.count < 2 { continue }
            let parts = c[1].components(separatedBy: "|").map { Py.strip($0) }
            guard parts.count == words.count else { throw DizioneError.badData("line \(number): one pronunciation per word") }
            table[words] = try parts.map(pronunciation)
        }
        return table
    }

    /// Two-column table as a dictionary (second column may be empty).
    static func mapping(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for (_, c) in rows(text) { out[c[0]] = c.count > 1 ? c[1] : "" }
        return out
    }
}
