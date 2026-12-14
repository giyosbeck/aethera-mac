import Foundation

/// Uzbek number words → digits, before the model reads the request ("soat oltida" was read as "at 11"). Handles
/// tens + ones ("o'n yetti" → 17, "yigirma uch" → 23) with the case ending kept on ("oltida" → "6da").
enum UzbekNumbers {
    private static let ones = ["bir": 1, "ikki": 2, "uch": 3, "to'rt": 4, "besh": 5, "olti": 6, "yetti": 7, "sakkiz": 8,
                               "to'qqiz": 9]
    private static let tens = ["o'n": 10, "yigirma": 20, "o'ttiz": 30, "qirq": 40, "ellik": 50, "oltmish": 60,
                               "yetmish": 70, "sakson": 80, "to'qson": 90]
    /// Endings a number word takes in speech: -da (at), -ga, -ni, -ta, -dan, -lik, -inchi, -chi.
    private static let endings = ["", "da", "ga", "ni", "ta", "dan", "lik", "inchi", "nchi", "chi", "ning"]

    nonisolated static func digits(in text: String) -> String {
        let norm = text.replacingOccurrences(of: #"[ʻʼ’‘`´]"#, with: "'", options: .regularExpression)
        var out: [String] = []
        var pendingTens: (value: Int, word: String)?
        for word in norm.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
            let lower = word.lowercased()
            let core = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:"))
            let tail = String(lower.dropFirst(core.count))
            if let (n, ending) = parse(core, in: ones) {
                if let t = pendingTens { out.append("\(t.value + n)\(ending)\(tail)"); pendingTens = nil }
                else { out.append("\(n)\(ending)\(tail)") }
                continue
            }
            if let t = pendingTens { out.append("\(t.value)"); pendingTens = nil }
            if let (n, ending) = parse(core, in: tens) {
                if ending.isEmpty, tail.isEmpty { pendingTens = (n, word); continue }  // "o'n" may take "besh" next
                out.append("\(n)\(ending)\(tail)")
                continue
            }
            out.append(word)
        }
        if let t = pendingTens { out.append("\(t.value)") }
        return out.joined(separator: " ")
    }

    private static func parse(_ word: String, in table: [String: Int]) -> (Int, String)? {
        for (stem, n) in table where word.hasPrefix(stem) {
            let ending = String(word.dropFirst(stem.count))
            if endings.contains(ending) || (ending.hasPrefix("i") && endings.contains(String(ending.dropFirst()))) {
                return (n, ending)
            }
        }
        return nil
    }
}
