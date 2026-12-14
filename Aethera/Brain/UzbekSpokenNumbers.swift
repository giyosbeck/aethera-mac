import Foundation

/// The other way round from `digits(in:)`: digits in an Uzbek reply as the words Gapiring reads (it reads no digits
/// itself) — numbers, times, percentages, ordinals ("15-dekabr"), ranges, decimals, counters ("3 ta") and the case
/// endings written after a number ("14:30 da" → "o'n to'rt o'ttizda", "87%ga" → "sakson yetti foizga"). An ending is
/// glued on only from the list below — never by guessing at letters, which is how a research helper once read 14 as
/// «o'n to'ru».
extension UzbekNumbers {
    private static let wordOnes = ["nol", "bir", "ikki", "uch", "to'rt", "besh", "olti", "yetti", "sakkiz", "to'qqiz"]
    private static let wordTens = ["", "o'n", "yigirma", "o'ttiz", "qirq", "ellik", "oltmish", "yetmish", "sakson", "to'qson"]
    private static let wordScales: [(Int, String)] = [(1_000_000_000_000, "trillion"), (1_000_000_000, "milliard"),
                                                  (1_000_000, "million"), (1_000, "ming")]
    /// Case endings and counters written after a number, longest first so "dan" is not read as "da" + "n".
    private static let spokenEndings = ["lardan", "larda", "gacha", "ning", "dagi", "dan", "lar", "lik", "da", "ga", "ni", "ta"]
    private static let spokenEnding = "(?:\\s?-?(" + spokenEndings.joined(separator: "|") + ")(?![\\p{L}'ʻʼ’]))?"
    /// A number: grouped thousands (1 500 000, 1,500,000) or digits with at most one decimal part.
    private static let spokenNumber = "[1-9]\\d{0,2}(?:[ \u{00A0}\u{202F}.,]\\d{3})+(?![\\d.,])|\\d+(?:[.,]\\d+)?"

