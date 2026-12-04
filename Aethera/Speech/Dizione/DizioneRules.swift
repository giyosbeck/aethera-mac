// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (the Normalizer rules for figures and codes).
import Foundation

extension DizioneNormalizer {
    // MARK: money, times, dates

    func amount(_ symbol: String, _ whole: String, _ fraction: String?, _ scaleIn: String?) -> String {
        let (one, many, cent, cents) = DZ.currency[symbol]!
        if let s = scaleIn, !s.isEmpty {
            let scale = DZ.scaleLetter[s.lowercased()] ?? s.lowercased()
            return "\(DZ.numberWords(whole + (fraction.map { "." + $0 } ?? ""))) \(scale) \(many)"
        }
        if let f = fraction, !f.isEmpty, f.pyLen > 2 || cent.isEmpty { return "\(DZ.numberWords(whole + "." + f)) \(many)" }
        let frac = fraction ?? ""
        let padded = frac.pyLen < 2 ? frac + String(repeating: "0", count: 2 - frac.pyLen) : frac
        let change = Py.int(frac.isEmpty ? "0" : padded)
        let amountIsOne = DZ.cardinal(text: whole) == "one"
        let amountIsZero = Py.int(whole) == 0 && whole.unicodeScalars.allSatisfy { $0 == "0" }
        var parts: [String] = []
        if !amountIsZero || change == 0 { parts.append("\(DZ.cardinal(text: whole)) \(amountIsOne ? one : many)") }
        if change != 0 && !cent.isEmpty { parts.append("\(DZ.cardinal(change)) \(change == 1 ? cent : cents)") }
        return parts.joined(separator: " and ")
    }

    /// "1.299,50" as "1,299.50". Four groups that could be an internet address are left alone.
    func continental(_ m: PyMatch) -> String {
        let groups = m.g(1).components(separatedBy: ".")
        if groups.count == 4 && groups.allSatisfy({ Py.int($0) <= 255 }) { return m.g(0) }
        return groups.joined(separator: ",") + "." + m.g(2)
    }

    func money(_ m: PyMatch) -> String {
        let whole = m.group("whole")!.pyReplace(",", "").pyReplace(" ", "")
        let words = amount(m.group("symbol")!, whole, m.group("fraction"), m.group("scale"))
        let negative = !(m.group("minus") ?? "").isEmpty || !(m.group("inner") ?? "").isEmpty
        return (negative ? " minus " : " ") + words + " "
    }

    /// " A M" or " P M" as letters; a full stop closing "p.m." stays a sentence end only before a new sentence.
    func halfDay(_ m: PyMatch, _ dotted: String?, _ plain: String?) -> String {
        guard let letter = dotted ?? plain, !letter.isEmpty else { return "" }
        let following = Py.strip(m.string.u(m.end()), right: false)
        let first = DZP.lettersApostrophe.match(following)
        let closes = dotted != nil && m.g(0).hasSuffix(".") && (following.isEmpty
            || (Py.isUpper(following.pyAt(0)) && first != nil && DZ.sentenceStarters.contains(first!.g(0).lowercased())))
        return "\(DZ.spell)\(letter.uppercased())M\(DZ.end)\(closes ? " ." : "") "
    }

    func time(_ m: PyMatch) -> String {
        let hour = Py.int(m.g(1)), minute = Py.int(m.g(2)), second = m.group(3)
        let half = m.group(4) ?? m.group(5)
        let before = DZ.before(m.string, m.start(), 3)
        if let second, half == nil, before.last != "at" { return " \(DZ.duration(hour, minute, Py.int(second))) " }
        if hour > 24 && second == nil && half == nil {
            let after = DZP.nextWord.match(m.string.u(m.end()))
            if !Set(before).isDisjoint(with: DZ.durationWords) || (after.map { DZ.durationWords.contains($0.g(1).lowercased()) } ?? false) {
                return " \(DZ.duration(0, hour, minute)) "
            }
            return " \(DZ.cardinal(hour)) \(minute < 10 ? "oh " : "")\(DZ.cardinal(minute)) "
        }
        if hour > 24 { return m.g(0) }
        var words = DZ.cardinal(hour)
        if minute == 0 {
            if half != nil {
            } else if hour == 0 {
                words = "midnight"
            } else if hour > 12 {
                words += " hundred"
            } else {
                words += " o'clock"
            }
        } else {
            words += (minute < 10 ? " oh " : " ") + DZ.cardinal(minute)
        }
        if let second, !second.isEmpty {
            words += " and " + DZ.cardinal(Py.int(second)) + (Py.int(second) == 1 ? " second" : " seconds")
        }
        return " \(words) " + halfDay(m, m.group(4), m.group(5))
    }

