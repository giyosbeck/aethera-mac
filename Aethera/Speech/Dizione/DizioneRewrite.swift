// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/normalize.py (Normalizer.rewrite, _figures, _signs, comparisons).
import Foundation

extension DizioneNormalizer {
    static let quoteReplacements: [(String, String)] = [
        ("‘", "'"), ("’", "'"), ("‚", "'"), ("‛", "'"), ("`", "'"), ("´", "'"), ("“", "\""), ("”", "\""),
        ("„", "\""), ("‟", "\""), ("«", "\""), ("»", "\""), ("–", "—"), ("―", "—"), ("[", "("), ("]", ")")]

    /// The text with every non-word written out, markers included.
    func rewrite(_ input: String) -> String {
        var text = DZP.vulgar.sub(input, vulgar)
        text = DZP.area.sub(text, square)
        text = text.pyReplace("²", " squared ").pyReplace("³", " cubed ")
        text = text.precomposedStringWithCompatibilityMapping.pyReplace("⁄", "/").pyReplace("−", " minus ")
        if !Py.isASCII(text) {
            text = DZP.accented.sub(text) { m in
                let key = m.g(1).lowercased()
                let arpabet = DZ.accentDecides.first { $0.0 == key }?.1 ?? ""
                return "{" + arpabet + (m.g(2).isEmpty ? "" : " Z") + "}"
            }
            text = text.unicodeScalars.map(DZ.plainLetter).joined()
        }
        text = DZP.dashBetweenDigits.sub(text, template: "-")
        text = DZP.dayRange.sub(text, dayRange)
        for (old, new) in Self.quoteReplacements { text = text.pyReplace(old, new) }
        inline = []
        text = DZP.inlineBraces.sub(text, inlinePronunciation)
        text = text.pyReplace("{", "(").pyReplace("}", ")")
        text = DZP.address.sub(text, address)
        text = text.pyReplace("→", " to ")
        text = DZP.emoji.sub(text) { _ in " " }
        text = DZP.emoticon.sub(text) { _ in " " }
        text = DZP.ellipsis.sub(text, template: "…")
        text = DZP.spacedMinusBeforeEquals.sub(text, template: " minus ")
        text = DZP.minusBeforeEquals.sub(text, template: "\\1 minus ")
        text = DZP.dashes.sub(text, template: "—")
        text = DZP.without.sub(text, template: " without ")
        text = DZP.with.sub(text, template: " with ")
        text = DZP.notApplicable.sub(text, template: " not applicable ")
        text = text.pyReplace("'n'", " 'n ")
        if DZP.comparisonSign.search(text) != nil { text = markComparisons(text) }
        if DZP.digit.search(text) != nil { text = figures(text) }
        return signs(text)
    }

