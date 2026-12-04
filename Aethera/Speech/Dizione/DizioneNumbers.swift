// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (numbers as words, constants and helpers).
import Foundation

/// Constants and number words of the normaliser.
enum DZ {
    // Private-use characters that carry decisions through the rewriting of the text.
    static let spell = "\u{E000}", end = "\u{E001}", inline = "\u{E003}", inlineBase = 0xE100
    static let isMark = "\u{E006}", angleMark = "\u{E005}", formulaSign = "\u{E004}"

    static let ones = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen "
                       + "seventeen eighteen nineteen").split(separator: " ").map(String.init)
    static let tens = "twenty thirty forty fifty sixty seventy eighty ninety".split(separator: " ").map(String.init)
    static let scales = ["thousand", "million", "billion", "trillion", "quadrillion", "quintillion"]
    static let ordinalWords = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth",
                               "nine": "ninth", "twelve": "twelfth"]
    static let months = ("January February March April May June July August September October November December")
        .split(separator: " ").map(String.init)
    static let monthNumber: [String: Int] = Dictionary(uniqueKeysWithValues: months.enumerated().map {
        (String($1.lowercased().prefix(3)), $0 + 1) })
    static let monthPattern = months.joined(separator: "|") + "|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec"
    static let dayNames = ["mon": "Monday", "tue": "Tuesday", "wed": "Wednesday", "thu": "Thursday", "fri": "Friday",
                           "sat": "Saturday", "sun": "Sunday"]
    static let dayPattern = "Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|Thurs|Thur|Tues|Mon|Tue|Wed|Thu|Fri|Sat|Sun"
    static let currency: [String: (String, String, String, String)] = {
        let dollar = ("dollar", "dollars", "cent", "cents"), pound = ("pound", "pounds", "penny", "pence")
        let euro = ("euro", "euros", "cent", "cents"), yen = ("yen", "yen", "", ""), rupee = ("rupee", "rupees", "paisa", "paise")
        return ["$": dollar, "£": pound, "€": euro, "¥": yen, "₹": rupee,
                "USD": dollar, "EUR": euro, "GBP": pound, "JPY": yen, "INR": rupee,
                "CHF": ("Swiss franc", "Swiss francs", "centime", "centimes"),
                "CAD": ("Canadian dollar", "Canadian dollars", "cent", "cents"),
                "AUD": ("Australian dollar", "Australian dollars", "cent", "cents"), "CNY": ("yuan", "yuan", "", "")]
    }()
    static let currencyCodes = "USD|EUR|GBP|JPY|INR|CHF|CAD|AUD|CNY"
    static let scaleLetter = ["k": "thousand", "m": "million", "b": "billion", "bn": "billion", "t": "trillion"]
    static let fraction = [2: ("half", "halves"), 4: ("quarter", "quarters")]
    /// In the order of the Python table (the character class built from it does not depend on it).
    static let symbolWords: [(String, String)] = [
        ("&", "and"), ("@", "at"), ("+", "plus"), ("=", "equals"), ("%", "percent"), ("×", "times"), ("÷", "divided by"),
        ("±", "plus or minus"), ("©", "copyright"), ("§", "section"), ("°", "degrees"),
        ("≥", "greater than or equal to"), ("≤", "less than or equal to"), ("≠", "not equal to"), ("≈", "approximately"),
        ("∞", "infinity"), ("√", "square root of"), ("π", "pi")]
    static let symbolWord = Dictionary(uniqueKeysWithValues: symbolWords)
    static let comparisons = [">=": "greater than or equal to", "<=": "less than or equal to", "!=": "not equal to"]
    static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    static let initialisms = words("US IT AI ID UN EU UK LA AD BC AM PM OS PE PA MA LED SAT RIP ER")
    static let sounds = words("sh shh ss zz hm hmm mm tsk psst pfft hmph psh pssh")
    static let clauseOpeners = words("if elif while when whenever where whether that because since as and or but so then think thinks "
        + "thought know knows say says said suppose assume means implies hence thus therefore although though "
        + "unless until once else also clearly obviously indeed here now again first next finally similarly "
        + "otherwise however moreover")
    static let sentenceStarters = words("the he she it i we they this that there but and in on at a an if when what why how who my our "
        + "you then so now after before however")
    static let yearContext = words("in since by from until till before after during around circa of year early late mid summer winter "
        + "spring fall autumn class")
    static let cardinalAfter = words("war chapter part book volume act scene section phase type class level stage title article "
        + "appendix world")
    static let labelled = words("plan vitamin grade type option class section part team group exhibit appendix point model series "
        + "hepatitis level")
    static let roman = ["II": 2, "III": 3, "IV": 4, "VI": 6, "VII": 7, "VIII": 8, "IX": 9, "XI": 11, "XII": 12, "XIII": 13,
                        "XIV": 14, "XV": 15, "XVI": 16, "XVIII": 18, "XX": 20]
    static let leadingApostrophe: Set<String> = ["'em", "'tis", "'twas", "'til", "'cause", "'bout", "'round", "'n"]
    static let phoneWords = words("call dial ring phone telephone tel mobile cell fax hotline text sms whatsapp")
    static let phoneLinks = words("to on at or us me him her them back")
    static let pinWords = words("code pin extension ext passcode password zip postcode cvv cvc otp")
    static let strongWords = words("number id reference ref serial account tracking booking confirmation")
    static let weakWords = words("order ticket invoice case claim policy receipt transaction parcel shipment container payment "
        + "reservation membership customer batch lot item job issue bug request")
    static let linkWords = words("is was are were ends ending in with starts starting begins beginning")
    static let notCounted = words("is was has does goes ships arrives departs leaves shows needs blocks remains includes contains "
        + "says reads starts ends closes opens runs takes comes this his its us as yes plus minus less")
    static let numbered = words("ref reference serial account order invoice tracking part model phone tel fax id room flight case "
        + "ticket policy licence license booking customer vat tax reg registration")
    static let dateBefore = words("on dated due until till by since from before after for shipped delivered arriving arrives arrive "
        + "arrived expires expired ends ending starts starting begins beginning monday tuesday wednesday "
        + "thursday friday saturday sunday mon tue tues wed thu thur thurs fri sat sun")
    static let classicFractions: Set<Int> = [2, 3, 4, 5, 6, 8, 10, 16, 32, 64, 100]
    static let ratioWords = words("ratio ratios scale odds aspect mix split proportion")
    static let durationWords = words("lasted took duration runtime recording video clip track lap pace length long")
    static let clockWords = words("window slot open opens opening hours shift session served service available booked appointment "
        + "delivery arrive arrives arriving")
    static let capitalWords = words("IN ON AT TO OF BY OR IS AS IF NO SO WE HE MY ME DO GO UP AN AM PM BE IT US THE AND FOR BUT NOT ALL")
    static let shortWords = words("my to in on of go up no do me we us it is at by be so or an as if he hi ok")
    static let zones = "ET|CT|MT|PT|EST|EDT|CST|CDT|MST|MDT|PST|PDT|GMT|UTC|BST|CET|CEST|IST|AEST|AEDT|JST"
    static let sizes = "XXXL|XXL|XXS|XL|XS|S|M|L"
    static let lengths = "mm|cm|km|m|ft|in|inch|inches|feet|foot|metres?|meters?|yards?|yd|px|pixels?"
    static let versioned = "version|ver|release|firmware|patch|kernel|build|python|node|nodejs|ios|ipados|macos|watchos|tvos|android|"
        + "chrome|firefox|safari|java|php|ruby|rust|swift|kotlin|golang|django|rails|react|angular|vue|docker|"
        + "kubernetes|ubuntu|debian|fedora|windows|linux|postgres|postgresql|mysql|redis|numpy|pytorch|tensorflow|cuda|"
        + "xcode|gcc|clang|unity|minecraft|typescript|bluetooth|usb|hdmi|opengl|vulkan|directx|"
        + "upgrade[ds]?|update[ds]?|downgrade[ds]?"
    static let separators = [".": "dot", "/": "slash", "@": "at", "-": "dash", "_": "underscore", ":": "colon", "=": "equals",
                             "&": "and", "+": "plus"]
    static let halfDay = "(?:\\s?([AaPp])\\.[Mm]\\.?|\\s?([AaPp])[Mm]\\b)"
    /// In the order of the Python table: the alternation built from it tries them in this order.
    static let accentDecides: [(String, String)] = [
        ("résumé", "R EH1 Z AH0 M EY2"), ("resumé", "R EH1 Z AH0 M EY2"), ("exposé", "EH2 K S P OW0 Z EY1"),
        ("rosé", "R OW0 Z EY1"), ("pâté", "P AA0 T EY1"), ("maté", "M AA1 T EY2"), ("saké", "S AA1 K EY2"),
        ("lamé", "L AA0 M EY1")]
    static let letterForms: [Unicode.Scalar: String] = ["ß": "ss", "æ": "ae", "Æ": "Ae", "œ": "oe", "Œ": "Oe", "ø": "o",
                                                        "Ø": "O", "đ": "d", "ł": "l", "Ł": "L"]

    // MARK: numbers as words

    /// `1234` → "one thousand two hundred thirty four".
    static func cardinal(_ number: Int) -> String {
        if number < 0 { return "minus " + cardinal(-number) }
        if number < 20 { return ones[number] }
        if number < 100 {
            let (t, o) = number.quotientAndRemainder(dividingBy: 10)
            return tens[t - 2] + (o != 0 ? " " + ones[o] : "")
        }
        if number < 1000 {
            let (h, rest) = number.quotientAndRemainder(dividingBy: 100)
            return ones[h] + " hundred" + (rest != 0 ? " " + cardinal(rest) : "")
        }
        return cardinal(text: String(number))
    }

    /// `cardinal(int(text))` for a run of digits of any length (Python's integers have no limit).
    static func cardinal(text: String) -> String {
        var digitsOnly = Array(text.unicodeScalars.filter(Py.isDecimal).map { Py.digitValue($0) })
        while digitsOnly.count > 1 && digitsOnly[0] == 0 { digitsOnly.removeFirst() }
        if digitsOnly.isEmpty { return ones[0] }
        if digitsOnly.count <= 3 { return cardinal(digitsOnly.reduce(0) { $0 * 10 + $1 }) }
        if digitsOnly.count > 3 * (scales.count + 1) { return digits(digitsOnly.map(String.init).joined()) }
        // Groups of three from the right: group k (k ≥ 1) is scales[k - 1].
        var groups: [Int] = []
        var i = digitsOnly.count
        while i > 0 {
            let a = max(0, i - 3)
            groups.append(digitsOnly[a..<i].reduce(0) { $0 * 10 + $1 })
            i = a
        }
        var parts: [String] = []
        for power in stride(from: scales.count, through: 1, by: -1) where power < groups.count && groups[power] != 0 {
            parts.append(cardinal(groups[power]) + " " + scales[power - 1])
        }
        if groups[0] != 0 { parts.append(cardinal(groups[0])) }
        return parts.joined(separator: " ")
    }

    static func ordinal(_ number: Int) -> String { ordinalWords(cardinal(number)) }
    static func ordinal(text: String) -> String { ordinalWords(cardinal(text: text)) }
    private static func ordinalWords(_ spoken: String) -> String {
        var words = spoken.split(separator: " ").map(String.init)
        let last = words[words.count - 1]
        words[words.count - 1] = DZ.ordinalWords[last] ?? (last.hasSuffix("y") ? last.py(0, -1) + "ieth" : last + "th")
        return words.joined(separator: " ")
    }

    static func digits(_ text: String, zero: String = "zero") -> String {
        text.unicodeScalars.filter(Py.isDigitChar).map { $0 == "0" ? zero : ones[Py.digitValue($0)] }.joined(separator: " ")
    }

    /// The way a year is said: 1984, 1905, 1900, 2005, 2026.
    static func year(_ number: Int) -> String {
        guard (1000...2999).contains(number) else { return cardinal(number) }
        let (high, low) = number.quotientAndRemainder(dividingBy: 100)
        if low == 0 { return high % 10 == 0 ? cardinal(number) : cardinal(high) + " hundred" }
        if high == 20 && low < 10 { return "two thousand " + ones[low] }
        return cardinal(high) + (low < 10 ? " oh " + ones[low] : " " + cardinal(low))
    }

    /// A number read two digits at a time, the way model numbers are: 4070, 9001, 720.
    static func pairs(_ number: Int) -> String {
        let (high, low) = number.quotientAndRemainder(dividingBy: 100)
        if !(100...9999).contains(number) || (low == 0 && (high < 10 || high % 10 == 0)) { return cardinal(number) }
        if low == 0 { return cardinal(high) + " hundred" }
        return cardinal(high) + (low < 10 ? " oh " + ones[low] : " " + cardinal(low))
    }

    /// An unsigned number as written: `1,234`, `3.14`, `007`.
    static func numberWords(_ text: String) -> String {
        let plain = text.pyReplace(",", "")
        let whole: String, fraction: String
        if let dot = plain.firstIndex(of: ".") {
            whole = String(plain[..<dot])
            fraction = String(plain[plain.index(after: dot)...])
        } else {
            whole = plain
            fraction = ""
        }
        if !fraction.isEmpty { return (whole.isEmpty ? "" : cardinal(text: whole)) + " point " + digits(fraction) }
        if (whole.pyLen > 1 && whole.hasPrefix("0")) || whole.pyLen > 18 { return digits(whole) }
        return cardinal(text: whole)
    }

    /// `2:03:45` as a length of time.
    static func duration(_ hours: Int, _ minutes: Int, _ seconds: Int) -> String {
        let parts = [(hours, "hour"), (minutes, "minute"), (seconds, "second")].filter { $0.0 != 0 }
            .map { "\(cardinal($0.0)) \($0.0 == 1 ? $0.1 : $0.1 + "s")" }
        if parts.count < 2 { return parts.first ?? "zero seconds" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    /// Plural of a spelled number, for decades: "nineteen nineties".
    static func pluralOf(_ words: String) -> String {
        let head: String, last: String
        if let space = words.range(of: " ", options: .backwards) {
            head = String(words[..<space.lowerBound])
            last = String(words[space.upperBound...])
        } else {
            head = ""
            last = words
        }
        let plural = last.hasSuffix("y") ? last.py(0, -1) + "ies" : last + "s"
        return (head.isEmpty ? "" : head + " ") + plural
    }

    static func fractionWords(_ top: Int, _ bottom: Int, article: Bool = false) -> String {
        let (one, many) = fraction[bottom] ?? (ordinal(bottom), ordinal(bottom) + "s")
        if top != 1 { return "\(cardinal(top)) \(many)" }
        let prefix = article ? ("aeiou".contains(one.first!) ? "an " : "a ") : "one "
        return prefix + one
    }

    static func versionPart(_ part: String) -> String { part.pyLen > 2 ? digits(part) : numberWords(part) }

    static func minor(_ part: String) -> String { part.hasPrefix("0") ? digits(part, zero: "oh") : cardinal(text: part) }

    /// A number in a code that is said as a number: one or two digits, or a round one (B-12, KX-300).
    static func shortNumber(_ text: String) -> Bool {
        if text.hasPrefix("0") { return false }
        return text.pyLen <= 2 || Set(text.py(1).unicodeScalars) == ["0"]
    }

    static func spelled(_ letters: String) -> String { spell + letters + end }

    static let clauseSplit = PyRegex.make("[.!?;…]\\s|[()\"]")
    static let letterRun = PyRegex.make("[A-Za-z]+")

    /// The words just before `position` (UTF-16) in the same clause, in lower case.
    static func before(_ text: String, _ position: Int, _ count: Int = 4) -> [String] {
        let clause = clauseSplit.split(text.u(max(0, position - 80), position)).last ?? ""
        return Array(letterRun.findall(clause).map { $0.lowercased() }.suffix(count))
    }

    /// What the words before a number say it is: "phone", "pin", "strong", "weak", "enter" or nil.
    static func identifier(_ text: String, _ position: Int) -> String? {
        let words = before(text, position)
        guard let last = words.last else { return nil }
        if phoneWords.contains(last) || (phoneLinks.contains(last) && words.suffix(3).dropLast().contains(where: phoneWords.contains)) {
            return "phone"
        }
        var index = words.count - 1
        while index > 0 && linkWords.contains(words[index]) { index -= 1 }
        for (kind, group) in [("phone", phoneWords), ("pin", pinWords), ("strong", strongWords), ("weak", weakWords)]
            where group.contains(words[index]) {
            return kind
        }
        return last == "enter" ? "enter" : nil
    }

    static let decimalCommaShape = PyRegex.make("\\d+,\\d{1,2}")
    /// "1,5" before a unit is one number.
    static func decimalComma(_ text: String) -> String {
        decimalCommaShape.fullmatch(text) != nil ? text.pyReplace(",", ".") : text
    }

    /// Digits inside a file name or an address: 3, 2026, 0412.
    static func addressDigits(_ text: String) -> String {
        if text.pyLen <= 2 && !(text.pyLen == 2 && text.hasPrefix("0")) { return cardinal(Py.int(text)) }
        if text.pyLen == 4, (1900...2099).contains(Py.int(text)) { return year(Py.int(text)) }
        return digits(text)
    }

    /// An accented Latin letter without its accent ("café" is in the dictionary as "cafe").
    static func plainLetter(_ c: Unicode.Scalar) -> String {
        if c.isASCII || !Py.isLetter(c) { return String(c) }
        if let form = letterForms[c] { return form }
        let base = String(String.UnicodeScalarView(String(c).decomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { $0.properties.canonicalCombiningClass == .notReordered }))
        return Py.isASCII(base) && Py.isAlpha(base) ? base : String(c)
    }
}
