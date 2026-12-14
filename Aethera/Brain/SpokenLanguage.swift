import Foundation

/// Language of what the user said — decides the reply language and voice. Uzbek (since 2026-12-15) is spoken by its
/// own voice; `detect` never returns it — `UzbekText` decides what is Uzbek.
enum SpokenLanguage: String, Sendable, Codable {
    case english, russian, uzbek

    /// Russian if Cyrillic letters dominate; mixed "Напомни про meeting" counts as Russian.
    static func detect(_ text: String) -> SpokenLanguage {
        var cyr = 0, lat = 0
        for s in text.unicodeScalars {
            switch s.value {
            case 0x0400...0x04FF: cyr += 1
            case 0x41...0x5A, 0x61...0x7A: lat += 1
            default: break
            }
        }
        return cyr >= lat && cyr > 0 ? .russian : .english
    }

    /// Reply language inside a conversation. Short utterances keep the conversation's language: Parakeet sometimes
    /// wrote the owner's English "Okay, bye" as "Окей, бай", which flipped the reply to Russian (2026-11-12).
    static func resolve(_ text: String, session: SpokenLanguage?) -> SpokenLanguage {
        let words = text.split(whereSeparator: { $0 == " " }).count
        if let session, words <= 3 { return session }
        return detect(text)
    }

    /// The language's name in prompts to the AI ("Answer in …"); Uzbek in the Latin letters its voice reads.
    var promptName: String {
        switch self {
        case .english: "English"
        case .russian: "Russian"
        case .uzbek: "Uzbek (Latin letters, with oʻ and gʻ)"
        }
    }

    /// Dates and clock times as this language writes them.
    var locale: Locale {
        switch self {
        case .english: Locale(identifier: "en_GB")
        case .russian: Locale(identifier: "ru_RU")
        case .uzbek: Locale(identifier: "uz_Latn_UZ")
        }
    }

    var bcp47: String {
        switch self {
        case .english: "en-GB"
        case .russian: "ru-RU"
        case .uzbek: "uz-UZ"
        }
    }
}

/// The wake phrase as Parakeet heard it: "Aethera" since 2026-11-14 (owner: "not Aethera — call it by the project's
/// name"). Spellings measured: English-style "Ethera" comes out clean (12 of 12 synthetic takes); the owner's own
/// "Ay-se-ra" (Kotib wrote "aysira") comes out as "Айсера", "Айтира", "Isera", even split in two ("A Syrah",
/// "И Сера", "I se…") — so two-word forms count at the very start. Since the wake word went (2026-12-14) it only
/// takes the name off the front of what was said in a conversation ("Aethera, open YouTube" → "open YouTube").
enum WakePhrase {
    /// Longer spellings first so the alternation never stops at a prefix.
    /// "ethereum" / "Айср": how Parakeet wrote the owner's bare "Aethera" live (2026-11-14 logs) — only "Hey Aethera"
    /// woke it before these.
    private static let name = #"(aetheras|aethera|aithera|aythera|ethereum|etherium|etherra|ethera|ethira|aysera|aysira|aisera|aisira|aitera|aitira|aytera|aytira|eysera|isera|isira|айсера|айсира|айзера|айсер|айср|этериум|эфириум|айтера|айтира|эйсера|эйтера|аэтера|исера|исира|этера|этира|эфера)"#
    /// The name broken in two by the recogniser ("I sera", "A Syrah", "И сера") — only where a sentence rarely starts
    /// so; "I searched…" and "a terabyte" don't match (whole second word only).
    private static let split = #"((i|a|ai|ay|и|а|ай)[\s-]+(syrah|sera|sira|tira|tera|thera|сера|сира|тира|тера))"#
    private static let anyName = "(" + name + "|" + split + ")"
    private static let lead = #"((hey|hello|hi|ok|okay|okej|okey|salom|salam|эй|привет|хей|окей|салом|салам)[\s,]+)?"#
    private static let stripRE = try! NSRegularExpression(
        pattern: "^\\s*" + lead + anyName + #"[\s,.!?:;—-]*"#, options: [.caseInsensitive]
    )
    private static let headRE = try! NSRegularExpression(pattern: "^\\s*" + lead + anyName + #"\b"#,
                                                         options: [.caseInsensitive])

    /// Parakeet sometimes wrote his name with accents ("Aísérá", voice lesson 2026-11-14): Latin accents go,
    /// Cyrillic stays exactly as it is (ё, й, ҳ untouched).
    static func folded(_ text: String) -> String {
        text.applyingTransform(StringTransform(rawValue: "Latin-ASCII"), reverse: false) ?? text
    }

    /// "Aethera, open YouTube" → "open YouTube".
    static func strip(_ text: String) -> String {
        let t = folded(text)
        let r = NSRange(t.startIndex..., in: t)
        if headRE.firstMatch(in: t, range: r) != nil {
            return stripRE.stringByReplacingMatches(in: t, range: r, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the utterance STARTS with Aethera's name (optionally after "hey/hello/эй/привет").
    /// Only the start counts — "I watched Iron Man, Aethera was great" is not said to Aethera.
    static func startsWithWake(_ text: String) -> Bool {
        let t = folded(text)
        return headRE.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }
}
