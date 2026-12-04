import Accelerate
import Foundation

/// Wakes on the SOUND of the owner saying "Aethera", not on how a recogniser spells it (owner 2026-11-14: "call it
/// once, without 'hey', however I say it"). Parakeet wrote his bare "Aethera" as "ethereum", "Айср", "sure" — a
/// spelling list can't keep up — so his own voice-lesson takes are the templates: MFCC features + subsequence DTW
/// (Accelerate, no model download). The name must start near the beginning of the utterance, so mentioning
/// Aethera mid-sentence doesn't wake it.
struct NameMatcher: Sendable {
    /// Each template: MFCC frames of one take of the name (or of a greeting + name, "Hey Aethera").
    let templates: [[[Float]]]
    /// Average per-frame distance below which it's the name; set from the lesson (his takes vs his other speech).
    let threshold: Float

    static let sampleRate = 16_000
    /// The match must begin within this much of the utterance start (the recorder keeps 0.5 s before speech).
    static let maxStartSeconds = 1.2  // room for "hey"/"salom" before the name

    /// Lowest average path distance of any template inside the opening of `audio`; `.infinity` if too short.
    func distance(_ audio: [Float]) -> Float { best(audio)?.distance ?? .infinity }

    /// The best template match in the opening: its distance and the sample where the name ends (the command starts).
    func best(_ audio: [Float]) -> (distance: Float, endSample: Int)? {
        let x = MFCC.frames(Array(audio.prefix(Int(2.5 * Double(Self.sampleRate)))))
        guard !x.isEmpty else { return nil }
        let maxStart = Int(Self.maxStartSeconds * 100)  // 10 ms frames
        let hits = templates.map { Self.subsequenceDTW($0, x, maxStart: maxStart) }
        guard let top = hits.min(by: { $0.average < $1.average }), top.average.isFinite else { return nil }
        return (top.average, min(audio.count, (top.end + 1) * MFCC.hop + MFCC.window))
    }

    /// The name, said near the start: where the command begins, or nil.
    func match(_ audio: [Float]) -> Int? {
        guard let b = best(audio), b.distance < threshold else { return nil }
        return b.endSample
    }

    // MARK: - Templates from voice-lesson takes

    /// Frames where the voice is (10 ms frames above a fraction of the take's peak), with a little margin.
    nonisolated static func voiced(_ take: [Float]) -> Range<Int>? {
        let hop = sampleRate / 100
        let rms = stride(from: 0, to: max(0, take.count - hop), by: hop).map { i -> Float in
            var v: Float = 0
            take.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + i, 1, &v, vDSP_Length(hop)) }
            return v
        }
        guard let peak = rms.max(), peak > 0.002 else { return nil }
        let floor = max(0.001, peak * 0.12)
        guard let first = rms.firstIndex(where: { $0 > floor }), let last = rms.lastIndex(where: { $0 > floor }) else { return nil }
        return max(0, first - 5)..<min(rms.count, last + 6)
    }

    /// The name's audio: a bare "Aethera" take whole (silence trimmed); a take that starts with the name and goes
    /// on ("Aethera, open Safari") cut to `nameSeconds` from its voice onset.
    nonisolated static func nameAudio(_ take: [Float], nameSeconds: Double?) -> [Float]? {
        guard let v = voiced(take) else { return nil }
        let hop = sampleRate / 100
        let start = v.lowerBound * hop
        var end = v.upperBound * hop
        if let s = nameSeconds { end = min(end, start + Int(s * Double(sampleRate))) }
        guard end - start >= sampleRate / 4 else { return nil }
        return Array(take[start..<min(end, take.count)])
    }

    // MARK: - DTW

    /// Average Euclidean frame distance along the best path that aligns all of `t` to a stretch of `x` starting in
    /// the first `maxStart` frames (free end). Lower = more alike.
    nonisolated static func subsequenceDTW(_ t: [[Float]], _ x: [[Float]], maxStart: Int) -> (average: Float, end: Int) {
        let m = t.count, n = x.count
        guard m > 0, n > 0 else { return (.infinity, 0) }
        let inf = Float.greatestFiniteMagnitude
        var prev = [Float](repeating: inf, count: n), cur = prev
        var prevLen = [Int](repeating: 0, count: n), curLen = prevLen
        for i in 0..<m {
            for j in 0..<n {
                let d = frameDistance(t[i], x[j])
                if i == 0 {
                    cur[j] = j < maxStart ? d : inf
                    curLen[j] = 1
                    continue
                }
                var best = prev[j], len = prevLen[j]                      // vertical
                if j > 0, prev[j - 1] < best { best = prev[j - 1]; len = prevLen[j - 1] }  // diagonal
                if j > 0, cur[j - 1] < best { best = cur[j - 1]; len = curLen[j - 1] }     // horizontal
                cur[j] = best == inf ? inf : best + d
                curLen[j] = len + 1
            }
            swap(&prev, &cur)
            swap(&prevLen, &curLen)
        }
        var bestAvg = Float.infinity, bestEnd = 0
        for j in 0..<n where prev[j] < inf {
            let avg = prev[j] / Float(prevLen[j])
            if avg < bestAvg { bestAvg = avg; bestEnd = j }
        }
        return (bestAvg, bestEnd)
    }

    nonisolated static func frameDistance(_ a: [Float], _ b: [Float]) -> Float {
        var d: Float = 0
        vDSP_distancesq(a, 1, b, 1, &d, vDSP_Length(min(a.count, b.count)))
        return d.squareRoot()
    }

    /// The threshold from the lesson: 8% under the closest of his other speech (no false wake on what he's known to
    /// say), on only when that still catches at least half of his name takes — the transcript wake runs too.
    nonisolated static func threshold(positives: [Float], negatives: [Float]) -> Float? {
        let pos = positives.filter(\.isFinite), neg = negatives.filter(\.isFinite)
        guard pos.count >= 4, let lowNeg = neg.min() else { return nil }
        let t = lowNeg * 0.92
        return pos.filter { $0 < t }.count * 2 >= pos.count ? t : nil
    }
}

