import Foundation

/// Typing while the owner still holds fn: a finished piece of speech (speech, then a short pause) is typed at once,
/// instead of everything waiting for the release (owner 2026-11-13: "the sentences are not typed as I stop — it waits
/// until I release the fn key").
enum DictationPacer {
    static let frame = 1600          // 100 ms at 16 kHz
    static let pauseFrames = 7       // 0.7 s of quiet ends a piece
    static let minSpeechFrames = 3   // at least 0.3 s of speech in it
    static let speechRMS: Float = 0.006

    /// Where the finished piece after `from` ends (in the middle of its pause), or nil while still speaking.
    static func segmentEnd(_ audio: [Float], from: Int) -> Int? {
        guard audio.count - from >= frame * (pauseFrames + minSpeechFrames) else { return nil }
        let levels = stride(from: from, to: audio.count - frame + 1, by: frame).map {
            AudioRecorder.rms(Array(audio[$0..<$0 + frame]))
        }
        guard let peak = levels.max(), peak > speechRMS else { return nil }
        let quiet = max(speechRMS * 0.5, peak * 0.12)
        guard levels.suffix(pauseFrames).allSatisfy({ $0 < quiet }),
              levels.dropLast(pauseFrames).filter({ $0 >= quiet }).count >= minSpeechFrames else { return nil }
        return from + (levels.count - pauseFrames / 2) * frame
    }
}
