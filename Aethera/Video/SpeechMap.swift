import Foundation

/// What was said in a source and how loud it was: everything the cuts are decided from.
struct SpeechMap: Codable, Equatable, Sendable {
    var words: [SpokenWord]
    /// Loudness in dBFS, one value per `step` seconds.
    var levels: [Float] = []
    /// "uz", "ru", "en" as the speech model heard it.
    var language = ""

    static let step = 0.02
    /// Air kept around speech: the last consonant of a word is quiet and must not be cut (owner 2026-10-31).
    static let before = 0.15
    static let after = 0.35

    /// The loudness of 16 kHz samples.
    static func levels(_ samples: [Float], rate: Double = 16_000) -> [Float] {
        let size = Int(rate * step)
        guard size > 0 else { return [] }
        return stride(from: 0, to: samples.count, by: size).map { from in
            let to = min(from + size, samples.count)
            var sum: Float = 0
            for i in from..<to { sum += samples[i] * samples[i] }
            return 10 * log10(max(sum / Float(to - from), 1e-9))
        }
    }

    /// How loud this voice is when it sounds: the upper quarter of the levels inside words (breaths lie inside them too, and
    /// in a quiet recording the room itself would pass for a voice).
    var voice: Float {
        let inside = words.flatMap { slice($0.start, $0.end) }.sorted()
        return inside.isEmpty ? -30 : inside[inside.count * 3 / 4]
    }

    /// The model often starts a word at the end of the word before, silence and all: a video would open on two mute seconds.
    /// Words begin and end where the voice does; a click of the lips is not a voice.
    func tightened() -> SpeechMap {
        guard !levels.isEmpty else { return self }
        let limit = voice - 9, sure = 4
        var out = self
        out.words = words.map { word in
            guard word.end - word.start > 0.4 else { return word }
            let loud = Array(slice(word.start, word.end).map { $0 > limit })
            guard let first = loud.indices.first(where: { i in i + sure <= loud.count && loud[i..<i + sure].allSatisfy(\.self) }),
                  let last = loud.lastIndex(of: true) else { return word }
            let start = word.start + Double(first) * Self.step, end = word.start + Double(last + 1) * Self.step
            return SpokenWord(text: word.text, start: start - word.start > 0.2 ? start - 0.02 : word.start, end: word.end - end > 0.3 ? end + 0.05 : word.end)
        }
        return out
    }

    private func slice(_ from: Double, _ to: Double) -> ArraySlice<Float> {
        let a = min(max(0, Int(from / Self.step)), levels.count), b = min(max(a, Int(to / Self.step)), levels.count)
        return levels[a..<b]
    }

    /// Something as loud as the voice between two words: speech the model missed, a laugh, a demo's sound. Never cut.
    private func isLoud(_ from: Double, _ to: Double, _ limit: Float) -> Bool {
        let s = slice(from, to)
        guard !s.isEmpty else { return false }
        return Double(s.lazy.filter { $0 > limit }.count) * Self.step > max(0.25, (to - from) * 0.2)
    }

    /// The silent stretches of the source longer than `pause`, with the air around speech left in.
    func pauses(longerThan pause: Double, seconds: Double) -> [ClosedRange<Double>] {
        guard let first = words.first, let last = words.last else { return [] }
        var gaps: [(Double, Double)] = [(0, first.start - Self.before)]
        for (a, b) in zip(words, words.dropFirst()) where b.start - a.end > pause {
            gaps.append((a.end + Self.after, b.start - Self.before))
        }
        gaps.append((last.end + Self.after, seconds))
        // Once for all of them: it reads the whole recording.
        let limit = voice - 8
        return gaps.filter { $0.1 - $0.0 > 0.1 && !isLoud($0.0, $0.1, limit) }.map { $0.0...$0.1 }
    }

    /// "Eee", "um", "ну вот": sounds that carry nothing, in the three languages Aethera hears.
    static let fillers: Set<String> = [
        "um", "uh", "uhm", "umm", "erm", "hmm", "mm", "mmm", "ah", "eh",
        "э", "ээ", "эээ", "эм", "мм", "ммм", "гм", "аа", "ааа",
        "e", "ee", "eee", "hm", "hmmm", "aaa", "mhm",
    ]

    static func bare(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
    }

    /// Where to cut out words `from...to` (indices): from the middle of the air before to the middle of the air after, so
    /// neither neighbour loses a sound.
    func range(ofWords from: Int, _ to: Int, seconds: Double) -> ClosedRange<Double>? {
        guard words.indices.contains(from), words.indices.contains(to), from <= to else { return nil }
        let first = words[from], last = words[to]
        let left = from > 0 ? words[from - 1].end : 0
        let right = to + 1 < words.count ? words[to + 1].start : seconds
        let start = max(left, min(first.start, max((left + first.start) / 2, first.start - Self.before)))
        let end = min(right, max(last.end, min((last.end + right) / 2, last.end + Self.after)))
        return start < end ? start...end : nil
    }
}
