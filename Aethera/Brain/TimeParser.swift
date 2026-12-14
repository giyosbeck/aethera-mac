import Foundation

/// Turns spoken durations ("10 min", "пять минут", "полчаса") into seconds for timers. RU + EN, deterministic — no
/// model.
enum TimeParser {
    private static let numberWords: [String: Int] = [
        "one": 1, "a": 1, "an": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty five": 45, "half": 30,
        "один": 1, "одну": 1, "одна": 1, "два": 2, "две": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6,
        "семь": 7, "восемь": 8, "девять": 9, "десять": 10, "пятнадцать": 15, "двадцать": 20, "тридцать": 30,
        "полчаса": 30, "сорок пять": 45,
    ]

    /// Seconds in a duration like "10 min", "30 sec", "1 hour", "пять минут", "полчаса". Nil if no unit found.
    static func duration(_ raw: String) -> TimeInterval? {
        let s = normalized(raw)
        if s.contains("полчаса") || s.contains("half an hour") { return 1800 }
        let unit: TimeInterval
        if s.range(of: #"(sec|секунд|сек\b)"#, options: .regularExpression) != nil { unit = 1 }
        else if s.range(of: #"(hour|час)"#, options: .regularExpression) != nil { unit = 3600 }
        else if s.range(of: #"(min|минут|мин\b)"#, options: .regularExpression) != nil { unit = 60 }
        else { return nil }
        return Double(firstNumber(in: s) ?? 1) * unit
    }

    private static func firstNumber(in s: String) -> Int? {
        if let r = s.range(of: #"\d+"#, options: .regularExpression) { return Int(s[r]) }
        for (word, n) in numberWords.sorted(by: { $0.key.count > $1.key.count })
        where s.range(of: "\\b\(word)\\b", options: .regularExpression) != nil {
            return n
        }
        return nil
    }

    private static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }
}
