// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (codes, addresses, chat forms, inline
// pronunciations, abbreviations).
import Foundation

extension DizioneNormalizer {
    // MARK: codes and reference numbers

    /// Letters inside a code that are a word to say, not letters to name: SAVE-20.
    func readsAsWord(_ letters: String) -> Bool {
        let lower = letters.lowercased()
        if lower.pyLen < 3 || !isWord(lower) { return false }
        return lower.pyLen > 3 || ["s", "es", "ed", "ing"].contains { isWord(lower + $0) }
    }

    /// A group that mixes letters and digits: the letters are named, the digits read one by one.
    static func alnum(_ group: String, zero: String = "zero") -> String {
        DZP.lettersOrDigits.findall(group).map { Py.isDigit($0) ? DZ.digits($0, zero: zero) : DZ.spelled($0) }
            .joined(separator: " ")
    }

    /// Groups of digits with a short break between them. Small numbers stay numbers: 9-1-1.
    static func digitGroups(_ groups: [String], zero: String = "zero") -> String {
        if groups.allSatisfy({ DZ.shortNumber($0) && $0.pyLen <= 2 }) {
            return groups.map { DZ.cardinal(text: $0) }.joined(separator: " , ")
        }
        return groups.map { DZ.digits($0, zero: zero) }.joined(separator: " , ")
    }

    func codeWords(_ groups: [String], _ m: PyMatch) -> String? {
        let token = groups.joined(separator: "-")
        guard token.unicodeScalars.contains(where: Py.isDigitChar) else { return nil }
        let kinds = groups.map { g -> String in
            Py.isDigit(g) ? "d" : g.unicodeScalars.contains(where: Py.isDigitChar) ? "m" : Py.isUpper(g) ? "u" : "l"
        }
        if kinds.allSatisfy({ $0 == "d" }) {
            if groups.count == 2 {
                let years = groups.allSatisfy { $0.pyLen == 4 && (1000...2100).contains(Py.int($0)) }
                let hash = !(m.group(1) ?? "").isEmpty
                let ident = DZ.identifier(m.string, m.start())
                if !(hash || groups.contains { $0.pyLen > 1 && $0.hasPrefix("0") }
                     || (groups.map(\.pyLen).min()! >= 4 && !years) || ident == "strong" || ident == "pin") {
                    return nil
                }
            }
            return Self.digitGroups(groups)
        }
        if groups.count == 2 && kinds[1] == "d" && (kinds[0] == "u" || kinds[0] == "l") {
            let (letters, number) = (groups[0], groups[1])
            if (kinds[0] == "l" && letters.pyLen > 1) || readsAsWord(letters) { return nil }
            if DZ.shortNumber(number) { return "\(DZ.spelled(letters)) \(DZ.cardinal(text: number))" }
            return "\(DZ.spelled(letters)) , \(DZ.digits(number))"
        }
        if groups.count == 2 && kinds[0] == "d"
            && (kinds[1] == "l" || groups[1].pyLen == 1 || DZP.digitsThenLetters.fullmatch(groups[1]) != nil) {
            return nil
        }
        if zip(kinds, groups).contains(where: { kind, g in
            (kind == "l" && g.pyLen > 2) || (kind == "m" && DZP.ordinalGroup.fullmatch(g) != nil) }) {
            return nil
        }
        if !token.unicodeScalars.contains(where: { $0.properties.isUppercase }) && (kinds.contains("l") || kinds.contains("m")) {
            return nil
        }
        var parts: [String] = []
        for (kind, group) in zip(kinds, groups) {
            if kind == "d" {
                parts.append(DZ.digits(group))
            } else if kind == "m" {
                parts.append(Self.alnum(group))
            } else if group.pyLen > 3 && isWord(group.lowercased()) {
                parts.append(group)
            } else {
                parts.append(group.pyLen <= 5 ? DZ.spelled(group) : group)
            }
        }
        return parts.joined(separator: " , ")
    }

    /// Codes written with hyphens: AB-4471-Z, 91-220-0017, #A7-4419.
    func code(_ m: PyMatch) -> String {
        guard let words = codeWords(m.g(2).components(separatedBy: "-"), m) else { return m.g(0) }
        return (!(m.group(1) ?? "").isEmpty ? " number " : " ") + words + " "
    }

