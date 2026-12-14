// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/symbols.py and clean.py.
import Foundation

/// The 61-symbol inventory of tiny-voca-ru: one token per IPA phone, stress as a parallel 0/1/2 feature.
/// The order is the checkpoint's contract (`symbols` in models/tiny-voca-ru/model.json).
enum RuSymbols {
    static let pad = "<pad>", bos = "<bos>", eos = "<eos>", sp = "<sp>", unk = "<unk>"
    static let specials = [pad, bos, eos, sp, unk]
    static let punctuation = [",", ".", "?", "!", ";", ":", "\"", "'", "(", ")", "—", "…"]
    static let consonants = ["p", "pʲ", "b", "bʲ", "t", "tʲ", "d", "dʲ", "k", "kʲ", "ɡ", "ɡʲ",
                             "f", "fʲ", "v", "vʲ", "s", "sʲ", "z", "zʲ",
                             "ʂ", "ʐ", "ɕ", "x", "xʲ", "ts", "tɕ",
                             "m", "mʲ", "n", "nʲ", "l", "lʲ", "r", "rʲ", "j"]
    static let vowels = ["a", "o", "e", "i", "u", "ɨ", "ɐ", "ə"]
    static let phones = consonants + vowels
    static let symbols = specials + punctuation + phones
    static let symbolToID: [String: Int] = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { ($1, $0) })
    static let phoneSet = Set(phones)
    static let vowelSet = Set(vowels)
    static let punctuationSet = Set(punctuation)

    /// Paired hard/soft consonants (ж ш ц always hard; ч щ й always soft).
    static let soft: [String: String] = Dictionary(uniqueKeysWithValues:
        ["p", "b", "t", "d", "k", "ɡ", "f", "v", "s", "z", "x", "m", "n", "l", "r"].map { ($0, $0 + "ʲ") })
    static let voiceless: Set<String> = ["p", "pʲ", "t", "tʲ", "k", "kʲ", "f", "fʲ", "s", "sʲ", "ʂ", "ɕ", "x", "xʲ",
                                         "ts", "tɕ"]
    /// х, ц, ч, щ have no voiced partner in the inventory and stay voiceless.
    static let voicedPartner: [String: String] = ["p": "b", "pʲ": "bʲ", "t": "d", "tʲ": "dʲ", "k": "ɡ", "kʲ": "ɡʲ",
                                                  "f": "v", "fʲ": "vʲ", "s": "z", "sʲ": "zʲ", "ʂ": "ʐ"]
    static let voicelessPartner: [String: String] = Dictionary(uniqueKeysWithValues: voicedPartner.map { ($1, $0) })
    static let obstruents: Set<String> = voiceless.union(voicelessPartner.keys)
}

/// Unicode clean-up and stress-mark canonicalisation (U+0301 → "+"), clean.py.
enum RuClean {
    static let letter = "а-яёА-ЯЁ"
    static let vowels = "аеёиоуыэюяАЕЁИОУЫЭЮЯ"
    static let quotes: [UInt32: String] = [
        0xAB: "\"", 0xBB: "\"", 0x201E: "\"", 0x201C: "\"", 0x201D: "\"", 0x201F: "\"",
        0x2018: "'", 0x2019: "'", 0x201A: "'", 0x201B: "'", 0x60: "'", 0xB4: "'",
        0x5B: "(", 0x5D: ")", 0x7B: "(", 0x7D: ")",
        0x2212: "-", 0x2010: "-", 0x2011: "-", 0x2012: "–", 0x2015: "—",
        0xA0: " ", 0x2009: " ", 0x202F: " ", 0x2007: " ",
        0x2103: "°C", 0xBC: "1/4", 0xBD: "1/2", 0xBE: "3/4", 0x2153: "1/3", 0x2154: "2/3",
    ]
    /// `"".join(re.escape(p) for p in PUNCTUATION)`.
    static let punctuationClass = RuSymbols.punctuation.map(PyRegex.escape).joined()
    static let spokenSigns = "%$€₽£¥₴@&=№§°×~≈^"

    private static let accent = RuRegex("([\(vowels)])[\\u0301\\u0300]")
    private static let latinAccented = RuRegex("[\\u00c0-\\u024f]")
    private static let combining = RuRegex("[\\u0300-\\u036f]")
    private static let dots = RuRegex(#"\.{3,}"#)
    private static let unspokenRe = RuRegex(#"\S*(?:[0-9A-Za-z"# + PyRegex.escape(spokenSigns) + #"]|\+(?![\#(vowels)]))\S*"#)
    private static let dashes = RuRegex(#"-{2,}|–"#)
    private static let hyphen = RuRegex(#"(?<![\#(letter)+])-|-(?![\#(letter)+])"#)
    private static let stray = RuRegex(#"[^\s\#(letter)+\-\#(punctuationClass)]"#)
    private static let dashBefore = RuRegex(#"(?<=\S)—"#)
    private static let dashAfter = RuRegex(#"—(?=\S)"#)
    private static let markDots = RuRegex(#"(?<=[?!])\.\.(?!\.)"#)
    private static let twoDots = RuRegex(#"(?<!\.)\.\.(?!\.)"#)
    private static let spaces = RuRegex(#"\s+"#)

    /// Normalise Unicode, quotes, dashes, spaces, ellipsis and combining acute accents.
    static func unify(_ text: String) -> String {
        var mapped = ""
        for c in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if let to = quotes[c.value] { mapped += to } else { mapped.unicodeScalars.append(c) }
        }
        var t = accent.sub(mapped, template: "+\\1")   // за́мок -> з+амок
        t = latinAccented.sub(t) { m in   // café -> cafe
            RuText.string(m.g(0).decomposedStringWithCanonicalMapping.unicodeScalars.prefix(1))
        }
        t = combining.sub(t, template: "")
        return dots.sub(t, template: "…")
    }

    /// Whitespace-delimited tokens that still need the normaliser.
    static func unspoken(_ text: String) -> [String] { unspokenRe.findall(text) }

    /// Normalise dashes, hyphens, stray symbols and whitespace.
    static func tidy(_ text: String) -> String {
        var t = dashes.sub(text, template: "—")
        t = hyphen.sub(t, template: " — ")   // non-word hyphen -> dash
        t = stray.sub(t, template: " ")
        t = dashBefore.sub(t, template: " —")
        t = dashAfter.sub(t, template: "— ")
        t = markDots.sub(t, template: "")
        t = twoDots.sub(t, template: ".")
        return Py.strip(spaces.sub(t, template: " "))
    }

    /// Clean already-normalised text; throw `notNormalized` on digits, Latin letters or signs.
    static func clean(_ text: String) throws -> String {
        let t = unify(text)
        let found = unspoken(t)
        if !found.isEmpty { throw RussianFrontendError.notNormalized(found.joined(separator: " ")) }
        return tidy(t)
    }
}

/// Failures with Python's meaning: `notNormalized` (clean.NotNormalized), `emptyText` (phonemize's ValueError),
/// `unreadable` (the normaliser raised — IndexError/KeyError on numbers Python cannot say), `tooLong` (one word over
/// the model's limit), `badData` (the data files). Nothing to say is `DizioneError.nothingToPronounce`.
enum RussianFrontendError: Error, Equatable {
    case notNormalized(String)
    case emptyText
    case unreadable(String)
    case tooLong(String)
    case badData(String)
}
