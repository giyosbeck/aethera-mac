import Foundation

/// "Aethera" keyword spotting with sherpa-onnx (zipformer 3.3M, int8, 1 thread). F0: ~1.5 % of one core while
/// always listening; catches English and Russian-accented "Aethera" at threshold 0.15 with no false wakes on the
/// test clips. Decoding runs on its own serial queue so the audio thread is never blocked.
final class WakeWordDetector: @unchecked Sendable {
    private let spotter: OpaquePointer
    private var stream: OpaquePointer
    private let queue = DispatchQueue(label: "uz.aethera.wake", qos: .userInitiated)
    /// Called on the wake queue when the keyword is heard, with the number of samples fed so far.
    var onWake: (@Sendable (Int) -> Void)?
    private var fed = 0

    /// "Aethera" (since 2026-11-14) in the model's BPE units, every unit present in tokens.txt: English-style
    /// "Ethera"/"Aethera", and the owner's "Ay-se-ra" two ways. Every keyword wake is still confirmed by a transcript;
    /// most wakes come from the transcript path anyway (quiet mic), and calibration tunes the sensitivity.
    static let keywords = "▁E TH ER A @AETHERA\n▁A E TH ER A @AETHERA\n▁A I S E RA @AETHERA\n▁I ▁SE RA @AETHERA\n"
        + "▁HE Y ▁E TH ER A @HEY_AETHERA\n"

    init?(modelDir: URL, threshold: Float = 0.15, score: Float = 1.5, keywords: String = WakeWordDetector.keywords) {
        var owned: [UnsafeMutablePointer<CChar>] = []
        func c(_ s: String) -> UnsafePointer<CChar> {
            let p = strdup(s)!
            owned.append(p)
            return UnsafePointer(p)
        }
        defer { owned.forEach { free($0) } }  // sherpa copies config strings during create

        var cfg = SherpaOnnxKeywordSpotterConfig()
        cfg.feat_config.sample_rate = 16_000
        cfg.feat_config.feature_dim = 80
        cfg.model_config.transducer.encoder = c(modelDir.appendingPathComponent("encoder.onnx").path)
        cfg.model_config.transducer.decoder = c(modelDir.appendingPathComponent("decoder.onnx").path)
        cfg.model_config.transducer.joiner = c(modelDir.appendingPathComponent("joiner.onnx").path)
        cfg.model_config.tokens = c(modelDir.appendingPathComponent("tokens.txt").path)
        cfg.model_config.num_threads = 1
        cfg.model_config.provider = c("cpu")
        cfg.max_active_paths = 4
        cfg.num_trailing_blanks = 1
        cfg.keywords_score = score
        cfg.keywords_threshold = threshold
        let kw = keywords
        cfg.keywords_buf = c(kw)
        cfg.keywords_buf_size = Int32(kw.utf8.count)
        guard let s = SherpaOnnxCreateKeywordSpotter(&cfg) else { return nil }
        guard let st = SherpaOnnxCreateKeywordStream(s) else {
            SherpaOnnxDestroyKeywordSpotter(s)
            return nil
        }
        spotter = s
        stream = st
    }

    deinit {
        SherpaOnnxDestroyOnlineStream(stream)
        SherpaOnnxDestroyKeywordSpotter(spotter)
    }

    /// Starts a fresh decoding stream. Called after long silence: in tests, a detector fed continuous audio for a
    /// long time stopped catching a Russian "Джарвис" that a fresh stream caught (2026-11-12).
    func reset() {
        queue.async { [self] in
            // A brand-new stream (not SherpaOnnxResetKeywordStream, which did not restore detection in tests).
            guard let fresh = SherpaOnnxCreateKeywordStream(spotter) else { return }
            SherpaOnnxDestroyOnlineStream(stream)
            stream = fresh
            fed = 0
        }
    }

    /// How many of `clips` (16 kHz, one "Aethera" each) a fresh detector at `threshold` catches — calibration and tests.
    static func caught(_ clips: [[Float]], modelDir: URL, threshold: Float, keywords: String = WakeWordDetector.keywords) -> Int {
        guard let d = WakeWordDetector(modelDir: modelDir, threshold: threshold, keywords: keywords) else { return 0 }
        final class Hits: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
        }
        let hits = Hits()
        d.onWake = { _ in hits.lock.lock(); hits.n += 1; hits.lock.unlock() }
        var caught = 0
        for clip in clips {
            d.reset()
            d.sync()
            hits.lock.lock(); hits.n = 0; hits.lock.unlock()
            d.feed(clip + [Float](repeating: 0, count: 8_000))  // trailing silence lets the last word finish
            d.sync()
            hits.lock.lock(); if hits.n > 0 { caught += 1 }; hits.lock.unlock()
        }
        return caught
    }

    /// Blocks until everything fed so far has been decoded (offline self-tests).
    func sync() { queue.sync {} }

    /// Feed 16 kHz mono samples (any chunk size). Non-blocking.
    func feed(_ samples: [Float]) {
        queue.async { [self] in
            samples.withUnsafeBufferPointer {
                SherpaOnnxOnlineStreamAcceptWaveform(stream, 16_000, $0.baseAddress, Int32($0.count))
            }
            fed += samples.count
            while SherpaOnnxIsKeywordStreamReady(spotter, stream) == 1 {
                SherpaOnnxDecodeKeywordStream(spotter, stream)
                guard let r = SherpaOnnxGetKeywordResult(spotter, stream) else { continue }
                let hit = r.pointee.keyword.map { strlen($0) > 0 } ?? false
                SherpaOnnxDestroyKeywordResult(r)
                if hit {
                    // Reset so one "Aethera" yields exactly one wake.
                    SherpaOnnxResetKeywordStream(spotter, stream)
                    onWake?(fed)
                }
            }
        }
    }
}
