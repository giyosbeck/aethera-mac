// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/tokenize.py and the reading order of
// `_BaseSynthesizer.synthesize` in infer.py. Stress data from ruaccent (MIT), Copyright 2026 Denis Petrov.
import Foundation

/// Russian text -> the token ids and stress levels tiny-voca-ru was trained on, exactly as the pinned Python
/// frontend writes them with stress="lite" (dictionary + accent.onnx; no homograph model).
///
///     for sentence in frontend.sentences(text) {
///         read(sentence)   // phonemize; over 500 ids -> splitClause(sentence), each part read the same way
///     }
///
/// Not thread-safe: use it from one queue (the accent model keeps a per-word cache).
final class RussianFrontend: @unchecked Sendable {
    let stress: RuLiteStress

    /// `directory` = models/tiny-voca-ru/frontend (stress.txt.gz, accent.onnx).
    init(directory: URL) throws {
        let dictionary = try RuStressDictionary(gzipURL: directory.appendingPathComponent("stress.txt.gz"))
        let model = try RuAccentModel(url: directory.appendingPathComponent("accent.onnx"))
        stress = RuLiteStress(dictionary: dictionary, model: model)
        // Build the tables and compile the patterns a sentence goes through now, not on the first reply, and refuse
        // to load if a pattern failed to compile (the parity tests check no pattern fails on any fixture text).
        for sentence in (try? normalizedSentences("Привет, мир! В 9:30 было 5 км, 15% и $3 — т.е. XX век, Gmail, МИД."))
            ?? [] {
            _ = try? phonemize(sentence)
        }
        if let failed = RuRegex.failures.all.first { throw RussianFrontendError.badData("regex: \(failed)") }
    }

    /// The normalised sentences synthesize() reads, in order. A sentence whose numbers Python cannot say
    /// (it raises on 10^15 and more) is left out here instead of failing the whole text.
    func sentences(_ text: String) -> [String] {
        autoreleasepool {   // NSRegularExpression leaves autoreleased objects; free them per call
            RuTokenize.splitSentences(RuTokenize.ensureTerminalPunctuation(text)).flatMap { raw in
                (try? RuTokenize.splitSentences(RuNormalize.rules(raw))) ?? []
            }
        }
    }

    /// The same as `sentences`, but throws where Python raises (`unreadable`), for the parity tests.
    func normalizedSentences(_ text: String) throws -> [String] {
        try autoreleasepool {
            try RuTokenize.splitSentences(RuTokenize.ensureTerminalPunctuation(text)).flatMap { raw in
                RuTokenize.splitSentences(try RuNormalize.rules(raw))
            }
        }
    }

    /// `accentuate(sentence, stress="lite", normalize="none")`: cleaned, "+"-stressed text.
    func accentuate(_ sentence: String) throws -> String {
        try autoreleasepool { try stress.accentuate(try RuClean.clean(sentence)) }
    }

    /// `phonemize(sentence, stress="lite", normalize="none")`.
    func phonemize(_ sentence: String) throws -> Phonemized {
        guard !Py.strip(sentence).isEmpty else { throw RussianFrontendError.emptyText }
        return try autoreleasepool { try RuTokenize.tokenize(RuTokenize.pieces(try accentuate(sentence))) }
    }

    /// `split_clause`: after , ; : — or else in half by words; [] for one word.
    func splitClause(_ piece: String) -> [String] { RuTokenize.splitClause(piece) }
}

/// tokenize.py: pieces, tokens with <bos>/<sp>/<eos>, sentence and clause splitting.
enum RuTokenize {
    enum Piece {
        case mark(String)
        case words([[(String, Int)]])
    }

