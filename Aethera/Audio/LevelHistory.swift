import Foundation

/// Recent microphone loudness (RMS per audio chunk, ~20 ms), written on the audio thread and read on the main thread.
/// Used by the barge-in probe: when Aethera drops its own volume, its echo drops with it but a real voice does not.
final class LevelHistory: @unchecked Sendable {
    private var entries: [(t: TimeInterval, rms: Float)] = []
    private let lock = NSLock()
    private let keep: TimeInterval = 3

    func add(_ rms: Float, at t: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        entries.append((t, rms))
        if let first = entries.first, t - first.t > keep * 2 {
            entries.removeAll { t - $0.t > keep }
        }
    }

    /// Mean RMS over the last `seconds`.
    func mean(last seconds: TimeInterval, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Float {
        let xs = window(seconds, now).map(\.rms)
        return xs.isEmpty ? 0 : xs.reduce(0, +) / Float(xs.count)
    }

    /// Mean RMS of consecutive `bin`-long slices covering the last `seconds` (oldest first).
    func bins(last seconds: TimeInterval, bin: TimeInterval = 0.1,
              now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [Float] {
        let start = now - seconds
        var sums = [Float](repeating: 0, count: Int((seconds / bin).rounded()))
        var counts = [Int](repeating: 0, count: sums.count)
        for e in window(seconds, now) {
            let i = min(sums.count - 1, max(0, Int((e.t - start) / bin)))
            sums[i] += e.rms
            counts[i] += 1
        }
        return zip(sums, counts).compactMap { $1 > 0 ? $0 / Float($1) : nil }
    }

    private func window(_ seconds: TimeInterval, _ now: TimeInterval) -> [(t: TimeInterval, rms: Float)] {
        lock.lock(); defer { lock.unlock() }
        return entries.filter { now - $0.t <= seconds && $0.t <= now }
    }
}

/// The duck-probe decision (blogminhquy/javis-os, MIT; adapted): after ducking Aethera to ~12 %, a real person keeps
/// at least ~45 % of the loudness measured just before the duck in at least half of the 100 ms slices; echo doesn't.
enum BargeInProbe {
    /// Owner's quiet mic: speech is 0.003–0.01 RMS, room noise 0.0001–0.0003 — so the floor sits well below speech.
    static let floor: Float = 0.0015

    static func isPerson(before: Float, during: [Float]) -> Bool {
        let need = max(before * 0.45, floor)
        let loud = during.filter { $0 >= need }.count
        return loud >= 2 && loud * 2 >= during.count
    }
}
