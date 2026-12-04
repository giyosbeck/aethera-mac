// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (the regular expressions, written as in Python).
import Foundation

/// Every pattern of the normaliser, compiled once. They are the Python patterns verbatim (PyRegex translates the
/// few constructs ICU reads differently); `grouped` is rewritten without Python's conditional group.
enum DZP {
    static func r(_ p: String, _ ignoreCase: Bool = false) -> PyRegex { PyRegex.make(p, ignoreCase: ignoreCase) }
    static let S = DZ.spell, E = DZ.end, IS = DZ.isMark

    static let sign = #"[<>+*/^≤≥≠≈×÷±]"#
    static let spacedSign = #" [<>+*≤≥≠≈×÷±] "#
    static let noPhrase = #"(?![\w'’-]|\s+(?!(?:and|or|then|if|when|where|while|for|is|are|was|but|so|in|to)\b)[A-Za-z])"#

    static let compared = r(#"(?P<gap>[ \t]?)(?P<sign>>=|<=|!=|[<>≥≤≠])(?P=gap)"#)
    static let valueBefore = r(#"(?:(?<![\w.,])\d[\d.,]*%?|(?<![\w'’.-])[A-Za-z]|[)\]])$"#)
    static let valueAfter = r(#"(?:[-+]?[$£€¥₹]?\d[\d.,]*%?(?!\w)|\.\d|[A-Za-z](?![\w'’])|[(\[])"#)
    static let letterPlaces: [PyRegex] = [
        #"(?<![\w'’.-])(?P<letter>[Aakur])(?="# + IS + #"?\s?[<>!=]?=)"#,
        #"[<>!=]?=\s?(?P<letter>[Aakur])"# + noPhrase,
        #"(?<![\w'’.-])(?P<letter>[Aakur])(?="# + IS + "?" + sign + #"(?:[\w($]|\.\d))"#,
        #"(?<=[\w)"# + IS + "]" + sign + #")(?<![Ww]/)(?P<letter>[Aakur])(?![\w'’-])"#,
        #"(?<![\w'’.-])(?P<letter>[Aakur])(?="# + IS + "?" + spacedSign + #"(?:[A-Za-z]|\d[\d.,]*)(?![\w'’]))"#,
        #"(?<![\w'’.])(?:[A-Za-z]|\d[\d.,]*)"# + IS + "?" + spacedSign + #"(?P<letter>[Aakur])"# + noPhrase,
        #"(?<=\()(?P<letter>[Aakur])(?=\)|, )"#,
        #"(?<=, )(?P<letter>[Aakur])(?=\))"#,
        #"(?:(?<=\s)|^)(?P<letter>[akur])(?=\)\s)"#,
    ].map { r($0) }
    static let angles = r(#"(?<![\w)"# + E + IS + #"])<[A-Za-z0-9/!?][^<>(){}+*;|\n]*>"#
                          + #"|(?<=[\w"# + E + IS + #"])<[^<>(){}+*;|\n]{1,80}>(?![\w$])"#
                          + #"|</?[A-Za-z][\w-]+/?>"#)
    static let joinedComparison = r(#"(?<=[\w)"# + E + IS + #"])[<>](?=[\w("# + S + #"]|\.\d| minus \d)"#)
    static let figureBefore = r(#"(?<![\w.,])\d[\d.,]*%?$"#)
    static let figureAfter = r(#"(?:\d[\d.,]*%?(?!\w)|\.\d| minus \d)"#)
    static let letterBefore = r(#"(?:(?<![\w'’.])[A-Za-z]|[)"# + E + "])$")
    static let letterAfter = r(#"(?:[A-Za-z](?![\w'’])|[("# + S + "])")
    static let emoji = r("[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{1F1E6}-\u{1F1FF}\u{2190}-\u{21FF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}\u{20E3}]+")
    static let emoticon = r(#"(?<![A-Za-z0-9])(?:[:;=]['^-]?[DPpOo3|/\\*\]\[}{><]+|[)(\]\[][-^']?[:;=]|<3+|</3|\^_?\^|-_-|[oO]_[oO]|>_<|T_T|\\o/|:'[()])(?![A-Za-z0-9])"#
                            + #"|[:;]['^-]?[)(]+"#
                            + #"|(?<![A-Za-z0-9)])=['^-]?[)(]+|=['^-]?[)(]+(?![A-Za-z0-9(.$-])"#
                            + #"|(?<=[A-Za-z]{2})<3+(?![.,]?\d)"#)
    static let amount = #"(?P<whole>\d{1,3}(?:,\d{3})+|\d+)(?:\.(?P<fraction>\d+))?"#
    static let money = r(#"(?:(?<![\w.])(?P<minus>-)\s?)?(?P<symbol>[$£€¥₹]|(?<![A-Za-z])(?:"# + DZ.currencyCodes
                         + #")(?![A-Za-z]))\s?(?P<inner>-)?"# + amount
                         + #"(?:\s?(?P<scale>thousand|million|billion|trillion|bn|[kKmMbB])(?![A-Za-z]))?"#)
    static let signAfter = #"[$£€¥₹](?![\w$£€¥₹])|(?:"# + DZ.currencyCodes + #")(?![A-Za-z])"#
    static let moneyAfter = r(#"(?:(?<![\w.])(?P<minus>-)\s?)?(?<![\w.,^])"#
                              + #"(?P<whole>\d{1,3}(?:,\d{3})+|[1-9]\d{0,2}(?: \d{3})+|\d+)(?:\.(?P<fraction>\d+))?"#
                              + #"\s?(?P<symbol>"# + signAfter + ")")
    static let rangeBeforeSign = r(#"(?<![\w.,-])(\d[\d,]*(?:\.\d+)?)-(?=\d[\d,]*(?:\.\d+)?\s?(?:"# + signAfter + "))")
    static let continental = r(#"(?<![\w.,])([1-9]\d{0,2}(?:\.\d{3})+),(\d{1,2})(?!\d|[.,]\d)"#)
    static let commaAfterSign = r(#"((?:[$£€¥₹]|(?<![A-Za-z])(?:"# + DZ.currencyCodes + #"))\s?-?\d+),(\d{1,2})(?!\d|[.,]\d)"#)
    static let commaBeforeSign = r(#"(?<![\w.,])(\d+),(\d{1,2})(?=\s?(?:%|"# + signAfter + "))")
    static let formulaEnd = r(#"(?<![\w$])(?<!\d\s)\$(?:(?=[^\s\d$.,;:!?)])[^$\n]{0,80}"#
                              + #"|(?=\d)[^$\n]{0,80}[=^_\\{}+*/<>][^$\n]{0,80}"#
                              + #"|(?=\s)[^$\n]{0,80}[=^_\\{}+*<>][^$\n]{0,80})\d\s?\$(?![\w$])"#)
    static let vulgar = r(#"(?<![\d.,/])(?:(\d+)\s?)?([½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅐⅛⅜⅝⅞⅑⅒])"#)
    static let address = r(#"(?P<url>(?:https?://|www\.)[^\s<>\"']+)"#
                           + #"|(?P<mail>[\w.+-]+@[\w-]+(?:\.[\w-]+)+)"#
                           + #"|(?P<file>(?<![\w@./-])(?P<folder>/?(?:[\w~-]+/)+)?(?P<stem>[\w-]+(?:\.[\w-]+)*)\.(?P<ending>[A-Za-z][A-Za-z0-9]{0,9})"#
                           + #"(?![\w-])(?P<path>/[^\s<>\"']*)?)"#)
    static let dayRange = r(#"\b("# + DZ.dayPattern + "|" + DZ.monthPattern + #")\b(\.?)\s?[-–]\s?("# + DZ.dayPattern + "|"
                            + DZ.monthPattern + #")\b(\.?)"#)
    static let ratio = r(#"(?<![\d:.,])(\d{1,3}):(\d{1,3}(?:,\d{3})+|\d+)(?![\d:]|[.,]\d)"#)
    static let code = r(#"(?<![\w.,/-])(#)?([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)(?![\w-]|[.,]\d)"#)
    static let slashed = r(#"(?<![\w.,/-])(\d+(?:/\d+){2,})(?![\w/]|[.,]\d)"#)
    static let groupCore = #"[A-Z0-9]*\d[A-Z0-9]*(?: [A-Z0-9]*\d[A-Z0-9]*)+"#
    /// `(?(lead)…)` written as two alternatives: with a lead (and an optional trail), or without.
    static let grouped = r(#"(?<![\w.,:/#+-])(?P<plus>\+)?(?:(?P<lead>[A-Z]{2}) (?P<core>"# + groupCore
                           + #")(?: (?P<trail>[A-Z]{2})(?![\w]))?|(?P<core2>"# + groupCore + "))"
                           + #"(?![\w]|[.,:/-]\d|\s?[%°])"#)
    static let glued = r(#"(?<![\w'.])(?=[A-Za-z0-9]*[A-Za-z])(?=[A-Za-z0-9]*\d)[A-Za-z0-9]+(?![\w']|\.\d)"#)
    static let accented = r(#"\b("# + DZ.accentDecides.map(\.0).joined(separator: "|") + #")(s?)\b"#, true)
    static let area = r(#"(?<![\w.])(\d[\d,]*(?:\.\d+)?)\s?(km|cm|mm|m|ft|mi|yd|in)([²³])"#)
    static let areaPlain = r(#"(?<![\w.])(\d[\d,]*(?:\.\d+)?)\s?(km|cm|mm|m|ft)([23])(?![\w])"#)

    // rewrite
    static let dashBetweenDigits = r(#"(?<=\d)–(?=\d)"#)
    static let inlineBraces = r(#"([A-Za-z']+)?\{([^{}]*)\}"#)
    static let ellipsis = r(#"\.{3,}"#)
    static let spacedMinusBeforeEquals = r(#"(?<=\d)\s-\s(?=\d[\d.,]*\s?=)"#)
    static let minusBeforeEquals = r(#"(?<![\d.,/-])(\d[\d.,]*)-(?=\d[\d.,]*=)"#)
    static let dashes = r(#"-{2,}|\s-\s"#)
    static let without = r(#"\bw/o\b"#, true)
    static let with = r(#"\bw/(?=\s|$)"#, true)
    static let notApplicable = r(#"\bn/a\b"#, true)
    static let comparisonSign = r(#"[<>≥≤≠]|!="#)
    static let digit = r(#"\d"#)

    // figures
    static let cents = r(#"(?<![\w.])(\d[\d,]*(?:\.\d+)?)\s?¢"#)
    static let clock = #"\d{1,2}:[0-5]\d(?:\s?[AaPp]\.?[Mm]\.?)?|\b\d{1,2}\s?[AaPp]\.?[Mm]\.?"#
    static let clockZone = r("(" + clock + #")\s("# + DZ.zones + #")\b"#)
    static let dotTimeHalfDay = r(#"(?<![\d.,:])(\d{1,2})\.([0-5]\d)(?=\s?[AaPp]\.?[Mm]\b)"#)
    static let dotTimes = r(#"(?<![\d.,:])(\d{1,2})\.(00|15|30|45)(\s?(?:to|until|till|and|[-—])\s?)(\d{1,2})\.(00|15|30|45)(?!\d|\.\d)"#)
    static let clockRange = r("(" + clock + #")\s?[-—]\s?(?=\d{1,2}(?::[0-5]\d|\s?[AaPp]\.?[Mm]\b))"#)
    static let time = r(#"(?<![\d:])(\d{1,2}):([0-5]\d)(?::([0-5]\d))?"# + DZ.halfDay + #"?(?![\d:])"#)
    static let hourHalfDay = r(#"(?<![\d.:,])(\d{1,2})"# + DZ.halfDay + #"(?![A-Za-z])"#)
    static let seenDates = r(#"(?<![\d/.])(\d{1,2})/(\d{1,2})(?:/(?:\d{4}|\d{2}))?(?![\d/])"#)
    static let fullSlashDate = r(#"(?<![\d/])\d{1,2}/\d{1,2}/(?:\d{4}|\d{2})(?![\d/])"#)
    static let isoDate = r(#"(?<![\d-])(\d{4})-(\d{1,2})-(\d{1,2})(?![\d-])"#)
    static let yearSlashDate = r(#"(?<![\d/])(\d{4})/(\d{1,2})/(\d{1,2})(?![\d/])"#)
    static let dotDate = r(#"(?<![\d.])(\d{1,2})\.(\d{1,2})\.(\d{4})(?!\d|\.\d)"#)
    static let slashDate = r(#"(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\d/])"#)
    static let monthDays = r(#"\b("# + DZ.monthPattern + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?\s?[-—]\s?(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?(?![\d:])"#)
    static let daysMonth = r(#"(?<![\d.,/:-])(\d{1,2})(?:st|nd|rd|th)?\s?[-—]\s?(\d{1,2})(?:st|nd|rd|th)?\s+("# + DZ.monthPattern + #")\b(?:,?\s+(\d{4}))?"#)
    static let monthDay = r(#"\b("# + DZ.monthPattern + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?(?![\d:])"#)
    static let dayMonth = r(#"(?<![\d.,/:-])(\d{1,2})(?:st|nd|rd|th)?\s+("# + DZ.monthPattern + #")\b(\.(?=\s+[a-z\d]))?(?:,?\s+(\d{4}))?"#)
    static let phone = r(#"(?<![\d-])(?:\+?(1)[-.\s])?\(?(\d{3})\)?[-.\s](\d{3})[-.\s](\d{4})(?![\d-])"#)
    static let shortPhone = r(#"(?<![\w.,-])(\d{3})-(\d{4})(?![\w-])"#)
    static let version = r(#"(?<![\w.])([vV])?(\d+(?:\.\d+){2,})(?:-(\d+)(?![\w-]|\.\d))?(?![\w])"#)
    static let vVersion = r(#"(?<![\w.])([vV])(\d+)\.(\d{2,3})(?!\d|\.\d|\w)"#)
    static let namedVersion = r(#"\b("# + DZ.versioned + #")(\.?\s(?:(?:from|to)\s)?)(\d+)\.(\d{2,3})(?:(\s(?:to|or|and)\s)(\d+)\.(\d{2,3}))?(?!\d|\.\d|\s?%|\s(?:percent|million|billion)\b)"#, true)
    static let minus = r(#"(?<![\w.])-(?=\d)"#)
    static let by = r(#"(?:(?<=\d)\s?[xX×]|×)\s?(?=\d[\d.,]*\s?(?:"# + DZ.lengths + #")\b)"#)
    static let times = r(#"(?<=\d)\s[xX×]\s(?=\d)"#)
    static let chatForm = r(#"(?<![\w/'])[A-Za-z0-9/]*[0-9/][A-Za-z0-9/]*(?![\w/'])"#)
    static let decades = r(#"(?<![\w.])'?(\d{2}|\d{4})'?s\b"#)
    static let ordinal = r(#"(?<![\w.])(\d+)(?:st|nd|rd|th)\b"#)
    static let resolution = r(#"(?<![\w.])(144|240|360|480|540|576|720|900|1080|1440|2160|4320)([pi])\b"#)
    static let percent = r(#"(\d[\d,]*(?:\.\d+)?)\s?%"#)
    static let mixedFraction = r(#"(?<![\d/.,-])(\d+) (\d)/(2|3|4|5|6|8|10|16)(?![\d/]|\.\d)"#)
    static let fraction = r(#"(?<![\d/.])(\d+)/(\d+)(?![\d/]|\.\d)"#)
    static let yearRange = r(#"(?<![\w.,-])(\d{4})[-–](\d{4})(?![\w.,-])"#)
    static let numberRange = r(#"(?<![\w.,-])(\d+)[-–](\d+)(?![\w-]|[.,]\d)"#)
    static let timesX = r(#"(?<![\w.])(\d+)x\b"#)
    static let power = r(#"(?<=\d)\^(?=\d)"#)

    // signs
    static let sizeRange = r(#"(?<![\w-])("# + DZ.sizes + ")-(" + DZ.sizes + #")(?![\w-])"#)
    static let hashNumber = r(#"#(?=\d)"#)
    static let hashCode = r(#"#(?=[A-Z]{1,4}-?\d)"#)
    static let hashtag = r(#"#(?=[A-Za-z])"#)
    static let about = r(#"~(?=\s?\d)"#)
    static let comparisonWords = r(#"(?<=[\w\s"# + E + IS + #"])(>=|<=|!=)(?=[\w\s"# + S + #"])"#)
    static let ti = r(#"(?<=\d) Ti\b"#)
    static let refNo = r(#"\b([Rr])ef\.\s?[Nn]o\.(?=\s)"#)
    static let dotted = r(#"\b((?:[A-Za-z]\.){2,})"#)
    static let abbreviation = r(#"\b([A-Za-z]{1,6})\b(\.?)(?![A-Za-z'’])"#)
    static let number = r(#"(?<![\w.])\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?|(?<![\w.])\.\d+"#)
    static let slashBetweenLetters = r(#"(?<=[A-Za-z])/(?=[A-Za-z])"#)
    static let lessGreater = r(#"(?<=\d)"# + IS + #"?\s?[<>]\s?(?=\d)|(?<=\s)[<>](?=\s)"#)
    static let symbols = r("[" + PyRegex.escape(DZ.symbolWords.map(\.0).joined()) + "]")

    // helpers used inside the rules
    static let lettersApostrophe = r(#"[A-Za-z']+"#)
    static let nextWord = r(#"\s*([A-Za-z]+)"#)
    static let nextWordOrDigit = r(#"\s*([A-Za-z]+|\d)"#)
    static let pluralEnd = r(#"(?:[^s]s|people|men|women|children|feet|miles)$"#)
    static let modelBefore = r(#"(?<![A-Za-z])([A-Z]{2,5}) $"#)
    static let lettersOrDigits = r(#"[A-Za-z]+|\d+"#)
    static let digitsThenLetters = r(#"\d+[A-Za-z]+"#)
    static let ordinalGroup = r(#"\d+(?:s|st|nd|rd|th)"#)
    static let addressPieces = r(#"[A-Za-z]+|\d+|."#)
    static let camelParts = r(#"[A-Z]?[a-z]+|[A-Z]+(?![a-z])"#)
    static let scheme = r(#"^(?:https?://)?(?:www\.)?"#)
    static let capitalWordBefore = r(#"[A-Z][a-z]+\s+$"#)
    static let wordBefore = r(#"([A-Za-z]+)\.?\s+$"#)
    static let wordAtEnd = r(#"[A-Za-z']+$"#)
    static let tripled = r(#"(.)\1\1"#)
    static let stretched = r(#"(.)\1{2,}"#)
    static let stretchedDoubling = r(#"([lfsz])\1\1+$"#)
    static let stretchedEnd = r(#"(.)\1{2,}$"#)
    static let namedCapitals = r(#"[a-z]+(?:[A-Z][a-z]+)*[A-Z]{2,}(?:'s)?"#)
    static let wordParts = r(#"[A-Z]?[a-z']+|[A-Z]+(?![a-z])"#)
    static let letterRuns = r(#"[A-Za-z]{2,}"#)
    static let token = r(S + #"([A-Za-z ]+)"# + E + "|" + DZ.inline + "(.)" + DZ.inline
                         + #"|('?[A-Za-z]+(?:'[A-Za-z]+)*)|(\d+)|(-)|(\S)"#)
    static let letterFollows = r(#"\s*[A-Za-z]"#)
    static let hissEnd = r(#"[.!?…,;:—\"')]*(?:\s|$)"#)
    static let replyEnd = r(#"(?:[.?…,;—]*[\"']?(?:\s|$)|!+[\"']?\s*$)"#)
}
