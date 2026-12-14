// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/g2p.py.
import Foundation

/// Russian stressed spelling -> IPA phones with stress (respelling, palatalisation, voicing, reduction).
enum RuG2P {
    static let vowelLetters = Set("аеёиоуыэюя".unicodeScalars)
    static let vowelPhones: [Unicode.Scalar: String] = ["а": "a", "я": "a", "о": "o", "ё": "o", "у": "u", "ю": "u",
                                                        "э": "e", "е": "e", "ы": "ɨ", "и": "i"]
    static let consonantPhones: [Unicode.Scalar: String] = [
        "б": "b", "в": "v", "г": "ɡ", "д": "d", "ж": "ʐ", "з": "z", "й": "j", "к": "k", "л": "l", "м": "m", "н": "n",
        "п": "p", "р": "r", "с": "s", "т": "t", "ф": "f", "х": "x", "ц": "ts", "ч": "tɕ", "ш": "ʂ", "щ": "ɕ",
    ]
    static let softening = Set("еёиюяь".unicodeScalars)
    static let iotated = Set("яюеё".unicodeScalars)
    static let hushing = Set("жшц".unicodeScalars)   // always hard: и -> ɨ, unstressed е -> ɨ
    static let softPhones = Set(RuSymbols.soft.values).union(["tɕ", "ɕ", "j"])
    static let vowelSet = RuSymbols.vowelSet

