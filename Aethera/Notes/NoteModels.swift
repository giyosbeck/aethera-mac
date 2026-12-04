// Adapted from Coucou (https://github.com/Louis-CFM/coucou), MIT License, Copyright (c) 2026 Louis Raillé — NotchBuddy/Sources/App/NoteModels.swift. See THIRD_PARTY_NOTICES.md.
import Foundation

/// A word with its place in the recording (seconds from the start).
struct TimedWord: Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// A stretch of audio where one voice speaks, from the diarizer.
struct SpeakerTurn: Hashable, Sendable {
    var speaker: String
    var start: Double
    var end: Double
    /// The voice's fingerprint on this stretch (empty when unknown).
    var embedding: [Float] = []
}

/// Someone in the note: the owner ("Me", the microphone) or a voice the diarizer told apart.
struct NoteSpeaker: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var isMe = false
}

/// One turn of speech in the transcript.
struct NoteLine: Codable, Hashable, Sendable {
    var speaker: String
    var start: Double
    var end: Double
    var text: String
}

/// Builds the transcript from the words of the two channels (pure, tested in NotesTests):
/// the microphone is the owner, the Mac's sound is the others, told apart by the diarizer.
enum NoteBuilder {
    /// Words further apart than this start a new line.
    static let pause = 1.4
    /// A line never gets longer than this, so the transcript stays readable.
    static let maxLineSeconds = 40.0
    static let meID = "me"
    static let othersID = "others"

    /// Each word given to the voice speaking at that moment (or the nearest one within 2 s, else `fallback`).
    static func assign(_ words: [TimedWord], to turns: [SpeakerTurn], fallback: String) -> [(speaker: String, word: TimedWord)] {
        words.map { word -> (speaker: String, word: TimedWord) in
            let mid = (word.start + word.end) / 2
            if let turn = turns.first(where: { mid >= $0.start && mid <= $0.end }) { return (turn.speaker, word) }
            let nearest = turns.min { distance(mid, $0) < distance(mid, $1) }
            if let nearest, distance(mid, nearest) < 2 { return (nearest.speaker, word) }
            return (fallback, word)
        }
    }

    private static func distance(_ t: Double, _ turn: SpeakerTurn) -> Double {
        t < turn.start ? turn.start - t : (t > turn.end ? t - turn.end : 0)
    }

    /// Consecutive words of one speaker, close in time, make one line.
    static func lines(from words: [(speaker: String, word: TimedWord)]) -> [NoteLine] {
        words.reduce(into: [NoteLine]()) { out, pair in
            let (speaker, word) = pair
            if let last = out.last, last.speaker == speaker, word.start - last.end < pause,
               word.end - last.start < maxLineSeconds {
                out[out.count - 1] = NoteLine(speaker: speaker, start: last.start, end: word.end,
                                              text: last.text + " " + word.text)
            } else {
                out.append(NoteLine(speaker: speaker, start: word.start, end: word.end, text: word.text))
            }
        }
    }

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// The echo found word by word: three or more of the owner's words in a row that the others said in the same order
    /// at the same moment (one word heard differently or missed does not break the run). Catches what the level check
    /// lets through when the speakers are very loud.
    static func removingEchoWords(_ mine: [TimedWord], others: [TimedWord],
                                  window: Double = 1.2, minRun: Int = 3) -> [TimedWord] {
        let a = mine.map { tokens($0.text).joined() }
        let b = others.map { tokens($0.text).joined() }
        var echo = [Bool](repeating: false, count: mine.count)
        var i = 0
        while i < mine.count {
            var span = 0
            if !a[i].isEmpty {
                for j in others.indices where b[j] == a[i] && abs(others[j].start - mine[i].start) <= window {
                    var x = i + 1, y = j + 1, run = 1
                    while x < mine.count && y < others.count {
                        if a[x] == b[y] {
                            run += 1; x += 1; y += 1
                        } else if y + 1 < others.count && a[x] == b[y + 1] {
                            y += 1          // a word the microphone missed
                        } else if x + 1 < mine.count && a[x + 1] == b[y] {
                            x += 1          // a word the microphone heard in more
                        } else if x + 1 < mine.count && y + 1 < others.count && a[x + 1] == b[y + 1] {
                            x += 1; y += 1  // a word heard differently
                        } else {
                            break
                        }
                    }
                    guard run >= minRun else { continue }
                    // The rest of their sentence, heard too differently to match, is the echo as well.
                    var k = max(j, y - 1)
                    while k + 1 < others.count && others[k + 1].start - others[k].end < 0.6 { k += 1 }
                    let until = others[min(k, others.count - 1)].end + 0.3
                    while x < mine.count && mine[x].start <= until && mine[x].start - mine[x - 1].end < 0.6 { x += 1 }
                    span = max(span, x - i)
                }
            }
            if span > 0 {
                for k in i..<(i + span) { echo[k] = true }
                i += span
            } else {
                i += 1
            }
        }
        return zip(mine, echo).filter { !$0.1 }.map(\.0)
    }

    /// What the level check and the word runs leave at the edges of the others' sentences: a lone word of theirs
    /// ("Sure,", "decide.") heard by the mic at the same moment (≤ 0.4 s apart — the echo arrives within half a second,
    /// test call 2026-11-17). The owner saying the same word on his own is seconds away, and stays.
    static func removingEchoEdges(_ mine: [TimedWord], others: [TimedWord], within: Double = 0.4) -> [TimedWord] {
        mine.filter { word in
            let token = tokens(word.text).joined()
            return token.isEmpty || !others.contains { tokens($0.text).joined() == token && abs($0.start - word.start) <= within }
        }
    }

