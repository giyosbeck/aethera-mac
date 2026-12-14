import Foundation

/// Automatic gain for the VAD path (not for STT — it hears the raw level).
/// Why: the owner's microphone delivers speech at about −40 dBFS (measured 2026-11-12), ~24 dB below the
/// level the wake-word model (removed 2026-12-14) was trained on; it never fired on his voice while it fired on
/// loud test audio.
/// The gain follows the recent speech level and lifts it toward ~−20 dBFS, capped at +32 dB, with a soft limit.
final class InputGain: @unchecked Sendable {
    private let lock = NSLock()
    private let targetRMS: Float = 0.1          // ≈ −20 dBFS
    private let maxGain: Float = 40              // +32 dB
    private var speechLevel: Float = 0.01        // start assuming a quiet mic (≈ −40 dBFS) so the first "Aethera" works
    private var noiseFloor: Float = 0.002
    private(set) var gain: Float = 10

    /// Returns the chunk scaled by the current gain; updates level estimates from this chunk.
    func process(_ samples: [Float]) -> [Float] {
        let rms = AudioRecorder.rms(samples)
        let g: Float = lock.withLock {
            // Noise floor: falls fast, rises slowly.
            noiseFloor = rms < noiseFloor ? rms * 0.5 + noiseFloor * 0.5 : noiseFloor * 0.999 + rms * 0.001
            // Speech level: only chunks clearly above the floor count as speech; rises fast, falls slowly.
            if rms > max(noiseFloor * 3, 0.001) {
                speechLevel = rms > speechLevel ? speechLevel * 0.5 + rms * 0.5 : speechLevel * 0.95 + rms * 0.05
            }
            let wanted = min(maxGain, max(1, targetRMS / max(speechLevel, 1e-4)))
            if rms * gain > 0.25 {
                // Fast attack: loud input must never be driven into the limiter (that broke loud audio in tests).
                gain = max(1, 0.25 / max(rms, 1e-4))
            } else {
                gain = gain * 0.9 + wanted * 0.1  // slow release toward the target
            }
            return gain
        }
        return samples.map { Self.softLimit($0 * g) }
    }

    /// Smooth limiter: linear below ±0.9, compressed above, never past ±1.
    static func softLimit(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.9 else { return x }
        let y = 0.9 + 0.1 * tanh((a - 0.9) / 0.1)
        return x < 0 ? -y : y
    }
}