    /// Digits written in groups with spaces: a telephone, card or tracking number, or thousands parted by spaces.
    func grouped(_ m: PyMatch) -> String {
        let text = m.string
        let plus = !(m.group("plus") ?? "").isEmpty
        var lead = m.group("lead"), trail = m.group("trail")
        let core = (m.group("core") ?? m.group("core2") ?? "").components(separatedBy: " ")
        var head = "", tail = ""
        if let l = lead, DZ.capitalWords.contains(l) {
            head = l + " "
            tail = trail.map { " " + $0 } ?? ""
            lead = nil
            trail = nil
        }
        let kind = DZ.identifier(text, m.start())
        let pure = core.allSatisfy { Py.isDigit($0) }
        if pure && !plus && lead == nil {
            let following = text.u(m.end())
            let amount = counted(text, m.end()) || unitAfter.match(following) != nil
            if kind == nil && core[0].pyAt(0) != "0" && core[0].pyLen <= 3 && core.dropFirst().allSatisfy({ $0.pyLen == 3 })
                && (core[core.count - 1] == "000" || (amount && core.count > 2)) {
                return head + core.joined(separator: ",") + tail
            }
            if !(kind != nil || (core[0].pyLen > 1 && core[0].pyAt(0) == "0") || (core.count > 2 && core.contains { $0.pyLen > 2 })) {
                return m.g(0)
            }
        } else if !pure && lead == nil && !plus && kind == nil {
            return m.g(0)
        }
        let zero = plus || kind == "phone" || (pure && core[0].pyAt(0) == "0" && core.map(\.pyLen).reduce(0, +) >= 10)
            ? "oh" : "zero"
        var spoken = pure ? Self.digitGroups(core, zero: zero)
            : core.map { Py.isDigit($0) ? DZ.digits($0, zero: zero) : Self.alnum($0, zero: zero) }.joined(separator: " , ")
        if let lead { spoken = "\(DZ.spelled(lead)) , \(spoken)" }
        if let trail { spoken = "\(spoken) , \(DZ.spelled(trail))" }
        return head + (plus ? " plus " : " ") + spoken + " " + tail
    }

    /// Letters and digits written together: B12, 14C, X7K, PS5. A single letter is always named.
    func glued(_ m: PyMatch) -> String {
        var out: [String] = []
        for run in DZP.lettersOrDigits.findall(m.g(0)) {
            if Py.isDigit(run) {
                out.append(DZ.shortNumber(run) ? DZ.cardinal(text: run) : DZ.digits(run))
            } else if run.pyLen == 1 || ((Py.isUpper(run) || run.pyLen <= 3) && !readsAsWord(run)) {
                out.append(DZ.spelled(run))
            } else {
                out.append(run)
            }
        }
        return " " + out.joined(separator: " ") + " "
    }

    // MARK: web addresses and file names

    func addressPart(_ part: String) -> String {
        let lower = part.lowercased()
        if part.pyLen > 1 && isWord(lower) && (part.pyLen > 2 || DZ.shortWords.contains(lower)) { return part }
        return part.pyLen <= 3 ? DZ.spelled(part) : part
    }

