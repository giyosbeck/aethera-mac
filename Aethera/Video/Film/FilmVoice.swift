import AVFoundation

/// The voice of one scene and when each word is said. Aethera's own voices, on this Mac.
struct FilmSpeech: Equatable, Sendable {
    var samples: [Float]
    var words: [SpokenWord]
    /// When each sentence begins.
    var starts: [Double]
    var seconds: Double
    /// The voice had no sound for a sentence of it (other letters than its own).
    var mute = false
    static let rate = VideoEdit.samples
}

struct FilmVoice: Sendable {
    enum Failure: Error { case noVoice }

    private let read: Voices.Reader?
    private let voiced: Bool
    /// Air before the first word and after the last one of every scene.
    static let before = 0.2
    static let after = 0.4
    static let betweenSentences = 0.22

    /// Loads the voice model: not on the main thread.
    init(_ language: FilmLanguage, voiced: Bool, read: Voices.Reader? = nil) throws {
        self.voiced = voiced
        self.read = read ?? (voiced ? Voices.usable(for: language.spoken).lazy.compactMap(Voices.reader).first : nil)
        if voiced, self.read == nil { throw Failure.noVoice }
    }

    /// One scene's words. Without a voice the words only take the time a viewer needs to read them.
    func say(_ text: String, least: Double) async throws -> FilmSpeech {
        var samples = [Float](repeating: 0, count: Int(Self.before * FilmSpeech.rate)), words: [SpokenWord] = [], starts: [Double] = [], mute = false
        for sentence in SpeechAudio.sentences(text) where sentence.contains(where: \.isLetter) || sentence.contains(where: \.isNumber) {
            try Task.checkCancellation()
            let start = Double(samples.count) / FilmSpeech.rate
            let said: [Float]
            if let read, voiced, let (raw, rate) = await read(sentence), !raw.isEmpty {
                said = Self.trimmed(Self.resampled(raw, from: rate))
            } else {
                mute = mute || voiced
                said = [Float](repeating: 0, count: Int(Self.reading(sentence) * FilmSpeech.rate))
            }
            starts.append(start)
            words += Self.timed(sentence, from: start, to: start + Double(said.count) / FilmSpeech.rate)
            samples += said + [Float](repeating: 0, count: Int(Self.betweenSentences * FilmSpeech.rate))
        }
        let total = max(least, Double(samples.count) / FilmSpeech.rate - (words.isEmpty ? 0 : Self.betweenSentences) + Self.after)
        // Whole frames at 30 a second, so picture and sound end together.
        let seconds = (total * 30).rounded(.up) / 30
        let size = Int((seconds * FilmSpeech.rate).rounded())
        samples = samples.count >= size ? Array(samples[..<size]) : samples + [Float](repeating: 0, count: size - samples.count)
        return FilmSpeech(samples: samples, words: words, starts: starts, seconds: seconds, mute: mute)
    }

    /// About three words a second, never less than a glance.
    static func reading(_ text: String) -> Double { max(1.4, Double(text.split(whereSeparator: \.isWhitespace).count) / 2.9) }

    /// The words of a sentence over its sound, each as long as its letters; a comma is a short breath.
    static func timed(_ sentence: String, from start: Double, to end: Double) -> [SpokenWord] {
        let words = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        let sizes = words.map { w in Double(w.count { $0.isLetter }) + 3 * Double(w.count { $0.isNumber }) + 1.2 }
        let breaths = words.map { w in w.last.map { ",;:—–".contains($0) } == true ? 3.0 : 0 }
        let whole = max(0.001, zip(sizes, breaths.dropLast() + [0]).reduce(0) { $0 + $1.0 + $1.1 })
        var at = start
        return words.indices.map { i in
            let from = at, length = sizes[i] / whole * (end - start)
            at += length + (i + 1 < words.count ? breaths[i] / whole * (end - start) : 0)
            return SpokenWord(text: words[i], start: from, end: from + length)
        }
    }

    /// Silence the voice model leaves at both ends goes.
    static func trimmed(_ samples: [Float], floor: Float = 0.006) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > floor }), let last = samples.lastIndex(where: { abs($0) > floor }) else { return samples }
        let air = Int(0.03 * FilmSpeech.rate)
        return Array(samples[max(0, first - air)...min(samples.count - 1, last + air * 2)])
    }

    static func resampled(_ samples: [Float], from rate: Double) -> [Float] {
        guard rate != FilmSpeech.rate, let input = SpeechAudio.buffer(samples, sampleRate: rate),
              let format = AVAudioFormat(standardFormatWithSampleRate: FilmSpeech.rate, channels: 1),
              let converter = AVAudioConverter(from: input.format, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(samples.count) * FilmSpeech.rate / rate) + 1024)
        else { return samples }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let whole = input
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            status.pointee = given ? .endOfStream : .haveData
            defer { given = true }
            return given ? nil : whole
        }
        return error == nil ? Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))) : samples
    }
}
