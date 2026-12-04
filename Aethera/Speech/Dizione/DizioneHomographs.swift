// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/homographs.py.
import Foundation

/// Words spelled alike and pronounced differently ("I read it yesterday" / "to read"): hand rules from
/// homograph_rules.txt first, then a small linear classifier over the neighbouring words (homographs.json).
final class DizioneHomographs: @unchecked Sendable {
    struct Sense {
        let id: String
        let role: String
        let phones: String
    }
    enum Model {
        case nounVerb(bias: Double, weights: [String: Double])
        case senses(bias: [Double], weights: [[String: Double]])
    }
    struct Entry {
        let senses: [Sense]
        let model: Model
    }
    typealias Rule = (sense: String, conditions: [(name: String, words: Set<String>)])

    static let classes: [(String, String)] = [
        ("TO", "to"),
        ("DET", "the a an this that these those every each no some any another such what which whose"),
        ("POSS", "my your his her its our their"),
        ("SUBJ", "i you he she it we they who"),
        ("OBJ", "me him us them"),
        ("MODAL", "will would shall should can could may might must 'll 'd won't can't cannot couldn't shouldn't wouldn't let's please"),
        ("DO", "do does did don't doesn't didn't"),
        ("BE", "am is are was were be been being isn't aren't wasn't weren't i'm you're we're they're he's she's it's that's there's"),
        ("HAVE", "have has had having haven't hasn't hadn't i've you've we've they've"),
        ("NEG", "not never"),
        ("PREP", "of in on at by for from with into onto over under about after before between through during without within "
            + "against among around across behind beside near upon toward towards as than like"),
        ("CONJ", "and or but nor so yet if because although though while when where unless until since whether"),
        ("ADV", "very too quite rather more most less least also just only even still always often sometimes usually again "
            + "now then here there soon already almost"),
    ]
    static let tagOf: [String: String] = {
        var out: [String: String] = [:]
        for (name, words) in classes {
            for w in words.split(separator: " ") { out[String(w)] = name }
        }
        return out
    }()
    static let sentenceEnd: Set<String> = [".", "?", "!"]
    static let window = 6
    static let skipForBefore: Set<String> = ["ADV", "NEG", "LY"]
    static let skipForAux: Set<String> = skipForBefore.union(["SUBJ", "OBJ", "DET", "POSS"])

    let words: [String: Entry]
    let pooledBias: Double
    let pooledWeights: [String: Double]
    let pluralBases: Set<String>
    let rules: [String: [Rule]]