    /// Ordered cluster respellings that keep the vowel count.
    static let clusters: [(RuRegex, String)] = [
        (#"ть?ся$"#, "ца"),   // учится, учиться
        ("вств", "ств"),   // чувство, здравствуй
        ("стск", "ск"),   // туристский
        (#"н[тд](?=ск|ц)"#, "н"),   // гигантский, голландцы
        ("нтг", "нг"),   // рентген
        ("ндш", "нш"),   // ландшафт
        ("стн", "сн"),   // честный
        ("здн", "зн"),   // поздно
        ("стл", "сл"),   // счастливый
        ("лнц", "нц"),   // солнце
        ("рдц", "рц"),   // сердце
        (#"[тд]ств"#, "цтв"),   // детство
        (#"[тд]ск(?=(ий|ая|ое|ие|ого|ому|ом|ой|ую|их|им|ими|а|у|е)?$)"#, "цк"),   // детский, городской
    ].map { (RuRegex($0.0), $0.1) }
    static let notLetter = RuRegex(#"[^а-яё+]"#)
    static let strayStress = RuRegex(#"\+(?![аеёиоуыэюя])"#)
    static let hardE = RuRegex(#"[бвгджзклмнпрстфхц]\+?э"#)

    /// One written word or hyphenated part.
    struct Unit {
        let text: String   // with stress marks
        let key: String   // without
        let hyphen: Bool   // follows a hyphen: кто-то, скажи-ка
        let stressed: Bool
    }

    /// A phone while the rules run (a class: the rules change segments shared between lists, as Python does).
    final class Segment {
        var phone: String
        var letter: String   // source letter (в is transparent to voicing)
        var context: String   // vowels: "soft", "hard", "hush" (after ж ш ц), "" (no consonant before)
        var stressed: Bool
        var full: Bool   // keeps its quality unstressed
        var last = false   // final vowel of its written word
        var initial = false   // first segment of its written word
        var finalLetter = false   // final segment of its written word
        var loan = false   // word has a hard е (respelled э after a consonant)
        var unit = 0

        init(_ phone: String, _ letter: String = "", _ context: String = "", _ stressed: Bool = false, _ full: Bool = false) {
            self.phone = phone
            self.letter = letter
            self.context = context
            self.stressed = stressed
            self.full = full
        }
    }

    /// Lexicon and cluster respellings; stress kept by vowel index.
    static func respell(_ word: String) -> String {
        let plain = RuText.replace(word, "+", "")
        var spelled = RuLexicon.words[plain] ?? stem(plain) ?? plain
        for (pattern, replacement) in clusters { spelled = pattern.sub(spelled, template: replacement) }
        if RuText.hasSuffix(spelled, anyOf: ["ого", "его"]) && !RuLexicon.keepG.contains(plain) {
            spelled = spelled.py(nil, -2) + "во"   // нового, его: genitive г -> в
        }
        return RuText.same(spelled, plain) ? word : restress(word, spelled)
    }

    static func stem(_ plain: String) -> String? {
        let s = Array(plain.unicodeScalars)
        for cut in stride(from: s.count, to: 0, by: -1) {
            let stem = RuText.string(s[0..<cut]), ending = RuText.string(s[cut...])
            if let respelled = RuLexicon.nounStems[stem], RuLexicon.nounEndings.contains(ending) { return respelled + ending }
            if let respelled = RuLexicon.adjectiveStems[stem], RuLexicon.adjectiveEndings.contains(ending) {
                return respelled + ending
            }
        }
        return nil
    }

    static func restress(_ source: String, _ target: String) -> String {
        var marks = Set<Int>()
        var count = 0, mark = false
        for c in source.unicodeScalars {
            if c == "+" {
                mark = true
            } else if vowelLetters.contains(c) {
                if mark { marks.insert(count) }
                count += 1
                mark = false
            }
        }
        var out = ""
        count = 0
        for c in target.unicodeScalars {
            if vowelLetters.contains(c) {
                if marks.contains(count) { out += "+" }
                count += 1
            }
            out.unicodeScalars.append(c)
        }
        return out
    }

    /// Letters (with "+" marks) of one word -> raw segments.
    static func spell(_ word: String) -> [Segment] {
        var letters: [Unicode.Scalar] = []
        var stressed = Set<Int>()
        for c in word.unicodeScalars {
            if c == "+" { stressed.insert(letters.count) } else { letters.append(c) }
        }
        if stressed.isEmpty { stressed = Set(letters.indices.filter { letters[$0] == "ё" }) }
        var out: [Segment] = []
        for (i, c) in letters.enumerated() {
            let before: Unicode.Scalar? = i > 0 ? letters[i - 1] : nil
            let after: Unicode.Scalar? = i + 1 < letters.count ? letters[i + 1] : nil
            if var phone = consonantPhones[c] {
                if let softened = RuSymbols.soft[phone], let after, softening.contains(after) { phone = softened }
                out.append(Segment(phone, String(c)))
            } else if var quality = vowelPhones[c] {
                let context: String
                if let before, consonantPhones[before] != nil {
                    if hushing.contains(before) {
                        context = c == "э" ? "hard" : "hush"   // э only in respelled loanwords
                        if c == "и" { quality = "ɨ" }
                    } else {
                        context = softPhones.contains(out[out.count - 1].phone) ? "soft" : "hard"
                    }
                } else if iotated.contains(c) || ((before == "ь" || before == "ъ") && (c == "и" || c == "о")) {
                    out.append(Segment("j"))
                    context = "soft"
                } else {
                    context = ""
                }
                out.append(Segment(quality, String(c), context, stressed.contains(i), c == "ё" && !stressed.contains(i)))
            }
        }
        out.last { vowelSet.contains($0.phone) }?.last = true
        out.first?.initial = true
        out.last?.finalLetter = true
        return out
    }

    static func units(_ word: String) -> [Unit] {
        RuText.split(RuText.lower(word), "-").enumerated().compactMap { index, part in
            let text = strayStress.sub(notLetter.sub(part, template: ""), template: "")
            let key = RuText.replace(text, "+", "")
            guard !key.isEmpty else { return nil }
            return Unit(text: text, key: key, hyphen: index > 0, stressed: RuText.contains(text, "+") || RuText.contains(key, "ё"))
        }
    }

    /// Written units -> phonetic words (each stressed host with its clitics).
    static func groups(_ units: [Unit]) -> [[Unit]] {
        var groups: [[Unit]] = []
        var pending: [Unit] = []
        for unit in units {
            if unit.stressed {
                groups.append(pending + [unit])
                pending = []
            } else if let lastGroup = groups.last, pending.isEmpty,
                      unit.hyphen || RuLexicon.enclitics.contains(unit.key)
                        || (lastGroup[lastGroup.count - 1].stressed && RuLexicon.proclitics.contains(lastGroup[lastGroup.count - 1].key)) {
                groups[groups.count - 1].append(unit)
            } else {
                pending.append(unit)
            }
        }
        if !pending.isEmpty {
            if groups.isEmpty { groups.append(pending) } else { groups[groups.count - 1] += pending }
        }
        return groups
    }

    static func segments(_ units: [Unit]) -> [Segment] {
        var segments: [Segment] = []
        for (number, unit) in units.enumerated() {
            let text = respell(unit.text)
            let spelled = spell(text)
            let full = RuLexicon.nonreducing.contains(unit.key) && !unit.hyphen
            let loan = hardE.search(text) != nil
            for s in spelled {
                s.unit = number
                s.loan = loan
                s.full = s.full || (full && s.phone == "o")
            }
            if let first = spelled.first, vowelSet.contains(first.phone), let previous = segments.last,
               !vowelSet.contains(previous.phone), !softPhones.contains(previous.phone) {   // к игре, в огороде
                first.context = "hard"
                if first.phone == "i" { first.phone = "ɨ" }
            }
            segments += spelled
        }
        return segments
    }

    /// Regressive palatalisation (с сестрой, женщина, есть, песня).
    static func soften(_ segments: [Segment]) {
        guard segments.count >= 2 else { return }
        for i in stride(from: segments.count - 2, through: 0, by: -1) {
            let s = segments[i], following = segments[i + 1]
            guard let soft = RuSymbols.soft[s.phone] else { continue }
            if following.phone == soft || (s.unit == following.unit
                && ((s.phone == "n" && (following.phone == "tɕ" || following.phone == "ɕ"))
                    || ((s.phone == "s" || s.phone == "z") && ["tʲ", "dʲ", "nʲ"].contains(following.phone)
                        && !s.initial && !s.loan))) {
                s.phone = soft
            }
        }
    }

    /// Soft/hard г before к or ч becomes х (легко, мягкий).
    static func velar(_ segments: [Segment]) {
        for (s, following) in zip(segments, segments.dropFirst())
        where (s.phone == "ɡ" || s.phone == "ɡʲ") && ["k", "kʲ", "tɕ"].contains(following.phone) && s.unit == following.unit {
            s.phone = s.phone == "ɡ" ? "x" : "xʲ"
        }
    }

    /// Regressive voicing assimilation and final devoicing (в is transparent).
    static func voicing(_ segments: [Segment]) {
        var state: String? = "voiceless"   // word-final devoicing
        for s in segments.reversed() {
            guard RuSymbols.obstruents.contains(s.phone) else { state = nil; continue }
            if state == "voiceless" {
                s.phone = RuSymbols.voicelessPartner[s.phone] ?? s.phone
            } else if state == "voiced" {
                s.phone = RuSymbols.voicedPartner[s.phone] ?? s.phone
            }
            if s.letter != "в" { state = RuSymbols.voiceless.contains(s.phone) ? "voiceless" : "voiced" }
        }
    }

    /// Geminates and assimilated sibilant/affricate clusters collapse inside a word; across a word or clitic
    /// boundary the length stays (в футболке, с собой) but sibilant place still assimilates (с шумом -> ʂ ʂ).
    static func merge(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for s in segments {
            let phone = s.phone
            guard let prev = out.last, !vowelSet.contains(prev.phone), !vowelSet.contains(phone) else {
                out.append(s)
                continue
            }
            let previous = prev.phone
            let sibilant = ["s", "sʲ", "ʂ"].contains(previous), sOrSoft = previous == "s" || previous == "sʲ"
            let zOrSoft = previous == "z" || previous == "zʲ"
            if prev.unit == s.unit {
                if phone == previous { continue }
                if (sibilant && (phone == "tɕ" || phone == "ɕ")) || (sOrSoft && phone == "ʂ") || (zOrSoft && phone == "ʐ")
                    || (["t", "tʲ", "d", "dʲ"].contains(previous) && (phone == "ts" || phone == "tɕ")) {
                    prev.phone = phone == "tɕ" && sibilant ? "ɕ" : phone
                } else {
                    out.append(s)
                }
            } else {
                if (sOrSoft && phone == "ʂ") || (zOrSoft && phone == "ʐ") || (sibilant && phone == "ɕ") {
                    prev.phone = phone
                } else if sibilant && phone == "tɕ" {
                    prev.phone = "ɕ"
                }
                out.append(s)
            }
        }
        return out
    }

    /// Unstressed vowel reduction relative to the stressed vowel.
    static func reduce(_ segments: [Segment]) {
        let vowels = segments.indices.filter { vowelSet.contains(segments[$0].phone) }
        guard let stress = vowels.first(where: { segments[$0].stressed }) else { return }   // clitics only
        for (k, i) in vowels.enumerated() {
            let s = segments[i]
            if s.stressed || s.full { continue }
            let position = i > stress ? "post" : (k + 1 < vowels.count && vowels[k + 1] == stress ? "pre1" : "pre")
            let following = i + 1 < segments.count ? segments[i + 1].phone : ""
            let beforeFinalJe = i + 2 < segments.count && segments[i + 1].phone == "j" && segments[i + 2].finalLetter
                && segments[i + 2].letter == "е" && segments[i + 2].unit == s.unit
            s.phone = reduced(s, position, softPhones.contains(following), beforeFinalJe)
        }
    }

    static func reduced(_ s: Segment, _ position: String, _ beforeSoft: Bool, _ beforeFinalJe: Bool) -> String {
        let quality = s.phone, context = s.context
        if quality == "u" || quality == "i" || quality == "ɨ" { return quality }
        if quality == "e" && position == "post"
            && ((s.finalLetter && context == "hush") || (beforeFinalJe && (context == "soft" || context == "hush"))) {
            return "ə"
        }
        if context == "soft" {   // ə in a final syllable (тётя, вишням), i before a soft consonant (память)
            return quality == "a" && position == "post" && s.last && !beforeSoft ? "ə" : "i"
        }
        if quality == "e" { return context == "" || context == "hard" ? "e" : "ɨ" }   // эпизод, интернет
        if position == "pre1" || (position == "pre" && context == "") { return "ɐ" }
        return "ə"
    }

    /// Stressed words of one phrase -> phonetic words [(phone, stress)].
    static func phrasePhones(_ words: [String]) -> [[(String, Int)]] {
        var out: [[(String, Int)]] = []
        for group in groups(words.flatMap(units)) {
            var segments = self.segments(group)
            velar(segments)
            voicing(segments)
            soften(segments)
            segments = merge(segments)
            reduce(segments)
            if !segments.isEmpty { out.append(segments.map { ($0.phone, $0.stressed ? 1 : 0) }) }
        }
        return out
    }
}