    func spokenAddress(_ core: String) -> String {
        let pieces = DZP.addressPieces.findall(core)
        let mail = core.contains("@")
        var host = false
        var out: [String] = []
        for (index, piece) in pieces.enumerated() {
            let following = index + 1 < pieces.count ? pieces[index + 1] : ""
            if piece == "@" { host = true }
            if Py.isDigit(piece) {
                out.append(DZ.addressDigits(piece))
            } else if !Py.isAlpha(piece) {
                out.append(DZ.separators[piece] ?? "")
            } else if index > 0 && pieces[index - 1] == "." && (host || !mail)
                        && (["", "/", ":", "?", "#"].contains(following)
                            || (piece.pyLen <= 3 && (endings[piece.lowercased()] != nil || !isWord(piece.lowercased())))) {
                out.append(endings[piece.lowercased()] == "word" ? piece.lowercased() : DZ.spelled(piece))
            } else {
                var letters = ""
                for part in DZP.camelParts.findall(piece) {
                    let spoken = addressPart(part)
                    if spoken.hasPrefix(DZ.spell) {
                        letters += part
                        continue
                    }
                    if !letters.isEmpty {
                        out.append(DZ.spelled(letters))
                        letters = ""
                    }
                    out.append(spoken)
                }
                if !letters.isEmpty { out.append(DZ.spelled(letters)) }
            }
        }
        return out.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Web and mail addresses, file names and paths: the dots, slashes, underscores and @ are spoken.
    func address(_ m: PyMatch) -> String {
        let whole = m.g(0)
        let text = Py.strip(whole, Set(".,;:!?)".unicodeScalars), left: false)
        let tail = whole.u(text.u16)
        if !(m.group("file") ?? "").isEmpty {
            let ending = m.g("ending")
            let known = endings[ending.lowercased()] != nil
            let marked = !(m.group("folder") ?? "").isEmpty || !(m.group("path") ?? "").isEmpty || m.g("stem").contains("_")
            if !(known || (marked && ending.pyLen <= 5 && (Py.isLower(ending) || Py.isUpper(ending)) && !isWord(ending.lowercased()))) {
                return whole
            }
        }
        let core = Py.strip(DZP.scheme.sub(text, template: ""), ["/"], left: false)
        return " \(spokenAddress(core)) \(tail)"
    }

    /// Chat spellings that contain a digit or a slash: gr8, b4, 2day.
    func chatForm(_ m: PyMatch) -> String {
        guard let said = chat[m.g(0).lowercased()] else { return m.g(0) }
        if said == "-" { return " " }
        return " " + DizioneTables.splitWords(said).map { $0.hasPrefix("*") ? DZ.spell + $0.py(1) + DZ.end : $0 }
            .joined(separator: " ") + " "
    }

    /// `{...}`: a pronunciation written by the user; braces that hold anything else stay and are read as brackets.
    func inlinePronunciation(_ m: PyMatch) -> String {
        let symbols = DizioneTables.splitWords(m.g(2))
        if symbols.isEmpty || symbols.allSatisfy({ $0.pyLen == 1 && Py.isASCII($0) }) { return m.g(0) }
        let phones: Phones
        do {
            phones = DizioneConvert.isArpabet(symbols) ? try DizioneConvert.convert("", symbols)
                : try DizioneConvert.fromText(symbols.joined(separator: " "))
        } catch {
            return m.g(0)
        }
        inline.append((m.group(1) ?? "", phones))
        let mark = Unicode.Scalar(UInt32(DZ.inlineBase + inline.count - 1)).map { String($0) } ?? ""
        return " \(DZ.inline)\(mark)\(DZ.inline) "
    }

    /// `U.S.`, `e.g.`, `p.m.`: letters with full stops.
    func dotted(_ m: PyMatch, _ text: String) -> String {
        let letters = m.g(0).pyReplace(".", "")
        let key = letters.lowercased()
        let following = Py.strip(text.u(m.end()), right: false)
        let words = key == "eg" ? "for example" : key == "ie" ? "that is" : DZ.spelled(letters.uppercased())
        let first = DZP.lettersApostrophe.match(following)
        let endsSentence = following.isEmpty
            || (Py.isUpper(following.pyAt(0)) && first != nil && DZ.sentenceStarters.contains(first!.g(0).lowercased()))
        return " \(words)\(endsSentence && m.g(0).hasSuffix(".") ? " ." : "") "
    }

    func abbreviation(_ m: PyMatch, _ text: String) -> String {
        let token = m.g(1), stop = m.g(2)
        let key = token.lowercased()
        let following = text.u(m.end())
        let nextWord = DZP.nextWordOrDigit.match(following)
        let capitalNext = nextWord.map { Py.isUpper($0.g(1).pyAt(0)) } ?? false
        let capitalBefore = DZP.capitalWordBefore.search(text.u(0, m.start())) != nil
        let upperFirst = Py.isUpper(token.pyAt(0))
        if (key == "st" || key == "dr") && upperFirst {
            if capitalNext && (!stop.isEmpty || key == "dr") { return key == "st" ? " saint " : " doctor " }
            if capitalBefore && !stop.isEmpty {
                return (key == "st" ? " street" : " drive") + (Py.strip(following).isEmpty ? " ." : " ")
            }
            return m.g(0)
        }
        guard let (when, wordsIn) = abbreviations[key] else { return m.g(0) }
        var words = wordsIn
        let numberNext = nextWord.map { Py.isDigit($0.g(1)) } ?? false
        if when == "title" {
            if !(upperFirst && (capitalNext || !stop.isEmpty)) { return m.g(0) }
        } else if when == "number" {
            let previous = DZP.wordBefore.search(text.u(0, m.start()))
            if !(!stop.isEmpty && (numberNext || (key == "no" && previous != nil && DZ.numbered.contains(previous!.g(1).lowercased())))) {
                return m.g(0)
            }
        } else if stop.isEmpty || (when == "small" && Py.isUpper(token)) {
            return m.g(0)
        } else if ["mar", "sun", "sat", "jan", "dec", "max", "min", "est", "no"].contains(key) && !upperFirst && !numberNext {
            if !(["max", "min", "est"].contains(key) && nextWord != nil && Py.isLower(nextWord!.g(1).pyAt(0))) { return m.g(0) }
        }
        if key == "est" && !numberNext { words = "estimated" }
        let endsSentence = when != "title" && (Py.strip(following).isEmpty
            || (capitalNext && DZ.sentenceStarters.contains(nextWord!.g(1).lowercased())))
        return " \(words)\(endsSentence ? " ." : "") "
    }
}