/// MFCCs 1–12 per 10 ms frame (25 ms Hamming window, 512-point FFT, 26 mel bands, 16 kHz), loudness (c0) left out,
/// each coefficient normalised to zero mean and unit variance over the clip, so mic, room and volume matter less.
enum MFCC {
    static let fftSize = 512
    static let window = 400
    static let hop = 160
    static let bands = 26
    static let coefficients = 13

    private static let hamming: [Float] = {
        var w = [Float](repeating: 0, count: window)
        vDSP_hamm_window(&w, vDSP_Length(window), 0)
        return w
    }()

    private static let melFilters: [[Float]] = {
        func mel(_ f: Float) -> Float { 2595 * log10(1 + f / 700) }
        func hz(_ m: Float) -> Float { 700 * (pow(10, m / 2595) - 1) }
        let low = mel(20), high = mel(7600)
        let points = (0..<(bands + 2)).map { hz(low + (high - low) * Float($0) / Float(bands + 1)) }
        let bins = points.map { Int(($0 / 16_000) * Float(fftSize)) }
        return (0..<bands).map { b in
            var f = [Float](repeating: 0, count: fftSize / 2 + 1)
            let (l, c, r) = (bins[b], bins[b + 1], bins[b + 2])
            for k in l..<max(c, l + 1) where c > l { f[k] = Float(k - l) / Float(c - l) }
            for k in c..<max(r, c + 1) where r > c { f[k] = Float(r - k) / Float(r - c) }
            return f
        }
    }()

    private static let dct: [[Float]] = (0..<coefficients).map { i in
        (0..<bands).map { j in cos(Float.pi * Float(i) * (Float(j) + 0.5) / Float(bands)) }
    }

    static func frames(_ x: [Float]) -> [[Float]] {
        guard x.count >= window, let setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        var out: [[Float]] = []
        var real = [Float](repeating: 0, count: fftSize / 2), imag = real
        var frame = [Float](repeating: 0, count: fftSize)
        for start in stride(from: 0, through: x.count - window, by: hop) {
            for k in 0..<window { frame[k] = x[start + k] * hamming[k] }
            for k in window..<fftSize { frame[k] = 0 }
            var power = [Float](repeating: 0, count: fftSize / 2 + 1)
            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    frame.withUnsafeBufferPointer { f in
                        f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftSize / 2))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, 9, FFTDirection(FFT_FORWARD))
                    power[0] = re[0] * re[0]
                    power[fftSize / 2] = im[0] * im[0]
                    for k in 1..<(fftSize / 2) { power[k] = re[k] * re[k] + im[k] * im[k] }
                }
            }
            let energies = melFilters.map { f -> Float in
                var e: Float = 0
                vDSP_dotpr(f, 1, power, 1, &e, vDSP_Length(power.count))
                return log(max(e, 1e-10))
            }
            out.append(dct.map { row in
                var c: Float = 0
                vDSP_dotpr(row, 1, energies, 1, &c, vDSP_Length(bands))
                return c
            })
        }
        guard !out.isEmpty else { return [] }
        let dims = 1..<coefficients
        let means = dims.map { c in out.reduce(0) { $0 + $1[c] } / Float(out.count) }
        let sds = dims.enumerated().map { k, c in
            max(1e-3, (out.reduce(0) { $0 + ($1[c] - means[k]) * ($1[c] - means[k]) } / Float(out.count)).squareRoot())
        }
        return out.map { f in dims.enumerated().map { k, c in (f[c] - means[k]) / sds[k] } }
    }
}
