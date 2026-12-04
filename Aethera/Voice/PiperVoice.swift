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

/// Every voice the user can pick: tiny-voca (English) and personal Piper voices first, then Apple system voices.
struct VoiceOption: Identifiable, Hashable {
    let id: String          // "tinyvoca:m2", "piper:dmitri-ru" or an AVSpeechSynthesisVoice identifier
    let name: String
    let detail: String

    var piperFolder: String? { id.hasPrefix("piper:") ? String(id.dropFirst(6)) : nil }
}

enum VoiceCatalog {
    static func piperVoices(for language: SpokenLanguage) -> [VoiceOption] {
        guard PiperSynth.isAvailable else { return [] }
        let suffix = language == .russian ? "-ru" : "-en"
        let dirs = (try? FileManager.default.contentsOfDirectory(at: PiperSynth.voicesRoot,
                                                               includingPropertiesForKeys: nil)) ?? []
        // Only voices verified by scripts/install-voices.sh: sherpa-onnx exits the process on a bad model.
        return dirs.filter { $0.lastPathComponent.hasSuffix(suffix)
            && FileManager.default.fileExists(atPath: $0.appendingPathComponent("metadata.ok").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { d in
                let base = d.lastPathComponent.replacingOccurrences(of: suffix, with: "")
                return VoiceOption(id: "piper:\(d.lastPathComponent)", name: base.capitalized,
                                   detail: String(localized: "neural"))
            }
    }

    /// tiny-voca (bundled, English only): M2 first — the default English voice (owner decision 2026-11-17).
    static func tinyVocaVoices(for language: SpokenLanguage,
                               installed: Bool = TinyVocaSynth.bundledDirectory != nil) -> [VoiceOption] {
        guard language == .english, installed else { return [] }
        return [TinyVocaSynth.Voice.m2, .f2].map { VoiceOption(id: $0.id, name: $0.name, detail: String(localized: "neural")) }
    }

    /// Every neural voice for the language: tiny-voca, then the personal Piper voices.
    static func neuralVoices(for language: SpokenLanguage) -> [VoiceOption] {
        tinyVocaVoices(for: language) + piperVoices(for: language)
    }

    /// Default when the user hasn't picked: tiny-voca M2 for English, Dmitri for Russian, else any neural voice,
    /// else Apple (nil).
    static func defaultID(for language: SpokenLanguage,
                          tinyVoca: Bool = TinyVocaSynth.bundledDirectory != nil) -> String? {
        if let m2 = tinyVocaVoices(for: language, installed: tinyVoca).first { return m2.id }
        let piper = piperVoices(for: language)
        return piper.first { $0.id == "piper:dmitri-ru" }?.id ?? piper.first?.id
    }

    /// The saved voice if it can still be used, else the default: a Piper voice whose folder is gone (the Aethera
    /// voice was removed on 2026-11-17) must never reach sherpa-onnx, which exits the process on a missing model;
    /// a tiny-voca voice is only kept for English while its files are in the app.
    static func resolve(_ saved: String?, for language: SpokenLanguage,
                        tinyVoca: Bool = TinyVocaSynth.bundledDirectory != nil) -> String? {
        guard let saved else { return defaultID(for: language, tinyVoca: tinyVoca) }
        if saved.hasPrefix("tinyvoca:") {
            return tinyVocaVoices(for: language, installed: tinyVoca).contains { $0.id == saved }
                ? saved : defaultID(for: language, tinyVoca: tinyVoca)
        }
        guard saved.hasPrefix("piper:") else { return saved }
        return piperVoices(for: language).contains { $0.id == saved } ? saved : defaultID(for: language, tinyVoca: tinyVoca)
    }
}