    /// Every number in `text` in words; text without digits comes back as it was.
    static func spoken(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.numericType == .decimal }) else { return text }
        var t = text
        // 14:00–15:30 → "o'n to'rtdan o'n besh o'ttizgacha"
        t = replace(t, "(?<!\\d)(\\d{1,2}):(\\d{2})\\s?[-–—]\\s?(\\d{1,2}):(\\d{2})(?!\\d)") { m in
            attach(time(m[1], m[2]), "dan") + " " + attach(time(m[3], m[4]), "gacha")
        }
        t = replace(t, "(?<!\\d)(\\d{1,2}):(\\d{2})(?!\\d)" + spokenEnding) { m in attach(time(m[1], m[2]), m[3]) }
        t = replace(t, "(?<![\\d.,])(\\d+(?:[.,]\\d+)?)\\s?%" + spokenEnding) { m in attach(decimal(m[1]) + " foiz", m[2]) }
        // 15-dekabr, 2-qavat, 2026-yil: an ordinal before a word — not before an ending ("5-da" is "beshda")
        let notEnding = "(?!(?:" + spokenEndings.joined(separator: "|") + ")(?![\\p{L}'ʻʼ’]))"
        t = replace(t, "(?<![\\d.,])(\\d+)-" + notEnding + "(?=\\p{L})") { m in ordinal(Int(m[1]) ?? 0) + " " }
        // 3-4 kun → uch-to'rt kun
        t = replace(t, "(?<![\\d.,:])(\\d{1,4})\\s?[-–]\\s?(\\d{1,4})(?![\\d.,:])" + spokenEnding) { m in
            words(Int(m[1]) ?? 0) + "-" + attach(words(Int(m[2]) ?? 0), m[3])
        }
        // 1 500 000 so'm, 2,5, -5, +18
        t = replace(t, "(?<![\\d\\p{L}])([+−-]?)(" + spokenNumber + ")" + spokenEnding) { m in
            let sign = m[1] == "+" ? "plus " : (m[1].isEmpty ? "" : "minus ")
            return sign + attach(decimal(m[2]), m[3])
        }
        return t
    }

    /// 0...999 999 999 999 999 in words: "bir" falls away before "yuz" and before a lone "ming" (1100 = "ming yuz").
    static func words(_ n: Int) -> String {
        if n == 0 { return "nol" }
        if n < 0 { return "minus " + words(-n) }
        if n >= 1_000_000_000_000_000 { return String(n).compactMap { $0.wholeNumberValue.map { wordOnes[$0] } }.joined(separator: " ") }
        var parts: [String] = [], rest = n
        for (scale, name) in wordScales where rest >= scale {
            let count = rest / scale
            parts.append(count == 1 && scale == 1_000 ? name : below1000(count) + " " + name)
            rest %= scale
        }
        if rest > 0 { parts.append(below1000(rest)) }
        return parts.joined(separator: " ")
    }

    private static func below1000(_ n: Int) -> String {
        var parts: [String] = []
        if n >= 100 { parts.append(n / 100 == 1 ? "yuz" : wordOnes[n / 100] + " yuz") }
        if n % 100 >= 10 { parts.append(wordTens[n % 100 / 10]) }
        if n % 10 > 0 { parts.append(wordOnes[n % 10]) }
        return parts.joined(separator: " ")
    }

    /// 1 → birinchi, 2 → ikkinchi, 20 → yigirmanchi, 2026 → ikki ming yigirma oltinchi.
    static func ordinal(_ n: Int) -> String {
        let w = words(n)
        return w + (endsWithVowel(w) ? "nchi" : "inchi")
    }

    /// "14", "30" → "o'n to'rt o'ttiz"; whole hours drop ":00"; 14:05 → "o'n to'rt nol besh".
    private static func time(_ h: String, _ m: String) -> String {
        let hour = Int(h) ?? 0, minute = Int(m) ?? 0
        if minute == 0 { return words(hour) }
        return words(hour) + " " + (minute < 10 ? "nol " : "") + words(minute)
    }

    /// "2,5" → "ikki yarim"; "3,14" → "uch butun yuzdan o'n to'rt"; "1,500" and "1 500 000" are grouped thousands.
    private static func decimal(_ s: String) -> String {
        let parts = s.split(whereSeparator: { !$0.isNumber }).map(String.init)
        guard parts.count == 2, let whole = Int(parts[0]), let fraction = Int(parts[1]) else {
            return words(Int(parts.joined()) ?? 0)
        }
        if parts[1] == "5" { return words(whole) + " yarim" }
        // 0.125 is "nol butun mingdan bir yuz yigirma besh", not 125 (review 2026-12-15); longer fractions digit by digit.
        guard parts[1].count <= 3 else {
            return words(whole) + " butun " + parts[1].map { words(Int(String($0)) ?? 0) }.joined(separator: " ")
        }
        let denominator = ["o'ndan", "yuzdan", "mingdan"][parts[1].count - 1]
        return words(whole) + " butun " + denominator + " " + words(fraction)
    }

    /// Glues an ending on: -ga after k/q becomes -ka/-qa (ellikka, qirqqa); "ta" makes counters (bitta, ikkita).
    static func attach(_ words: String, _ suffix: String) -> String {
        guard !suffix.isEmpty, let last = words.last else { return words }
        if suffix == "ta" {
            if words == "bir" || words.hasSuffix(" bir") { return String(words.dropLast(3)) + "bitta" }
            return words + "ta"
        }
        if suffix.hasPrefix("g"), last == "k" || last == "q" { return words + String(last) + suffix.dropFirst() }
        return words + suffix
    }

    private static func endsWithVowel(_ w: String) -> Bool { w.last.map { "aeiou".contains($0) } ?? false }

    /// Replaces every match of `pattern`; `make` gets the groups (an unmatched group is "").
    private static func replace(_ text: String, _ pattern: String, _ make: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += make(groups)
            last = NSMaxRange(m.range)
        }
        return out + ns.substring(from: last)
    }
}