    init(json url: URL, rules rulesText: String) throws {
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
              let words = root["words"] as? [String: Any], let pooled = root["pooled"] as? [String: Any]
        else { throw DizioneError.badData("homographs.json") }
        func weights(_ any: Any?) -> [String: Double] {
            ((any as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
        }
        var entries: [String: Entry] = [:]
        for (word, value) in words {
            guard let e = value as? [String: Any], let senses = e["senses"] as? [[String: Any]],
                  let model = e["model"] as? [String: Any] else { throw DizioneError.badData("homograph \(word)") }
            let s = senses.map { Sense(id: $0["id"] as? String ?? "", role: $0["role"] as? String ?? "",
                                       phones: $0["phones"] as? String ?? "") }
            let m: Model
            if model["kind"] as? String == "noun-verb" {
                m = .nounVerb(bias: (model["bias"] as? NSNumber)?.doubleValue ?? 0, weights: weights(model["weights"]))
            } else {
                m = .senses(bias: ((model["bias"] as? [Any]) ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 },
                            weights: ((model["weights"] as? [Any]) ?? []).map(weights))
            }
            entries[word] = Entry(senses: s, model: m)
        }
        self.words = entries
        pooledBias = (pooled["bias"] as? NSNumber)?.doubleValue ?? 0
        pooledWeights = weights(pooled["weights"])
        pluralBases = Set((root["plural_bases"] as? [String]) ?? [])
        rules = try Self.readRules(rulesText)
        for (word, list) in rules {
            let known = Set(entries[word]?.senses.map(\.id) ?? [])
            for rule in list where !known.contains(rule.sense) {
                throw DizioneError.badData("homograph rule for \(word) names the unknown sense \(rule.sense)")
            }
        }
    }

    static func readRules(_ text: String) throws -> [String: [Rule]] {
        var rules: [String: [Rule]] = [:]
        for (number, columns) in DizioneTables.rows(text) {
            guard columns.count == 3 else { throw DizioneError.badData("homograph_rules.txt line \(number)") }
            var conditions: [(name: String, words: Set<String>)] = []
            for part in columns[2].components(separatedBy: ";") {
                let stripped = Py.strip(part)
                let (name, words): (String, String)
                if let colon = stripped.firstIndex(of: ":") {
                    (name, words) = (String(stripped[..<colon]), String(stripped[stripped.index(after: colon)...]))
                } else {
                    (name, words) = (stripped, "")
                }
                let list = words.split(whereSeparator: { $0.unicodeScalars.allSatisfy(Py.isSpaceChar) }).map(String.init)
                let valid = ["aux", "before", "next", "near", "first", "joined"].contains(name)
                if !valid || (name == "first") == !Py.strip(words).isEmpty {
                    throw DizioneError.badData("homograph_rules.txt line \(number): \(stripped)")
                }
                conditions.append((name, Set(list)))
            }
            rules[columns[0], default: []].append((columns[1], conditions))
        }
        return rules
    }

    /// Coarse grammatical class of a neighbouring token, from closed lists and endings.
    static func tag(_ token: String) -> String {
        if token == "<s>" || token == "</s>" { return token }
        guard let first = token.unicodeScalars.first else { return "PUNCT" }
        if !Py.isLetter(first) { return Py.isDigitChar(first) ? "NUM" : "PUNCT" }
        let lower = token.lowercased()
        if let t = tagOf[lower] { return t }
        for (ending, name) in [("'s", "POS"), ("ly", "LY"), ("ing", "ING"), ("ed", "ED")]
            where lower.hasSuffix(ending) && lower.pyLen > ending.pyLen + 1 {
            return name
        }
        if lower.hasSuffix("s") && !lower.hasSuffix("ss") && lower.pyLen > 3 { return "S" }
        return Py.isUpper(String(first)) ? "CAP" : "W"
    }

    static func startsAlpha(_ t: String) -> Bool { t.unicodeScalars.first.map(Py.isLetter) ?? false }

    /// Names of the features that are on for `tokens[index]` (one sentence).
    static func features(_ tokens: [String], _ index: Int) -> [String] {
        func at(_ offset: Int) -> String {
            let p = index + offset
            return p >= 0 && p < tokens.count ? tokens[p] : (offset < 0 ? "<s>" : "</s>")
        }
        let p2 = at(-2), p1 = at(-1), n1 = at(1), n2 = at(2)
        let tp2 = tag(p2), tp1 = tag(p1), tn1 = tag(n1), tn2 = tag(n2)
        var out = ["tp1=" + tp1, "tp2=" + tp2, "tn1=" + tn1, "tn2=" + tn2, "tp2p1=" + tp2 + "+" + tp1,
                   "tp1n1=" + tp1 + "+" + tn1, "tn1n2=" + tn1 + "+" + tn2]
        if index == 0 {
            out.append("first")
        } else if let f = tokens[index].unicodeScalars.first, Py.isUpper(String(f)) {
            out.append("cap")
        }
        out += ["p1=" + p1.lowercased(), "p2=" + p2.lowercased(), "n1=" + n1.lowercased(), "n2=" + n2.lowercased()]
        let target = tokens[index].lowercased()
        let lo = max(0, index - window), hi = min(tokens.count, index + window + 1)
        var nearby = Set(tokens[lo..<hi].filter(startsAlpha).map { $0.lowercased() })
        nearby.remove(target)
        out += nearby.sorted(by: Py.codePointLess).map { "w=" + $0 }
        return out
    }

    static func shared(_ names: [String]) -> [String] {
        names.filter { $0.hasPrefix("t") || $0 == "first" || $0 == "cap" }
    }

    static func sentenceOf(_ tokens: [String], _ index: Int) -> ([String], Int) {
        var start = index
        while start > 0 && !sentenceEnd.contains(tokens[start - 1]) { start -= 1 }
        var end = index
        while end < tokens.count && !sentenceEnd.contains(tokens[end]) { end += 1 }
        return (Array(tokens[start..<min(end + 1, tokens.count)]), index - start)
    }

    static func left(_ tokens: [String], _ index: Int, _ skip: Set<String>) -> String {
        var position = index - 1
        while position > max(index - 6, -1) {
            let token = tokens[position]
            position -= 1
            if skip.contains(tag(token)) { continue }
            let lower = token.lowercased()
            return lower.hasSuffix("'ll") ? "will" : lower.hasSuffix("'ve") ? "have" : lower
        }
        return "<s>"
    }

    static func holds(_ condition: String, _ words: Set<String>, _ tokens: [String], _ index: Int, _ joined: Bool) -> Bool {
        switch condition {
        case "first": return index == 0
        case "joined": return joined && index > 0 && words.contains(tokens[index - 1].lowercased())
        case "aux": return words.contains(left(tokens, index, skipForAux))
        case "before": return words.contains(left(tokens, index, skipForBefore))
        case "next": return words.contains(index + 1 < tokens.count ? tokens[index + 1].lowercased() : "</s>")
        default:
            let lo = max(0, index - window), hi = min(tokens.count, index + window + 1)
            return tokens[lo..<hi].contains { words.contains($0.lowercased()) }
        }
    }

    func covers(_ word: String) -> Bool {
        words[word] != nil || (word.hasSuffix("s") && pluralBases.contains(word.py(0, -1)))
    }

    /// (phones as text, needs the -s ending) for `tokens[index]`; `joined`: a hyphen joins it to the word before.
    func pronounce(_ word: String, _ tokens: [String], _ index: Int, _ joined: Bool) -> (String, Bool) {
        if words[word] != nil { return (choose(word, tokens, index, joined).phones, false) }
        let base = word.py(0, -1)
        let entry = words[base]!
        if let adjective = entry.senses.first(where: { $0.role == "n" }), adjective.id == "adj",
           let verb = entry.senses.first(where: { $0.role == "v" }) {
            return (verb.phones, true)
        }
        return (choose(base, tokens, index, joined).phones, true)
    }

    func scores(_ word: String, _ tokens: [String], _ index: Int) -> [Double] {
        let entry = words[word]!
        let (sentence, position) = Self.sentenceOf(tokens, index)
        let names = Self.features(sentence, position)
        switch entry.model {
        case .nounVerb(let bias, let weights):
            var verb = pooledBias + Self.shared(names).reduce(0.0) { $0 + (pooledWeights[$1] ?? 0.0) }
            verb += bias + names.reduce(0.0) { $0 + (weights[$1] ?? 0.0) }
            return entry.senses.map { $0.role == "v" ? verb : -verb }
        case .senses(let bias, let weights):
            return zip(bias, weights).map { b, w in b + names.reduce(0.0) { $0 + (w[$1] ?? 0.0) } }
        }
    }

    func choose(_ word: String, _ tokens: [String], _ index: Int, _ joined: Bool) -> Sense {
        let entry = words[word]!
        let (sentence, position) = Self.sentenceOf(tokens, index)
        for rule in rules[word] ?? [] where rule.conditions.allSatisfy({ Self.holds($0.name, $0.words, sentence, position, joined) }) {
            if let s = entry.senses.first(where: { $0.id == rule.sense }) { return s }
        }
        let s = scores(word, tokens, index)
        var best = 0
        for i in s.indices where s[i] > s[best] { best = i }
        return entry.senses[best]
    }
}
