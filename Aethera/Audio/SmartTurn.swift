import Accelerate
import Foundation

/// End-of-turn detector: has the speaker finished, or only paused mid-sentence?
/// Smart Turn v3.2 (pipecat-ai, BSD-2; ~8 M params, 8.7 MB int8, EN+RU among 23 languages) looks at the last 8 s of
/// the utterance as Whisper log-mel features and returns p(complete). Silence alone cut the owner off mid-sentence
/// ("Okay, we are in Uzbekistan, so can you" — 2026-11-12 log); with this, a pause that sounds unfinished waits.
///
/// Features replicate transformers.WhisperFeatureExtractor(chunk_length=8, do_normalize=True) — checked against
/// bench/smart_turn_ref.py by `--selftest-turn`. The 400-point DFT is done as two BLAS matrix products (vDSP's FFT
/// doesn't support n = 400 = 25·16); ~2 ms on an M1 Pro.
final class SmartTurn: @unchecked Sendable {
    static let sampleRate = 16_000
    static let windowSamples = 8 * 16_000
    private static let nFFT = 400, hop = 160, nMels = 80, nBins = 201
    private static let nFrames = 800           // the reference drops the last of 801 STFT frames
    private static let stftFrames = 801

    private let api: UnsafePointer<OrtApi>
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var memoryInfo: OpaquePointer?
    private let lock = NSLock()
    private let cosTable: [Float]   // nFFT x nBins, Hann window folded in
    private let sinTable: [Float]
    private let melTable: [Float]   // nBins x nMels

    enum Failure: Error { case ort(String) }