    static let token = RuRegex(#"[\#(RuClean.punctuationClass)]|[^\s\#(RuClean.punctuationClass)]+"#)
    static let space = RuRegex(#"[\s\ufeff]+"#)
    static let sentenceEnd = RuRegex(#"(?:(?<=[.!?…])|(?<=[.!?…]["')\]»“]))\s+(?=["'(\[«„]?\+?[A-ZА-ЯЁ0-9])"#)
    static let notAnEnd = RuRegex(
        #"(?:(?i:\b(?:тыс|млн|млрд|руб|коп|долл|ул|пр|просп|пер|наб|пл|обл|кв|корп|стр|рис|табл|см|ср|"#
            + #"напр|проф|акад|доц|им|св|гр|тел|др|т\.\s?е|т\.\s?д|т\.\s?п|т\.\s?к|т\.\s?н|"#
            + #"г|д|п|т|ч|р|в|с|н))|\b[A-ZА-ЯЁ])\.$"#)
    static let clauseEnd = RuRegex(#"(?<=[,;:—])\s+"#)
    static let textEnd = RuRegex(#"[\s\ufeff]+$"#)
    static let closing = "\"'”’)]»"
    static let terminal: Set<String> = [".", "!", "?"]
    static let pause: Set<String> = [",", ";", ":", "—"]
    static let pauseOrTerminal = pause.union(terminal)

    /// Stressed text -> punctuation marks and runs of phonetic words.
    static func pieces(_ cleaned: String) -> [Piece] {
        var out: [Piece] = []
        var words: [String] = []
        func flush() {
            if !words.isEmpty {
                let phrase = RuG2P.phrasePhones(words).filter { !$0.isEmpty }
                if !phrase.isEmpty { out.append(.words(phrase)) }
                words.removeAll()
            }
        }
        for t in token.findall(cleaned) {
            if RuSymbols.punctuationSet.contains(t) {
                flush()
                out.append(.mark(t))
            } else {
                words.append(t)
            }
        }
        flush()
        return out
    }

    /// Pieces -> ids: <bos>, phones with <sp> between words, pauses folded the way the model saw them, <eos>.
    static func tokenize(_ pieces: [Piece]) throws -> Phonemized {
        var lastSpeech = -1
        for (index, piece) in pieces.enumerated() {
            if case .words(let words) = piece, words.contains(where: { !$0.isEmpty }) { lastSpeech = index }
        }
        var symbols = [RuSymbols.bos], levels = [0], unknown: [String] = []
        var seenSpeech = false
        func lastSignificant() -> String { symbols.last { $0 != "\"" } ?? RuSymbols.bos }
        func popTrailingPauses(onlyComma: Bool) {
            while symbols.count > 1, let last = symbols.last, onlyComma ? last == "," : pause.contains(last) {
                symbols.removeLast()
                levels.removeLast()
            }
        }
        for (index, piece) in pieces.enumerated() {
            switch piece {
            case .mark(let value):
                let speechFollows = index < lastSpeech
                if value == "'" { continue }
                var token = value
                if value == "(" || value == ")" || value == "—" {
                    if !(seenSpeech && speechFollows) || pauseOrTerminal.contains(lastSignificant()) { continue }
                    token = ","
                } else if value == "…" {
                    if speechFollows {
                        if !seenSpeech || pauseOrTerminal.contains(lastSignificant()) { continue }
                        token = ","
                    } else {
                        let laterTerminal = pieces[(index + 1)...].contains {
                            if case .mark(let v) = $0 { return v == "!" || v == "?" } else { return false }
                        }
                        if laterTerminal { continue }
                        token = "."
                    }
                } else if terminal.contains(value) && speechFollows {
                    if !seenSpeech || pauseOrTerminal.contains(lastSignificant()) { continue }
                    token = ","
                }
                if pause.contains(token) {
                    if !seenSpeech { continue }
                    if (token == ";" || token == ":") && symbols.last == "," { popTrailingPauses(onlyComma: true) }
                    if pauseOrTerminal.contains(lastSignificant()) { continue }
                } else if terminal.contains(token) {
                    popTrailingPauses(onlyComma: false)
                    if terminal.contains(lastSignificant()) { continue }
                }
                if symbols.last != token {   // "!!" -> "!"
                    symbols.append(token)
                    levels.append(0)
                }
            case .words(let words):
                for word in words where !word.isEmpty {
                    if let last = symbols.last, RuSymbols.phoneSet.contains(last) || last == RuSymbols.unk {
                        symbols.append(RuSymbols.sp)
                        levels.append(0)
                    }
                    for (phone, level) in word {
                        var phone = phone
                        if !RuSymbols.phoneSet.contains(phone) {
                            unknown.append(phone)
                            phone = RuSymbols.unk
                        }
                        symbols.append(phone)
                        levels.append(level)
                        seenSpeech = true
                    }
                }
            }
        }
        symbols.append(RuSymbols.eos)
        levels.append(0)
        guard symbols.contains(where: { RuSymbols.phoneSet.contains($0) || $0 == RuSymbols.unk }) else {
            throw DizioneError.nothingToPronounce
        }
        return Phonemized(symbols: symbols, ids: symbols.map { RuSymbols.symbolToID[$0]! }, stress: levels,
                          unknown: unknown)
    }

    static func hasAlnum(_ s: String) -> Bool { s.unicodeScalars.contains(where: Py.isAlnumChar) }

    /// Sentences, not broken after abbreviations or initials.
    static func splitSentences(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for piece in sentenceEnd.split(Py.strip(space.sub(text, template: " "))) {
            current = current.isEmpty ? piece : "\(current) \(piece)"
            if notAnEnd.search(RuText.replace(current, "+", "")) == nil {
                parts.append(current)
                current = ""
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts.filter(hasAlnum)
    }

    /// A final "." when the text ends without one (the model cuts the last word off otherwise).
    static func ensureTerminalPunctuation(_ text: String) -> String {
        let body = textEnd.sub(text, template: "")
        if body.isEmpty { return text }
        let last = space.split(body).last ?? ""
        let marked: Bool
        if hasAlnum(last) {
            let end = RuText.string(RuText.rstrip(last, closing).unicodeScalars.suffix(1))
            marked = !end.isEmpty && ".!?…,;:".unicodeScalars.contains(end.unicodeScalars.first!)
        } else {
            marked = last.unicodeScalars.contains { ".!?…".unicodeScalars.contains($0) } || [",", ";", ":"].contains(last)
        }
        return marked ? text : body + "."
    }

    /// A sentence too long for one call: after clause marks, or else in half by words; [] for one word.
    static func splitClause(_ text: String) -> [String] {
        let clauses = clauseEnd.split(text)
        if clauses.count > 1 { return clauses }
        let words = RuText.split(text, " ")
        if words.count < 2 { return [] }
        let half = (words.count + 1) / 2
        return [words[0..<half].joined(separator: " "), words[half...].joined(separator: " ")]
    }
}
