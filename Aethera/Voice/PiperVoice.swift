import AVFoundation

/// Neural voices (Piper / VITS via sherpa-onnx) from ~/Library/Application Support/Aethera/Voices/<name>-<lang>/.
/// The personal voice pack (scripts/install-voices.sh) holds a Russian male voice (Dmitri, CC0 data).
final class PiperSynth: @unchecked Sendable {
    /// VITS delivery: `noise` = pitch/energy variation (intonation), `noiseW` = rhythm variation, `length` = pace
    /// (higher = slower). The community Aethera voice ships with 0.35 / 0.5 / 1.1 — flat and quick; the owner found
    /// it "too fast, no intonation" (2026-11-13).
    struct Prosody: Sendable, Equatable {
        var noise: Float
        var noiseW: Float
        var length: Float
    }

    /// Owner's choice after an A/B/C listening test (2026-11-13): "B — natural" for both voices
    /// (EN 3.95 → 3.49 words/s, more pitch and rhythm variation).
    static let chosen: [String: Prosody] = [
        "dmitri-ru": Prosody(noise: 0.6, noiseW: 0.8, length: 1.3),
    ]

    private let tts: OpaquePointer
    let sampleRate: Double
    /// The voice's natural pace; the user's pace slider scales it (sherpa replaces length_scale with 1/speed).
    let baseLength: Float
    private let queue = DispatchQueue(label: "uz.aethera.tts", qos: .userInitiated)

    static var voicesRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Voices", isDirectory: true)
    }

    /// Builds given to others (scripts/release.sh) have no Piper: sherpa-onnx's text-to-speech carries espeak-ng
    /// (GPL-3.0). They link the no-TTS library (scripts/build-sherpa.sh --no-tts) and compile with AETHERA_NO_PIPER.
    static var isAvailable: Bool {
        #if AETHERA_NO_PIPER
        false
        #else
        true
        #endif
    }

    init?(voiceDir: URL, prosody override: Prosody? = nil) {
        #if AETHERA_NO_PIPER
        return nil
        #else
        var owned: [UnsafeMutablePointer<CChar>] = []
        func c(_ s: String) -> UnsafePointer<CChar> {
            let p = strdup(s)!
            owned.append(p)
            return UnsafePointer(p)
        }
        defer { owned.forEach { free($0) } }
        var cfg = SherpaOnnxOfflineTtsConfig()
        cfg.model.vits.model = c(voiceDir.appendingPathComponent("model.onnx").path)
        cfg.model.vits.tokens = c(voiceDir.appendingPathComponent("tokens.txt").path)
        cfg.model.vits.data_dir = c(Self.voicesRoot.appendingPathComponent("espeak-ng-data").path)
        // The voice author's tuned values from model.onnx.json when present (Aethera: slower, steadier delivery).
        let tuned = override ?? Self.inference(voiceDir)
        cfg.model.vits.noise_scale = tuned.noise
        cfg.model.vits.noise_scale_w = tuned.noiseW
        cfg.model.vits.length_scale = tuned.length
        baseLength = tuned.length
        cfg.model.num_threads = 2
        cfg.model.provider = c("cpu")
        cfg.max_num_sentences = 1
        guard let t = SherpaOnnxCreateOfflineTts(&cfg) else { return nil }
        tts = t
        sampleRate = Double(SherpaOnnxOfflineTtsSampleRate(t))
        #endif
    }

    deinit {
        #if !AETHERA_NO_PIPER
        SherpaOnnxDestroyOfflineTts(tts)
        #endif
    }

    static func inference(_ dir: URL) -> Prosody {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("model.onnx.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inf = obj["inference"] as? [String: Any]
        else { return Prosody(noise: 0.667, noiseW: 0.8, length: 1.0) }
        let f = { (k: String, d: Float) in (inf[k] as? NSNumber)?.floatValue ?? d }
        return Prosody(noise: f("noise_scale", 0.667), noiseW: f("noise_w", 0.8), length: f("length_scale", 1.0))
    }

    /// PCM for one sentence, generated off the main thread. `pace` 1.0 = the voice's own pace, 0.9 = 10 % calmer.
    func synthesize(_ text: String, speed pace: Float = 1.0) async -> [Float] {
        // sherpa uses length_scale = 1 / speed whenever speed ≠ 1, so pass pace / baseLength to keep the voice's
        // own pace as the reference (before, the slider silently discarded it).
        let speed = pace / baseLength
        #if AETHERA_NO_PIPER
        _ = (text, speed)
        return []
        #else
        return await withCheckedContinuation { cont in
            queue.async { [tts] in
                guard let audio = SherpaOnnxOfflineTtsGenerate(tts, text, 0, speed) else {
                    cont.resume(returning: [])
                    return
                }
                let n = Int(audio.pointee.n)
                let samples = n > 0 ? Array(UnsafeBufferPointer(start: audio.pointee.samples, count: n)) : []
                SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio)
                cont.resume(returning: samples)
            }
        }
        #endif
    }
}