    /// A voice heard only in short bits ("Yeah.", "Sure.") is almost always someone already there: such bits are too
    /// short for the diarizer to recognise the voice. Each bit goes to the closest real voice (by fingerprint, else the
    /// nearest in time). A voice is real once it speaks 3 s in a row, or long enough overall.
    static let fragmentLongest = 3.0

    static func mergingFragments(_ turns: [SpeakerTurn]) -> [SpeakerTurn] {
        var total: [String: Double] = [:], longest: [String: Double] = [:]
        for turn in turns {
            let length = turn.end - turn.start
            total[turn.speaker, default: 0] += length
            longest[turn.speaker] = max(longest[turn.speaker] ?? 0, length)
        }
        guard total.count > 1 else { return turns }
        let all = total.values.reduce(0, +)
        let solid = Set(total.keys.filter { (longest[$0] ?? 0) >= fragmentLongest || (total[$0] ?? 0) >= max(20, all * 0.1) })
        guard !solid.isEmpty, solid.count < total.count else { return turns }

        // Each real voice's fingerprint: the mean of its turns', longer turns counting more.
        var centroids: [String: [Float]] = [:]
        for speaker in solid {
            let own = turns.filter { $0.speaker == speaker && !$0.embedding.isEmpty }
            guard let dim = own.first?.embedding.count else { continue }
            let sum = own.reduce(into: [Float](repeating: 0, count: dim)) { acc, turn in
                let unit = normalized(turn.embedding)
                guard unit.count == dim else { return }
                let weight = Float(turn.end - turn.start)
                for k in acc.indices { acc[k] += unit[k] * weight }
            }
            centroids[speaker] = normalized(sum)
        }
        let solidTurns = turns.filter { solid.contains($0.speaker) }
        return turns.map { turn in
            guard !solid.contains(turn.speaker) else { return turn }
            if !turn.embedding.isEmpty, centroids.count == solid.count {
                let unit = normalized(turn.embedding)
                if let best = centroids.max(by: { dot(unit, $0.value) < dot(unit, $1.value) }) {
                    return SpeakerTurn(speaker: best.key, start: turn.start, end: turn.end, embedding: turn.embedding)
                }
            }
            let mid = (turn.start + turn.end) / 2
            guard let nearest = solidTurns.min(by: { distance(mid, $0) < distance(mid, $1) }) else { return turn }
            return SpeakerTurn(speaker: nearest.speaker, start: turn.start, end: turn.end, embedding: turn.embedding)
        }
    }

    private static func normalized(_ v: [Float]) -> [Float] {
        let norm = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? v.map { $0 / norm } : v
    }

    private static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return -1 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// A call: the owner's lines (echo already removed from `mine`) and the others', in time order. Without turns
    /// (no diarizer) the others are one speaker, "Them"; with turns each voice is "Speaker 1", "Speaker 2"… in the
    /// order they first speak.
    static func build(mine: [TimedWord], others: [TimedWord], turns: [SpeakerTurn])
        -> (speakers: [NoteSpeaker], lines: [NoteLine]) {
        let myLines = lines(from: mine.map { (meID, $0) })
        let theirLines = lines(from: assign(others, to: turns, fallback: othersID))
        let all = (myLines + theirLines).sorted { $0.start < $1.start }
        return named(all, me: !myLines.isEmpty, diarized: !turns.isEmpty)
    }

    /// One recording for everyone (a file, people around one Mac): the diarizer tells the voices apart.
    static func buildRoom(words: [TimedWord], turns: [SpeakerTurn]) -> (speakers: [NoteSpeaker], lines: [NoteLine]) {
        named(lines(from: assign(words, to: turns, fallback: othersID)), me: false, diarized: !turns.isEmpty)
    }

    /// Stable ids and names: "Me" first, then each other voice by first appearance.
    private static func named(_ all: [NoteLine], me: Bool, diarized: Bool) -> (speakers: [NoteSpeaker], lines: [NoteLine]) {
        var speakers: [NoteSpeaker] = me ? [NoteSpeaker(id: meID, name: "Me", isMe: true)] : []
        var ids: [String: String] = [:]
        let renamed = all.map { line -> NoteLine in
            guard line.speaker != meID else { return line }
            if let id = ids[line.speaker] {
                return NoteLine(speaker: id, start: line.start, end: line.end, text: line.text)
            }
            let number = speakers.filter { !$0.isMe }.count + 1
            let id = "s\(number)"
            ids[line.speaker] = id
            let single = !diarized
            speakers.append(NoteSpeaker(id: id, name: single ? (me ? "Them" : "Speaker") : "Speaker \(number)"))
            return NoteLine(speaker: id, start: line.start, end: line.end, text: line.text)
        }
        return (speakers, renamed)
    }

    /// "1:05:09" / "4:07".
    static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
            : String(format: "%d:%02d", t / 60, t % 60)
    }

    /// "Me: …" lines, the way the summarizer and the raw transcript file read them.
    static func plain(_ lines: [NoteLine], speakers: [NoteSpeaker]) -> String {
        let names = Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0.name) })
        return lines.map { "[\(clock($0.start))] \(names[$0.speaker] ?? $0.speaker): \($0.text)" }
            .joined(separator: "\n")
    }

    /// Words with times spread evenly over a piece whose model gives no word times (the Uzbek one, through
    /// `UzbekTranscriber`): the echo check and the speaker assignment then work per piece, roughly.
    static func spread(_ text: String, start: Double, end: Double) -> [TimedWord] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, end > start else { return [] }
        let step = (end - start) / Double(words.count)
        return words.enumerated().map { i, w in
            TimedWord(text: w, start: start + Double(i) * step, end: start + Double(i + 1) * step)
        }
    }
}
