import Foundation

/// Facts pulled from pages, and the code checks that keep the 4B honest: a fact must be in the page it came from
/// (its words and every number), the page must be about the topic, and the same fact from two pages is one fact
/// with two sources. The model only reads and words things; deciding what counts is done here.
struct ResearchFact: Sendable, Equatable {
    let question: Int       // 1-based index into the plan's questions
    let text: String
    var sources: [Int]      // 1-based source numbers
}

enum ResearchFacts {
    /// "2: Founded in 2021 in Tashkent." → (2, "Founded in 2021 in Tashkent."); "NONE" and junk lines → nothing.
    nonisolated static func parse(_ output: String, questions: Int) -> [(question: Int, text: String)] {
        output.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^[-*•]\s*"#, with: "", options: .regularExpression)
            guard let m = line.firstMatch(of: #/^(?:Q\s*)?(\d{1,2})\s*[:.)\-–]\s*(.+)$/#),
                  let n = Int(m.output.1), (1...questions).contains(n) else { return nil }
            let text = String(m.output.2).trimmingCharacters(in: .whitespaces)
            // Masked registry values ("31106****", "555-XX-XX") are no facts.
            guard text.range(of: #"\*{3,}|[Xx]{2}-[Xx]{2}"#, options: .regularExpression) == nil else { return nil }
            guard text.count >= 12, text.uppercased() != "NONE",
                  text.range(of: #"(?i)^(none|not (mentioned|stated|found|specified)|no (information|data)|n/a|нет данных|не указан)"#,
                             options: .regularExpression) == nil,
                  text.range(of: #"(?i)(does not|doesn't|do not) (mention|state|say|specify|contain|provide)|(is|are) not (stated|mentioned|specified|provided|given)|не (указан|упомина|сказано)"#,
                             options: .regularExpression) == nil else { return nil }
            return (n, text)
        }
    }

    /// The fact is in the page. Hard rule: every number it states is there (decimal ",00" ignored). Then the
    /// wording: names (capitalised words, "AKFA", "Bridge Invest") must be there, and enough content words — 60%, or
    /// 40% when the names and numbers carry it. A fact the 4B translated (English fact, Russian page) can't share
    /// words, so there names or a 2+-digit number must carry it (measured 2026-11-14: right facts from Russian
    /// pages were thrown away, 53 of 81 proposed facts dropped).
    nonisolated static func isGrounded(_ fact: String, in page: String) -> Bool {
        let haystack = normalized(page)
        let digitsOnly = haystack.replacingOccurrences(of: #"[\s.,]"#, with: "", options: .regularExpression)
        let numbers = numberKeys(fact)
        guard numbers.allSatisfy({ digitsOnly.contains($0) }) else { return false }
        let names = properNames(fact)
        let namesFound = names.filter { haystack.contains($0) }.count
        let namesOK = names.isEmpty || Double(namesFound) / Double(names.count) >= 0.7
        let strongNumber = numbers.contains { $0.count >= 2 }
        if isCyrillic(fact) != isCyrillic(page) {
            return namesOK && (strongNumber || namesFound > 0)
        }
        let words = contentWords(fact)
        guard !words.isEmpty else { return false }
        let ratio = Double(words.filter { haystack.contains($0) }.count) / Double(words.count)
        if ratio >= 0.6 { return namesOK }
        return ratio >= 0.4 && namesOK && (namesFound > 0 || strongNumber)
    }

    /// Numbers as digit strings: "1,100" = "1 100" = "1100"; a decimal tail of zeros ("100.00", "42 750,00") dropped.
    nonisolated static func numberKeys(_ text: String) -> [String] {
        text.matches(of: #/\d[\d\s.,]*\d|\d/#).map { m in
            String(m.output).replacingOccurrences(of: #"[.,]0{1,2}$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"[\s.,]"#, with: "", options: .regularExpression)
        }
    }

    /// Names in a fact, lowercased: capitalised or upper-case words of 3+ letters that are not the first word
    /// ("KARIMOV", "Akfa", "Invest"), Latin or Cyrillic.
    nonisolated static func properNames(_ text: String) -> [String] {
        let words = text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "ʻ" }).map(String.init)
        let common: Set<String> = ["the", "this", "that", "these", "its", "it's", "they", "uzs", "usd", "llc", "ltd",
                                   "inc", "page", "january", "february", "march", "april", "may", "june", "july",
                                   "august", "september", "october", "november", "december", "monday", "sunday"]
        return words.enumerated().compactMap { i, w in
            guard i > 0, w.count >= 3, let f = w.first, f.isUppercase else { return nil }
            let l = normalized(w)
            return common.contains(l) ? nil : String(l.prefix(6))
        }
    }

    /// Mostly Cyrillic letters.
    nonisolated static func isCyrillic(_ text: String) -> Bool {
        var cyr = 0, lat = 0
        for s in text.unicodeScalars.prefix(4000) {
            if (0x0400...0x04FF).contains(s.value) { cyr += 1 } else if s.properties.isAlphabetic, s.isASCII { lat += 1 }
        }
        return cyr > lat
    }

    /// The page is about the topic: it names it (case and spacing ignored, "II" = "2").
    nonisolated static func mentions(_ page: String, topic: String, aliases: [String] = []) -> Bool {
        let h = " " + normalized(page) + " "
        return ([topic] + aliases).contains { name in
            variants(of: normalized(name)).contains { !$0.isEmpty && h.contains($0) }
        }
    }

    /// Merges the same fact found on several pages (≥ 70% shared content words) into one with all its sources.
    nonisolated static func merged(_ facts: [ResearchFact]) -> [ResearchFact] {
        var out: [ResearchFact] = []
        for f in facts {
            let w = Set(contentWords(f.text))
            if let i = out.firstIndex(where: { o in
                o.question == f.question && jaccard(Set(contentWords(o.text)), w) >= 0.7
            }) {
                out[i].sources = Array(Set(out[i].sources + f.sources)).sorted()
            } else {
                out.append(f)
            }
        }
        return out
    }

    // MARK: - Helpers

    nonisolated static func normalized(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "[ʻʼ’‘`']", with: "'", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// The topic's own site: its domain name is the topic, allowing for how names get spelled in domains ("Bridge II" →
    /// bridgell.uz, two edits away). Short names must match closer, so "Uzum" is not uzex.uz.
    nonisolated static func isOfficial(_ host: String, topic: String) -> Bool {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return false }
        let label = (labels.first == "www" && labels.count > 2 ? labels[1] : labels[0]).replacingOccurrences(of: "-", with: "")
        let names = variants(of: normalized(topic)).map { $0.replacingOccurrences(of: " ", with: "") }
            .map { $0.replacingOccurrences(of: "-", with: "") }
        return names.contains { name in
            guard name.count >= 3 else { return false }
            if label == name || (label.count >= 5 && label.hasPrefix(name)) { return true }
            let allowed = min(label.count, name.count) >= 5 ? 2 : (min(label.count, name.count) >= 4 ? 1 : 0)
            return distance(label, name) <= allowed
        }
    }

    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var prev = row[0]
            row[0] = i
            for j in 1...y.count {
                let cur = row[j]
                row[j] = x[i - 1] == y[j - 1] ? prev : min(prev, row[j], row[j - 1]) + 1
                prev = cur
            }
        }
        return row[y.count]
    }

    /// "bridge ii" also matches "bridge 2", "bridge-ii", "bridgeii".
    nonisolated static func variants(of name: String) -> [String] {
        let roman = [("iii", "3"), ("ii", "2"), ("iv", "4")]
        var forms = [name]
        for (r, d) in roman where name.range(of: "\\b\(r)\\b", options: .regularExpression) != nil {
            forms.append(name.replacingOccurrences(of: "\\b\(r)\\b", with: d, options: .regularExpression))
        }
        forms += forms.map { $0.replacingOccurrences(of: " ", with: "-") } + forms.map { $0.replacingOccurrences(of: " ", with: "") }
        return Array(Set(forms.filter { $0.count >= 3 }))
    }

    nonisolated static func contentWords(_ s: String) -> [String] {
        normalized(s).components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 4 && !stop.contains($0) }
            .map { String($0.prefix(6)) }  // stems: "founded"/"founder", "компании"/"компания" meet
    }

    nonisolated static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty || !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(a.union(b).count)
    }

    nonisolated static let stop: Set<String> = [
        "that", "this", "with", "from", "have", "they", "their", "which", "were", "also", "into", "about", "been",
        "will", "more", "than", "page", "states", "according", "company", "это", "который", "которые", "также",
        "было", "были", "является", "компания", "компании", "согласно", "более", "такие", "этот", "эта",
    ]
}