    /// "9.30 to 11.30" where the words before say it is a time of day.
    func dotTimes(_ m: PyMatch) -> String {
        let following = m.string.u(m.end())
        if Py.int(m.g(1)) > 23 || Py.int(m.g(4)) > 23 || Set(DZ.before(m.string, m.start())).isDisjoint(with: DZ.clockWords)
            || dotTimesAfter.match(following) != nil {
            return m.g(0)
        }
        return "\(m.g(1)):\(m.g(2))\(m.g(3))\(m.g(4)):\(m.g(5))"
    }

    /// 16:9, 3:1, 1:25,000. Two digits after the colon are a time unless the words say "ratio".
    func ratio(_ m: PyMatch) -> String {
        let first = m.g(1), second = m.g(2)
        if first.pyLen <= 2 && second.pyLen == 2 && "012345".contains(second.pyAt(0)) {
            let after = DZP.nextWord.match(m.string.u(m.end()))
            if !(!Set(DZ.before(m.string, m.start(), 3)).isDisjoint(with: DZ.ratioWords)
                 || (after.map { DZ.ratioWords.contains($0.g(1).lowercased()) } ?? false)) {
                return m.g(0)
            }
        }
        return " \(DZ.numberWords(first)) to \(DZ.numberWords(second)) "
    }

