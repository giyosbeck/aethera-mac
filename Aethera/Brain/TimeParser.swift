import Foundation

/// Turns spoken durations ("10 min", "пять минут", "полчаса") into seconds for timers. RU + EN, deterministic — no
/// model.
enum TimeParser {
    private static let numberWords: [String: Int] = [
        "one": 1, "a": 1, "an": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty five": 45,
        "один": 1, "одну": 1, "одна": 1, "два": 2, "две": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6,
        "семь": 7, "восемь": 8, "девять": 9, "десять": 10, "пятнадцать": 15, "двадцать": 20, "тридцать": 30,
        "полчаса": 30, "сорок пять": 45,
    ]

    /// Seconds in a duration like "10 min", "1 h 20 min", "1.5 hours", "пять минут", "полчаса". Nil when a unit or the
    /// number is missing or not understood: "1 hour 20 min" ran for an hour, and so did "полтора часа" (2026-12-15).
    static func duration(_ raw: String) -> TimeInterval? {
        let s = normalized(raw)
        if s.range(of: #"^(for |на )?(полчаса|(an? )?half( an?)? hour)$"#, options: .regularExpression) != nil { return 1800 }
        let parts = s.matches(of: #/(\d+(?:[.,]\d+)?)[\s-]*(h|hr|hrs|hours?|ч|час\p{L}*|m|min|mins|minutes?|мин|минут\p{L}*|s|sec|secs|seconds?|сек|секунд\p{L}*)\b/#)
        if !parts.isEmpty {
            return parts.reduce(0) { $0 + (Double($1.output.1.replacing(",", with: ".")) ?? 0) * unit($1.output.2) }
        }
        guard let m = s.wholeMatch(of: #/(?:for |на )?(?:(.+) )?(hours?|час\p{L}*|min|minutes?|минут\p{L}*|sec|seconds?|секунд\p{L}*)/#) else { return nil }
        guard let word = m.output.1 else { return unit(m.output.2) }  // "на минуту"
        return numberWords[String(word)].map { Double($0) * unit(m.output.2) }
    }

    private static func unit(_ word: Substring) -> TimeInterval {
        switch word.first { case "h", "ч": 3600; case "m", "м": 60; default: 1 }
    }

    private static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }
}