    /// The passes that need a digit: money, times, dates, telephone numbers, versions, codes, units, fractions.
    func figures(_ input: String) -> String {
        var text = DZP.formulaEnd.sub(input) { m in m.g(0).u(0, -1) + DZ.formulaSign }
        text = DZP.continental.sub(text, continental)
        text = DZP.commaAfterSign.sub(text, template: "\\1.\\2")
        text = DZP.commaBeforeSign.sub(text, template: "\\1.\\2")
        text = DZP.money.sub(text, money)
        text = DZP.rangeBeforeSign.sub(text, template: "\\1 to ")
        text = DZP.moneyAfter.sub(text, money)
        text = DZP.cents.sub(text) { m in " \(DZ.numberWords(m.g(1))) \(m.g(1) == "1" ? "cent" : "cents") " }

        // times of day, lengths of time, ratios
        text = DZP.clockZone.sub(text) { m in "\(m.g(1)) \(DZ.spelled(m.g(2)))" }
        text = DZP.dotTimeHalfDay.sub(text, template: "\\1:\\2")
        text = DZP.dotTimes.sub(text, dotTimes)
        text = DZP.clockRange.sub(text, template: "\\1 to ")
        text = DZP.ratio.sub(text, ratio)
        text = DZP.time.sub(text, time)
        text = DZP.hourHalfDay.sub(text) { m in " \(DZ.cardinal(text: m.g(1))) " + self.halfDay(m, m.group(2), m.group(3)) }

        // dates
        let seen = DZP.seenDates.findallGroups(text).map { (Py.int($0[0]), Py.int($0[1])) }.filter { $0 != (24, 7) }
        dayFirst = seen.contains { $0.0 > 12 && 12 >= $0.1 } && !seen.contains { $0.1 > 12 && 12 >= $0.0 }
        dated = DZP.fullSlashDate.search(text) != nil
        text = DZP.isoDate.sub(text) { m in self.date(Py.int(m.g(2)), Py.int(m.g(3)), m.g(1)) ?? m.g(0) }
        text = DZP.yearSlashDate.sub(text) { m in self.date(Py.int(m.g(2)), Py.int(m.g(3)), m.g(1)) ?? m.g(0) }
        text = DZP.dotDate.sub(text, dotDate)
        text = DZP.slashDate.sub(text, slashDate)
        text = DZP.monthDays.sub(text, daysOfMonth)
        text = DZP.daysMonth.sub(text, daysOfMonth)
        text = DZP.monthDay.sub(text) { m in
            self.date(DZ.monthNumber[String(m.g(1).lowercased().prefix(3))] ?? 0, Py.int(m.g(2)), m.group(3)) ?? m.g(0)
        }
        text = DZP.dayMonth.sub(text, dayMonth)

        // telephone numbers, versions, codes
        text = DZP.phone.sub(text, phone)
        text = DZP.shortPhone.sub(text, phone)
        text = DZP.version.sub(text) { m in
            " " + (m.group(1).map { DZ.spelled($0) + " " } ?? "")
                + m.g(2).components(separatedBy: ".").map(DZ.versionPart).joined(separator: " point ")
                + (m.group(3).map { " dash " + DZ.numberWords($0) } ?? "") + " "
        }
        text = DZP.vVersion.sub(text) { m in
            " \(DZ.spelled(m.g(1))) \(DZ.cardinal(text: m.g(2))) point \(DZ.minor(m.g(3))) "
        }
        text = DZP.namedVersion.sub(text) { m in
            "\(m.g(1))\(m.g(2))\(DZ.cardinal(text: m.g(3))) point \(DZ.minor(m.g(4)))"
                + (m.group(5) != nil ? "\(m.g(5))\(DZ.cardinal(text: m.g(6))) point \(DZ.minor(m.g(7)))" : "") + " "
        }
        text = DZP.code.sub(text, code)
        text = DZP.slashed.sub(text) { m in " " + Self.digitGroups(m.g(1).components(separatedBy: "/")) + " " }
        text = DZP.grouped.sub(text, grouped)

        text = DZP.minus.sub(text, template: " minus ")
        text = DZP.by.sub(text, template: " by ")
        text = DZP.times.sub(text, template: " times ")
        text = DZP.chatForm.sub(text, chatForm)
        text = DZP.decades.sub(text) { m in
            " " + DZ.pluralOf(m.g(1).pyLen == 4 ? DZ.year(Py.int(m.g(1))) : DZ.cardinal(Py.int(m.g(1)))) + " "
        }
        text = DZP.ordinal.sub(text) { m in " \(DZ.ordinal(text: m.g(1))) " }
        text = DZP.resolution.sub(text) { m in " \(DZ.pairs(Py.int(m.g(1)))) \(DZ.spelled(m.g(2))) " }
        text = DZP.percent.sub(text) { m in " \(DZ.numberWords(m.g(1))) percent " }
        text = DZP.areaPlain.sub(text, square)
        text = unit.sub(text, measure)
        text = DZP.mixedFraction.sub(text, mixedFraction)
        text = DZP.fraction.sub(text, fraction)
        text = DZP.yearRange.sub(text) { m in " \(DZ.year(Py.int(m.g(1)))) to \(DZ.year(Py.int(m.g(2)))) " }
        text = DZP.numberRange.sub(text) { m in " \(DZ.numberWords(m.g(1))) to \(DZ.numberWords(m.g(2))) " }
        text = DZP.timesX.sub(text) { m in " \(DZ.numberWords(m.g(1))) times " }
        text = DZP.power.sub(text, template: " to the power of ")
        return text
    }

    /// `text` with the angle brackets that enclose something replaced by a mark, one for one, inner ones first.
    static func withoutAngles(_ input: String) -> String {
        var text = input
        while text.contains("<") && text.contains(">") {
            let marked = DZP.angles.sub(text) { m in DZ.angleMark + m.g(0).u(1, -1) + DZ.angleMark }
            if marked == text { break }
            text = marked
        }
        return text
    }

    /// Mark the letters that stand for something, to be named: "a=10", "b>a", "(k)".
    static func namedLetters(_ text: String) -> String {
        guard "=<>+*/^()≤≥≠≈×÷±".unicodeScalars.contains(where: { text.unicodeScalars.contains($0) }) else { return text }
        let plain = withoutAngles(text)
        var places = Set<Int>()
        for pattern in DZP.letterPlaces {
            for m in pattern.finditer(plain) { places.insert(m.start("letter")) }
        }
        if places.isEmpty { return text }
        var out = ""
        var offset = 0
        for c in text.unicodeScalars {
            if places.contains(offset) {
                out += DZ.spell + String(c).uppercased() + DZ.end
            } else {
                out.unicodeScalars.append(c)
            }
            offset += String(c).u16
        }
        return out
    }