    func date(_ month: Int, _ day: Int, _ yearText: String? = nil, the: Bool = false) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var words = the ? "the \(DZ.ordinal(day)) of \(DZ.months[month - 1])" : "\(DZ.months[month - 1]) \(DZ.ordinal(day))"
        if let y = yearText, !y.isEmpty {
            words += " " + (y.pyLen == 4 ? DZ.year(Py.int(y)) : (Py.int(y) < 10 ? "oh " : "") + DZ.cardinal(Py.int(y)))
        }
        return " \(words) "
    }

    func slashDate(_ m: PyMatch) -> String {
        var first = Py.int(m.g(1)), second = Py.int(m.g(2))
        if (first > 12 && 12 >= second) || (dayFirst && second <= 12) { swap(&first, &second) }
        return date(first, second, m.group(3)) ?? m.g(0)
    }

    /// 15.11.2026: dates written with full stops put the day first.
    func dotDate(_ m: PyMatch) -> String {
        var day = Py.int(m.g(1)), month = Py.int(m.g(2))
        if month > 12 && 12 >= day { swap(&day, &month) }
        return date(month, day, m.group(3)) ?? m.g(0)
    }

    /// "22 February", "5 Jan. 2026".
    func dayMonth(_ m: PyMatch) -> String {
        let month = m.g(2)
        guard let spoken = date(DZ.monthNumber[String(month.lowercased().prefix(3))] ?? 0, Py.int(m.g(1)), m.group(4), the: true)
        else { return m.g(0) }
        return spoken + (!(m.group(3) ?? "").isEmpty && DZ.months.contains(month) ? ". " : "")
    }

    /// "3-17 November" and "November 3-17".
    func daysOfMonth(_ m: PyMatch) -> String {
        let monthFirst = m.g(1).unicodeScalars.first.map(Py.isLetter) ?? false
        let (month, firstText, secondText) = monthFirst ? (m.g(1), m.g(2), m.g(3)) : (m.g(3), m.g(1), m.g(2))
        let first = Py.int(firstText), second = Py.int(secondText)
        guard (1...31).contains(first) && (1...31).contains(second) else { return m.g(0) }
        let name = DZ.months[(DZ.monthNumber[String(month.lowercased().prefix(3))] ?? 1) - 1]
        let words = monthFirst ? "\(name) \(DZ.ordinal(first)) to \(DZ.ordinal(second))"
            : "the \(DZ.ordinal(first)) to the \(DZ.ordinal(second)) of \(name)"
        let y = m.group(4).flatMap { $0.isEmpty ? nil : " " + DZ.year(Py.int($0)) } ?? ""
        return " \(words)\(y) "
    }

    /// "Mon.-Fri.", "Jan-Mar": from one day or month to another.
    func dayRange(_ m: PyMatch) -> String {
        let names = [m.g(1), m.g(3)].map { name -> String in
            let key = name.lowercased()
            return abbreviations[key]?.1 ?? DZ.dayNames[key] ?? name
        }
        let following = Py.strip(m.string.u(m.end()), right: false)
        let first = DZP.lettersApostrophe.match(following)
        let ends = !m.g(4).isEmpty && (following.isEmpty
            || (Py.isUpper(following.pyAt(0)) && first != nil && DZ.sentenceStarters.contains(first!.g(0).lowercased())))
        return "\(names[0]) to \(names[1])\(ends ? " ." : "")"
    }

    /// "14/03", "12/10" as a day of the year, or nil when it is a fraction.
    func shortDate(_ m: PyMatch) -> String? {
        let firstText = m.g(1), secondText = m.g(2)
        if firstText.pyLen > 2 || secondText.pyLen > 2 { return nil }
        var first = Py.int(firstText), second = Py.int(secondText)
        let before = DZ.before(m.string, m.start())
        if (1...12).contains(first) && (20...49).contains(second) && before.contains("card") {
            return " \(DZ.months[first - 1]) \(DZ.year(2000 + second)) "
        }
        let last = before.last ?? ""
        let classic = first < second && DZ.classicFractions.contains(second)
        let zero = (firstText.pyLen == 2 && firstText.hasPrefix("0")) || (secondText.pyLen == 2 && secondText.hasPrefix("0"))
        if !(zero || (12 < first && first <= 31 && second <= 12 && !(first == 24 && second == 7))
             || (DZ.dateBefore.contains(last) && (!classic || last == "on"))
             || (dated && !classic && first != second)) {
            return nil
        }
        if first > 12 || (dayFirst && second <= 12) { swap(&first, &second) }
        return date(first, second)
    }

    func fraction(_ m: PyMatch) -> String {
        if let spoken = shortDate(m), !spoken.isEmpty { return spoken }
        let top = Py.int(m.g(1)), bottom = Py.int(m.g(2))
        if (top == 24 && bottom == 7) || DZ.cardinal(text: m.g(1)) == DZ.cardinal(text: m.g(2)) {
            return " \(DZ.cardinal(text: m.g(1))) \(DZ.cardinal(text: m.g(2))) "
        }
        if !(0 < top && top < 100) || !(1 < bottom && bottom <= 100) {
            return " \(DZ.cardinal(text: m.g(1))) over \(DZ.cardinal(text: m.g(2))) "
        }
        return " \(DZ.fractionWords(top, bottom)) "
    }

    /// "2 1/2": two and a half.
    func mixedFraction(_ m: PyMatch) -> String {
        let top = Py.int(m.g(2)), bottom = Py.int(m.g(3))
        guard 0 < top && top < bottom else { return m.g(0) }
        return " \(DZ.numberWords(m.g(1))) and \(DZ.fractionWords(top, bottom, article: true)) "
    }

    /// "½" and "1½" (before the text is normalised, which would turn "1½" into "11/2").
    func vulgar(_ m: PyMatch) -> String {
        let parts = m.g(2).precomposedStringWithCompatibilityMapping.components(separatedBy: "⁄").map { Py.int($0) }
        guard parts.count == 2 else { return m.g(0) }
        let (top, bottom) = (parts[0], parts[1])
        guard let whole = m.group(1) else { return " \(top)/\(bottom) " }
        return " \(DZ.cardinal(text: whole)) and \(DZ.fractionWords(top, bottom, article: true)) "
    }

    func phone(_ m: PyMatch) -> String {
        let groups = m.groups.compactMap { $0 }.filter { !$0.isEmpty }
        return " " + groups.map { $0 == "800" ? "eight hundred" : DZ.digits($0, zero: "oh") }.joined(separator: ", ") + " "
    }

    func measure(_ m: PyMatch) -> String {
        let unitText = m.g(3)
        guard let (one, many) = exactUnits[unitText] ?? units[unitText.lowercased()] else { return m.g(0) }
        if unitText.pyLen == 1 && ["-", "'", "/"].contains(m.string.u(m.end(3), m.end(3) + 1)) { return m.g(0) }
        let value = DZ.decimalComma(m.g(1))
        if let upperText = m.group(2), !upperText.isEmpty {
            return " \(DZ.numberWords(value)) to \(DZ.numberWords(DZ.decimalComma(upperText))) \(many) "
        }
        return " \(DZ.numberWords(value)) \(value == "1" || value == "1.0" ? one : many) "
    }

    /// "120 m²", "3 m3": square and cubic measures.
    func square(_ m: PyMatch) -> String {
        let unitText = m.g(2)
        guard let (one, many) = (unitText == "in" ? ("inch", "inches") : nil) ?? exactUnits[unitText] ?? units[unitText]
        else { return m.g(0) }
        let kind = "²2".contains(m.g(3)) ? "square" : "cubic"
        let value = DZ.decimalComma(m.g(1))
        return " \(DZ.numberWords(value)) \(kind) \(value == "1" || value == "1.0" ? one : many) "
    }

    /// True when a plural noun follows a number: it is then an amount, not a reference.
    func counted(_ text: String, _ end: Int) -> Bool {
        guard let after = DZP.nextWord.match(text.u(end)) else { return false }
        let word = after.g(1).lowercased()
        if ["people", "men", "women", "children", "feet", "miles"].contains(word) { return true }
        return word.pyLen > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") && !DZ.notCounted.contains(word)
            && isWord(word.py(0, -1))
    }

    func number(_ m: PyMatch, _ text: String) -> String {
        let value = m.g(0)
        let plain = value.pyReplace(",", "")
        if !plain.contains(".") && !value.contains(",") && !plain.hasPrefix("0") && plain.pyLen > 2 {
            let kind = DZ.identifier(text, m.start())
            let limit = ["phone": 3, "pin": 3, "strong": 4, "enter": 4, "weak": 5][kind ?? ""] ?? 7
            if plain.pyLen >= limit && !(kind == nil && plain.hasSuffix("000"))
                && !(kind == "enter" && plain.pyLen == 4 && (1900...2099).contains(Py.int(plain)))
                && !([nil, "phone", "weak"].contains(kind) && counted(text, m.end())) {
                return " \(DZ.digits(plain, zero: kind == "phone" ? "oh" : "zero")) "
            }
        }
        if !plain.contains(".") && !value.contains(",") && plain.pyLen == 4 && !plain.hasPrefix("0") {
            let number = Py.int(plain)
            let before = DZP.letterRun.findall(text.u(0, m.start()).u(-24))
            let after = DZP.nextWord.match(text.u(m.end()))
            let counted = after.map { DZP.pluralEnd.search($0.g(1).lowercased()) != nil } ?? false
            let dated = before.last.map { DZ.yearContext.contains($0.lowercased())
                || DZ.monthNumber[String($0.lowercased().prefix(3))] != nil } ?? false
            if let model = DZP.modelBefore.search(text.u(0, m.start())), !DZ.capitalWords.contains(model.g(1)), !counted {
                return " \(DZ.pairs(number)) "
            }
            if (1100...1999).contains(number) || ((2000...2099).contains(number) && (dated || !counted)) {
                return " \(DZ.year(number)) "
            }
        }
        return " \(DZ.numberWords(value)) "
    }
}

extension DZP {
    static let letterRun = r(#"[A-Za-z]+"#)
}
