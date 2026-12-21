import Accelerate
import AVFoundation
import QuartzCore

/// How loud Aethera's own voice is at each moment, so its face can move with the words. Worked out from the audio as it is
/// handed to the player — nothing is tapped or measured while it plays, and no sound is kept.
@MainActor
final class VoiceEnvelope {
    private struct Piece {
        var from: TimeInterval
        var levels: [Float]
        var until: TimeInterval { from + Double(levels.count) * VoiceEnvelope.step }
    }

    /// Seconds one level stands for: short enough for a syllable.
    nonisolated static let step = 0.03
    /// Still speaking this long after a sound: the breath between two sentences.
    nonisolated static let breath = 0.6
    /// Quieter than `floor` dB is silence, `full` dB is as loud as the voice gets.
    private nonisolated static let floor: Float = -42, full: Float = -14

    private var pieces: [Piece] = []

    /// This buffer plays after those already queued (or now).
    func queue(_ buffer: AVAudioPCMBuffer, now: TimeInterval = CACurrentMediaTime()) {
        pieces.removeAll { $0.until + Self.breath < now }
        pieces.append(Piece(from: max(now, pieces.last?.until ?? now), levels: Self.levels(of: buffer)))
    }

    /// The player says it is done: what should still be sounding never did (no sound device, a lid closed mid-sentence).
    func played(now: TimeInterval = CACurrentMediaTime()) { pieces.removeAll { $0.until > now + Self.breath / 2 } }

    /// The voice was cut.
    func stop() { pieces = [] }

    /// 0…1 while Aethera speaks (0 in the breaths between), nil when it doesn't.
    func level(at now: TimeInterval = CACurrentMediaTime()) -> Double? {
        guard let last = pieces.last, now < last.until + Self.breath else { return nil }
        guard let piece = pieces.first(where: { now < $0.until }), now >= piece.from else { return 0 }
        let at = min(piece.levels.count - 1, Int((now - piece.from) / Self.step))
        return Double(piece.levels[at])
    }

    nonisolated static func levels(of buffer: AVAudioPCMBuffer) -> [Float] {
        let total = Int(buffer.frameLength), each = max(1, Int(buffer.format.sampleRate * step))
        var samples = [Float](repeating: 0, count: total)
        if let floats = buffer.floatChannelData?[0] {
            samples = Array(UnsafeBufferPointer(start: floats, count: total))
        } else if let words = buffer.int16ChannelData?[0] {  // Apple's voices
            vDSP_vflt16(words, 1, &samples, 1, vDSP_Length(total))
            samples = vDSP.divide(samples, Float(Int16.max))
        }
        return stride(from: 0, to: total, by: each).map { from in
            let rms = vDSP.rootMeanSquare(samples[from..<min(total, from + each)])
            return min(1, max(0, (20 * log10(max(rms, 1e-6)) - floor) / (full - floor)))
        }
    }
}