    /// Put the mark for "is" after the first value of each comparison between two values.
    func markComparisons(_ text: String) -> String {
        let plain = Self.withoutAngles(text)
        return DZP.compared.sub(text) { m in
            let before = plain.u(0, m.start()), after = plain.u(m.end())
            let value = DZP.valueBefore.search(before)
            guard plain.uAt(m.start("sign")) == m.group("sign")!.u(0, 1), let value, DZP.valueAfter.match(after) != nil
            else { return m.g(0) }
            var start = value.start()
            if ")]".contains(value.g(0)) && !value.g(0).isEmpty {
                var depth = 0
                while start >= 0 {
                    let c = before.uAt(start)
                    depth += (")]".contains(c) ? 1 : 0) - ("([".contains(c) ? 1 : 0)
                    if depth == 0 { break }
                    start -= 1
                }
                while start > 0 {
                    let c = before.uAt(start - 1)
                    guard Py.isAlnum(c) || "_.".contains(c) else { break }
                    start -= 1
                }
            }
            let head = Py.strip(before.u(0, max(start, 0)), left: false)
            if let word = DZP.wordAtEnd.search(head), !DZ.clauseOpeners.contains(word.g(0).lowercased()) { return m.g(0) }
            return DZ.isMark + m.g(0)
        }
    }

    /// `words` for a comparison sign, after "is" where the mark for it stands before the sign.
    static func compared(_ m: PyMatch, _ words: String) -> String {
        let marked = m.g(0).hasPrefix(DZ.isMark) || Py.strip(m.string.u(0, m.start()), [" "], left: false).hasSuffix(DZ.isMark)
        return " \(marked ? "is " : "")\(words) "
    }

    /// "b>a", "x<5", "p<.05": the words for "<" and ">" written with no spaces.
    func joinedComparisons(_ text: String) -> String {
        let plain = Self.withoutAngles(text)
        return DZP.joinedComparison.sub(text) { m in
            let before = Py.strip(text.u(0, m.start()), [DZ.isMark.unicodeScalars.first!], left: false)
            let after = text.u(m.end())
            if plain.uAt(m.start()) != m.g(0) { return m.g(0) }
            if !(DZP.figureBefore.search(before) != nil || DZP.figureAfter.match(after) != nil
                 || (DZP.letterBefore.search(before) != nil && DZP.letterAfter.match(after) != nil)) { return m.g(0) }
            return Self.compared(m, m.g(0) == "<" ? "less than" : "greater than")
        }
    }

    /// The passes that follow: signs, abbreviations, and the numbers that are left.
    func signs(_ input: String) -> String {
        var text = Self.namedLetters(input)
        if text.contains("<") || text.contains(">") { text = joinedComparisons(text) }
        text = DZP.sizeRange.sub(text) { m in " \(DZ.spelled(m.g(1))) to \(DZ.spelled(m.g(2))) " }
        text = DZP.hashNumber.sub(text, template: " number ")
        text = DZP.hashCode.sub(text, template: " number ")
        text = DZP.hashtag.sub(text, template: " hashtag ")
        text = DZP.about.sub(text, template: " about ")
        text = DZP.comparisonWords.sub(text) { m in Self.compared(m, DZ.comparisons[m.g(1)]!) }
        text = DZP.ti.sub(text, template: " " + DZ.spelled("TI"))
        text = DZP.refNo.sub(text, template: "\\1eference number")
        if text.contains(".") {
            let current = text
            text = DZP.dotted.sub(current) { m in self.dotted(m, current) }
        }
        let current = text
        text = DZP.abbreviation.sub(current) { m in self.abbreviation(m, current) }
        if DZP.digit.search(text) != nil {
            text = DZP.glued.sub(text, glued)
            let numbersIn = text
            text = DZP.number.sub(numbersIn) { m in self.number(m, numbersIn) }
        }
        text = DZP.slashBetweenLetters.sub(text, template: " ")
        text = DZP.lessGreater.sub(text) { m in Self.compared(m, m.g(0).contains("<") ? "less than" : "greater than") }
        text = DZP.symbols.sub(text) { m in
            let s = m.g(0)
            return "≥≤≠".contains(s) ? Self.compared(m, DZ.symbolWord[s]!) : " \(DZ.symbolWord[s]!) "
        }
        return text.pyReplace(DZ.isMark, "")
    }
}
