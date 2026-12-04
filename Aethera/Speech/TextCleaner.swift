import Foundation

/// "Light" dictation clean-up without an LLM: removes hesitation sounds and fixes spacing/capitalisation.
/// Deliberately conservative — words like "ну" or "типа" can carry meaning in Russian, so only pure
/// hesitation sounds are removed. LLM polishing comes later (F2) and is optional.
enum TextCleaner {
    /// Standalone hesitation tokens in EN and RU (any repetition of the vowel/consonant, e.g. "ээээ", "uhhh").
    private static let fillers = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}])(u+h+m*|u+m+|e+r+m*|h+m+|m+h*m+|э+|э+м+|м+м+|а+м+|о{2,}|а{2,}|o{2,}h*|a{2,}h*)(?![\p{L}\p{N}])[,.…!]?"#
    )
    private static let spacesBeforePunct = try! NSRegularExpression(pattern: #"\s+([,.!?;:…])"#)
    private static let multiSpace = try! NSRegularExpression(pattern: #"\s{2,}"#)
    private static let leadingPunct = try! NSRegularExpression(pattern: #"^[\s,.;:…]+"#)

    static func clean(_ text: String) -> String {
        var s = replace(fillers, in: text, with: "")
        s = replace(spacesBeforePunct, in: s, with: "$1")
        s = replace(multiSpace, in: s, with: " ")
        s = replace(leadingPunct, in: s, with: "")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    private static func replace(_ re: NSRegularExpression, in s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}
