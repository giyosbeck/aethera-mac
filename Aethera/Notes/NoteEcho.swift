// Adapted from Coucou (https://github.com/Louis-CFM/coucou), MIT License, Copyright (c) 2026 Louis Raillé — NotchBuddy/Sources/App/NoteEcho.swift. See THIRD_PARTY_NOTICES.md.
import Foundation

/// Without headphones, the others' voices come out of the speakers and back into the microphone, and Parakeet writes
/// them as the owner's (often heard a little differently, so comparing words is not enough). The Mac's own sound is
/// the reference: where the microphone holds no more energy than the echo of that sound explains, what it heard is the
/// others, not him. Pure functions on 20 ms levels of 16 kHz audio (NotesTests).
enum NoteEcho {
    /// Levels are measured on 20 ms frames.
    static let frameSeconds = 0.02
    static let frameSamples = 320
    /// How much louder than the echo the microphone must be for a word to be his (≈ 10 dB).
    static let margin: Float = 3
    /// The microphone lags behind what the Mac plays: searched from −100 ms to +500 ms.
    static let lags = -5...25

    struct Analysis: Sendable {
        /// Frames the microphone lags behind the Mac's sound.
        var lag: Int
        /// The microphone's level for one unit of the Mac's sound: the echo's strength (≈ 0 with headphones).
        var gain: Float
        /// Below this, the Mac plays nothing.
        var sysActive: Float
        /// The microphone's level in silence.
        var micFloor: Float
        var mic: [Float]
        var sys: [Float]
    }

    /// RMS level of each 20 ms frame (a last partial frame counts too).
    static func levels(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frameSamples).map { i in
            let end = min(samples.count, i + frameSamples)
            let sum = samples[i..<end].reduce(Float(0)) { $0 + $1 * $1 }
            return (sum / Float(end - i)).squareRoot()
        }
    }

    static func percentile(_ values: [Float], _ p: Double) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))]
    }

    /// How the Mac's sound reaches the microphone: the delay and the strength of the echo. nil when the Mac played too
    /// little sound to tell (then nothing is removed).
    static func analyze(mic: [Float], sys: [Float]) -> Analysis? {
        guard !mic.isEmpty, !sys.isEmpty else { return nil }
        let sysActive = max(0.004, percentile(sys, 0.1) * 4)
        let active = sys.indices.filter { sys[$0] > sysActive }
        guard active.count >= 50 else { return nil }
        let micFloor = percentile(mic, 0.1)

        // The delay: where the microphone's levels follow the Mac's best.
        var best = (lag: 0, corr: -Float.infinity)
        for lag in lags {
            let pairs = active.filter { $0 + lag >= 0 && $0 + lag < mic.count }
            guard pairs.count >= 50 else { continue }
            let corr = pearson(pairs.map { sys[$0] }, pairs.map { mic[$0 + lag] })
            if corr > best.corr { best = (lag, corr) }
        }

        // The echo's strength: while only the others speak, the microphone is the Mac's sound times this. When the
        // owner speaks over them the ratio is far higher, so a low percentile skips those moments.
        let ratios = active.filter { $0 + best.lag >= 0 && $0 + best.lag < mic.count }.map { mic[$0 + best.lag] / sys[$0] }
        guard ratios.count >= 50 else { return nil }
        return Analysis(lag: best.lag, gain: percentile(ratios, 0.35), sysActive: sysActive,
                        micFloor: micFloor, mic: mic, sys: sys)
    }

    /// For one frame of the microphone: nil when the Mac plays nothing then, true when the microphone holds nothing
    /// more than the echo.
    static func isEcho(frame f: Int, in a: Analysis) -> Bool? {
        let t = f - a.lag
        guard f >= 0, f < a.mic.count, t >= 0, t < a.sys.count, a.sys[t] > a.sysActive else { return nil }
        return a.mic[f] <= margin * a.gain * a.sys[t] + 2 * a.micFloor
    }

    /// Which of the microphone's words are the echo of the others.
    static func echoWords(_ words: [TimedWord], analysis a: Analysis) -> [Bool] {
        let flags = words.map { word -> Bool in
            let first = max(0, Int(((word.start - 0.04) / frameSeconds).rounded(.down)))
            let last = max(first, Int(((word.end + 0.04) / frameSeconds).rounded(.up)))
            let verdicts = (first...last).compactMap { isEcho(frame: $0, in: a) }
            let echo = verdicts.filter { $0 }.count
            return verdicts.count * 2 >= last - first + 1 && Double(echo) >= Double(verdicts.count) * 0.6
        }
        // A lone word in the middle of the other kind, close to both neighbours, goes with them.
        guard words.count >= 3 else { return flags }
        return flags.indices.map { i in
            guard i > 0, i < words.count - 1, flags[i - 1] == flags[i + 1], flags[i] != flags[i - 1],
                  words[i].start - words[i - 1].end < 0.6, words[i + 1].start - words[i].end < 0.6 else { return flags[i] }
            return flags[i - 1]
        }
    }

    /// The speakers audibly reach the microphone (no headphones): a measured echo above ≈ −34 dB of the Mac's sound.
    static let leakGain: Float = 0.02

    static func leaks(mic: [Float], sys: [Float]) -> Bool {
        (analyze(mic: mic, sys: sys)?.gain ?? 0) > leakGain
    }

    /// The microphone's words without the echo, from both channels' levels.
    static func removing(_ words: [TimedWord], micLevels: [Float], sysLevels: [Float]) -> (words: [TimedWord], removed: Int) {
        guard let analysis = analyze(mic: micLevels, sys: sysLevels) else { return (words, 0) }
        let flags = echoWords(words, analysis: analysis)
        let kept = zip(words, flags).filter { !$0.1 }.map(\.0)
        return (kept, words.count - kept.count)
    }

    private static func pearson(_ xs: [Float], _ ys: [Float]) -> Float {
        let n = Float(xs.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy: Float = 0, sxx: Float = 0, syy: Float = 0
        for i in xs.indices {
            let dx = xs[i] - mx, dy = ys[i] - my
            sxy += dx * dy
            sxx += dx * dx
            syy += dy * dy
        }
        guard sxx > 0, syy > 0 else { return 0 }
        return sxy / (sxx * syy).squareRoot()
    }
}
