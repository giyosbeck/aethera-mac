import Foundation

/// Subtitles and plain text from tinyasr's word times (owner 2026-12-20, for a video editor's edits: Whisper's Uzbek was
/// too poor). A cue is at most two lines of `maxLineChars`, on screen at most `maxSeconds`; a pause of `pauseBreak` or a
/// sentence end starts the next one. Times are tinyasr's own word times — nothing is guessed or spread.
enum Subtitles {
    struct Cue: Equatable, Sendable {
        let start: TimeInterval
        let end: TimeInterval
        let lines: [String]
    }

    enum Format: String, CaseIterable, Sendable {
        case srt, vtt, text

        var fileExtension: String { self == .text ? "txt" : rawValue }
    }

    nonisolated static let maxLineChars = 42
    nonisolated static let maxLines = 2
    nonisolated static let maxSeconds = 7.0
    /// A short cue stays this long when the next one leaves room, so it can be read.
    nonisolated static let minSeconds = 1.0
    /// Silence this long between two words ends a cue.
    nonisolated static let pauseBreak = 0.8

    /// Words grouped into cues, in order, never overlapping.
    nonisolated static func cues(_ words: [TinyASR.WordTiming]) -> [Cue] {
        var groups: [[TinyASR.WordTiming]] = []
        var group: [TinyASR.WordTiming] = []
        for word in words where !word.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let first = group.first, let last = group.last {
                let paused = word.startTime - last.endTime >= pauseBreak
                let tooLong = word.endTime - first.startTime > maxSeconds
                let tooWide = lines(group.map(\.word) + [word.word]) == nil
                if paused || tooLong || tooWide {
                    groups.append(group)
                    group = []
                }
            }
            group.append(word)
            if endsSentence(word.word) {
                groups.append(group)
                group = []
            }
        }
        if !group.isEmpty { groups.append(group) }
        return groups.enumerated().map { i, g in
            let start = g[0].startTime
            let next = i + 1 < groups.count ? groups[i + 1][0].startTime : nil
            var end = max(g[g.count - 1].endTime, start + minSeconds)
            if let next { end = min(end, next) }
            // One long word can't be split: it gets a line of its own, wider than the limit.
            return Cue(start: start, end: max(end, start + 0.001), lines: lines(g.map(\.word)) ?? [g.map(\.word).joined(separator: " ")])
        }
    }

    /// The words as one line, or two lines split at the space that keeps them most even; nil when they don't fit in
    /// `maxLines` × `maxLineChars` (a single word always fits — it can't be split).
    nonisolated static func lines(_ words: [String]) -> [String]? {
        let whole = words.joined(separator: " ")
        if whole.count <= maxLineChars || words.count == 1 { return [whole] }
        var best: (top: String, bottom: String, widest: Int)?
        for cut in 1..<words.count {
            let top = words[..<cut].joined(separator: " "), bottom = words[cut...].joined(separator: " ")
            let widest = max(top.count, bottom.count)
            if widest <= maxLineChars, widest < best?.widest ?? .max { best = (top, bottom, widest) }
        }
        return best.map { [$0.top, $0.bottom] }
    }

    nonisolated static func endsSentence(_ word: String) -> Bool {
        guard let last = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'»”)")).last else { return false }
        return ".?!…".contains(last)
    }

    nonisolated static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { i, c in
            "\(i + 1)\n\(stamp(c.start, ",")) --> \(stamp(c.end, ","))\n\(c.lines.joined(separator: "\n"))\n"
        }.joined(separator: "\n")
    }

    nonisolated static func vtt(_ cues: [Cue]) -> String {
        "WEBVTT\n\n" + cues.map { c in
            "\(stamp(c.start, ".")) --> \(stamp(c.end, "."))\n\(c.lines.joined(separator: "\n"))\n"
        }.joined(separator: "\n")
    }

    /// HH:MM:SS,mmm (SRT) or HH:MM:SS.mmm (VTT).
    nonisolated static func stamp(_ seconds: TimeInterval, _ separator: String) -> String {
        let ms = max(0, Int((seconds * 1000).rounded()))
        let h = ms / 3_600_000, m = ms / 60_000 % 60, s = ms / 1000 % 60, rest = ms % 1000
        return String(format: "%02d:%02d:%02d%@%03d", h, m, s, separator, rest)
    }

    /// The file's whole text: subtitles, or the words with tinypar's line and paragraph breaks.
    nonisolated static func render(_ format: Format, words: [TinyASR.WordTiming], paragraphs: String) -> String {
        switch format {
        case .srt: srt(cues(words))
        case .vtt: vtt(cues(words))
        case .text: paragraphs.isEmpty ? "" : paragraphs + "\n"
        }
    }

    /// tinyasr's Uzbek model writes its training letters (ö ğ ç ş ʼ); written Uzbek takes oʻ gʻ ch sh ʼ (U+02BB for the
    /// letters, U+02BC for the tutuq belgisi). `TinyASR.uzbekSpelling` uses a plain apostrophe for the voices; subtitles
    /// are read by people, so they get the real letters — any plain-apostrophe spelling is turned into them too.
    nonisolated static func uzbekLetters(_ text: String) -> String {
        let pairs: [(String, String)] = [("ö", "oʻ"), ("Ö", "Oʻ"), ("ğ", "gʻ"), ("Ğ", "Gʻ"),
                                         ("ç", "ch"), ("Ç", "Ch"), ("ş", "sh"), ("Ş", "Sh")]
        let letters = pairs.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        let okina = letters.replacingOccurrences(of: #"([oOgG])['‘’`ʼ]"#, with: "$1ʻ", options: .regularExpression)
        return okina.replacingOccurrences(of: #"(\p{L})['’](\p{L})"#, with: "$1ʼ$2", options: .regularExpression)
    }
}