    init(model: URL) throws {
        guard let base = OrtGetApiBase(), let api = base.pointee.GetApi(UInt32(ORT_API_VERSION)) else {
            throw Failure.ort("onnxruntime API \(ORT_API_VERSION) unavailable")
        }
        self.api = api
        (cosTable, sinTable) = Self.dftTables()
        melTable = Self.melFilters()
        try check(api.pointee.CreateEnv(ORT_LOGGING_LEVEL_WARNING, "aethera-turn", &env))
        var opts: OpaquePointer?
        try check(api.pointee.CreateSessionOptions(&opts))
        defer { api.pointee.ReleaseSessionOptions(opts) }
        try check(api.pointee.SetIntraOpNumThreads(opts, 2))
        try check(api.pointee.SetInterOpNumThreads(opts, 1))
        try check(api.pointee.SetSessionExecutionMode(opts, ORT_SEQUENTIAL))
        try check(api.pointee.SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL))
        try model.path.withCString { try check(api.pointee.CreateSession(env, $0, opts, &session)) }
        try check(api.pointee.CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memoryInfo))
    }

    deinit {
        if let memoryInfo { api.pointee.ReleaseMemoryInfo(memoryInfo) }
        if let session { api.pointee.ReleaseSession(session) }
        if let env { api.pointee.ReleaseEnv(env) }
    }

    /// p(turn complete) for 16 kHz mono audio (the end of the utterance matters; only the last 8 s are used).
    func probability(_ audio: [Float]) throws -> Float {
        var input = Self.features(audio, cos: cosTable, sin: sinTable, mel: melTable)
        lock.lock(); defer { lock.unlock() }
        var shape: [Int64] = [1, Int64(Self.nMels), Int64(Self.nFrames)]
        var value: OpaquePointer?
        try input.withUnsafeMutableBytes { buf in
            try check(api.pointee.CreateTensorWithDataAsOrtValue(
                memoryInfo, buf.baseAddress, buf.count, &shape, shape.count, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,
                &value))
        }
        defer { api.pointee.ReleaseValue(value) }
        var output: OpaquePointer?
        try "input_features".withCString { inName in
            try "logits".withCString { outName in
                var inNames: [UnsafePointer<CChar>?] = [inName]
                var outNames: [UnsafePointer<CChar>?] = [outName]
                var inputs: [OpaquePointer?] = [value]
                try check(api.pointee.Run(session, nil, &inNames, &inputs, 1, &outNames, 1, &output))
            }
        }
        defer { api.pointee.ReleaseValue(output) }
        var data: UnsafeMutableRawPointer?
        try check(api.pointee.GetTensorMutableData(output, &data))
        guard let p = data?.assumingMemoryBound(to: Float.self).pointee else { throw Failure.ort("empty output") }
        return p  // the exported model already applies the sigmoid
    }

    // MARK: - Features (mel-major 80 x 800, row-major)

    func features(_ audio: [Float]) -> [Float] {
        Self.features(audio, cos: cosTable, sin: sinTable, mel: melTable)
    }

    private static func features(_ audio: [Float], cos: [Float], sin: [Float], mel: [Float]) -> [Float] {
        // Last 8 s, zero-padded at the front (smart-turn's audio_utils), then zero-mean unit-variance.
        var x = [Float](repeating: 0, count: windowSamples)
        let take = min(audio.count, windowSamples)
        x.replaceSubrange((windowSamples - take)..., with: audio.suffix(take))
        var mean: Float = 0
        vDSP_meanv(x, 1, &mean, vDSP_Length(x.count))
        var centred = [Float](repeating: 0, count: x.count)
        vDSP_vsadd(x, 1, [-mean], &centred, 1, vDSP_Length(x.count))
        var sumSq: Float = 0
        vDSP_svesq(centred, 1, &sumSq, vDSP_Length(x.count))
        let scale = 1 / (sumSq / Float(x.count) + 1e-7).squareRoot()
        vDSP_vsmul(centred, 1, [scale], &x, 1, vDSP_Length(x.count))

        // Reflect-pad n_fft/2 on both sides (numpy "reflect": the edge sample is not repeated).
        let pad = nFFT / 2
        var padded = [Float](repeating: 0, count: x.count + 2 * pad)
        for i in 0..<pad {
            padded[i] = x[pad - i]
            padded[pad + x.count + i] = x[x.count - 2 - i]
        }
        padded.replaceSubrange(pad..<(pad + x.count), with: x)

        // Frames (801 x 400) → |DFT|² (801 x 201) → mel (801 x 80).
        var frames = [Float](repeating: 0, count: stftFrames * nFFT)
        frames.withUnsafeMutableBufferPointer { f in
            padded.withUnsafeBufferPointer { p in
                for k in 0..<stftFrames {
                    (f.baseAddress! + k * nFFT).update(from: p.baseAddress! + k * hop, count: nFFT)
                }
            }
        }
        var re = [Float](repeating: 0, count: stftFrames * nBins)
        var im = [Float](repeating: 0, count: stftFrames * nBins)
        gemm(frames, cos, &re, m: stftFrames, k: nFFT, n: nBins)
        gemm(frames, sin, &im, m: stftFrames, k: nFFT, n: nBins)
        var power = [Float](repeating: 0, count: re.count)
        vDSP_vmma(re, 1, re, 1, im, 1, im, 1, &power, 1, vDSP_Length(re.count))  // re·re + im·im
        var melSpec = [Float](repeating: 0, count: stftFrames * nMels)
        gemm(power, mel, &melSpec, m: stftFrames, k: nBins, n: nMels)

        // log10(max(mel, 1e-10)), drop the last frame, clamp to (max − 8), (x + 4) / 4, transpose to mel-major.
        var floorValue: Float = 1e-10
        vDSP_vthr(melSpec, 1, &floorValue, &melSpec, 1, vDSP_Length(melSpec.count))
        var count = Int32(melSpec.count)
        vvlog10f(&melSpec, melSpec, &count)
        let used = nFrames * nMels
        var maxValue: Float = 0
        vDSP_maxv(melSpec, 1, &maxValue, vDSP_Length(used))
        var out = [Float](repeating: 0, count: used)
        for t in 0..<nFrames {
            for m in 0..<nMels {
                out[m * nFrames + t] = (Swift.max(melSpec[t * nMels + m], maxValue - 8) + 4) / 4
            }
        }
        return out
    }

    /// C (m x n) = A (m x k) · B (k x n), row-major, single precision.
    private static func gemm(_ a: [Float], _ b: [Float], _ c: inout [Float], m: Int, k: Int, n: Int) {
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(m), Int32(n), Int32(k),
                    1, a, Int32(k), b, Int32(n), 0, &c, Int32(n))
    }

    // MARK: - Tables

    /// cos / sin of 2πnk/400 with the periodic Hann window folded in (window · DFT == DFT of the windowed frame).
    private static func dftTables() -> ([Float], [Float]) {
        var c = [Float](repeating: 0, count: nFFT * nBins)
        var s = [Float](repeating: 0, count: nFFT * nBins)
        for n in 0..<nFFT {
            let w = 0.5 - 0.5 * Foundation.cos(2 * Double.pi * Double(n) / Double(nFFT))
            for k in 0..<nBins {
                let a = 2 * Double.pi * Double((n * k) % nFFT) / Double(nFFT)
                c[n * nBins + k] = Float(w * Foundation.cos(a))
                s[n * nBins + k] = Float(-w * Foundation.sin(a))
            }
        }
        return (c, s)
    }

    /// Slaney-scale, area-normalised triangular filters, 0–8 kHz (nBins x nMels), as in the reference.
    private static func melFilters() -> [Float] {
        func hzToMel(_ f: Double) -> Double { f < 1000 ? 3 * f / 200 : 15 + log(f / 1000) * (27 / log(6.4)) }
        func melToHz(_ m: Double) -> Double { m < 15 ? 200 * m / 3 : 1000 * exp((log(6.4) / 27) * (m - 15)) }
        let lo = hzToMel(0), hi = hzToMel(Double(sampleRate) / 2)
        let edges = (0..<(nMels + 2)).map { melToHz(lo + (hi - lo) * Double($0) / Double(nMels + 1)) }
        var w = [Float](repeating: 0, count: nBins * nMels)
        for b in 0..<nBins {
            let f = Double(sampleRate / 2) * Double(b) / Double(nBins - 1)
            for m in 0..<nMels {
                let down = (f - edges[m]) / (edges[m + 1] - edges[m])
                let up = (edges[m + 2] - f) / (edges[m + 2] - edges[m + 1])
                let tri = Swift.max(0, Swift.min(down, up))
                w[b * nMels + m] = Float(tri * 2 / (edges[m + 2] - edges[m]))
            }
        }
        return w
    }

    private func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        let message = api.pointee.GetErrorMessage(status).map { String(cString: $0) } ?? "onnxruntime error"
        api.pointee.ReleaseStatus(status)
        throw Failure.ort(message)
    }
}
