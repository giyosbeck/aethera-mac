import Foundation

/// Decides when the user has finished speaking (Silero VAD via sherpa-onnx, 32 ms windows).
/// `minSilence` is the main latency knob of the whole pipeline: the reply can only start after it.
/// Continuous: after `speechEnded` it keeps watching for the next utterance by itself. (It used to stop until the
/// next `reset()`; the conversation rewrite lost that call and Aethera went deaf after "Yes, sir?" — 2026-11-13.)
final class SpeechEndpointer: @unchecked Sendable {
    enum Event: Sendable {
        /// First speech after reset — the user started talking.
        case speechStarted
        /// A complete utterance closed by `minSilence` of quiet.
        case speechEnded
    }

    private let vad: OpaquePointer
    private let queue = DispatchQueue(label: "uz.aethera.vad", qos: .userInitiated)
    private var inSpeech = false
    private var active = false
    /// Called on the VAD queue with the number of samples fed since the last reset.
    var onEvent: (@Sendable (Event, Int) -> Void)?
    private var fed = 0

    /// Quiet that closes an utterance, in seconds.
    static let closingSilence: Float = 0.35

    init?(model: URL, minSilence: Float = closingSilence, threshold: Float = 0.5) {
        guard let v = Self.makeVAD(model: model, minSilence: minSilence, threshold: threshold) else { return nil }
        vad = v
    }

    private static func makeVAD(model: URL, minSilence: Float, threshold: Float) -> OpaquePointer? {
        guard FileManager.default.fileExists(atPath: model.path) else { return nil }
        let path = strdup(model.path)!
        let provider = strdup("cpu")!
        defer { free(path); free(provider) }
        var cfg = SherpaOnnxVadModelConfig()
        cfg.silero_vad.model = UnsafePointer(path)
        cfg.silero_vad.threshold = threshold
        cfg.silero_vad.min_silence_duration = minSilence
        cfg.silero_vad.min_speech_duration = 0.15
        cfg.silero_vad.window_size = 512
        cfg.silero_vad.max_speech_duration = 20
        cfg.sample_rate = 16_000
        cfg.num_threads = 1
        cfg.provider = UnsafePointer(provider)
        return SherpaOnnxCreateVoiceActivityDetector(&cfg, 30)
    }

    /// Whether 16 kHz `samples` hold any speech (Silero, at least 0.15 s of it) — nil when the VAD model is missing.
    /// A speech model can write words where nobody spoke (Kotib, a Whisper model, wrote one for 1.5 s of silence,
    /// 2026-11-14).
    /// Measured: blocks silence, white/brown noise, hum and key clicks; passes all 31 speech clips, quiet ones too.
    static func containsSpeech(_ samples: [Float], model: URL = ModelPaths.vad) -> Bool? {
        guard let v = makeVAD(model: model, minSilence: 0.25, threshold: 0.5) else { return nil }
        defer { SherpaOnnxDestroyVoiceActivityDetector(v) }
        samples.withUnsafeBufferPointer { SherpaOnnxVoiceActivityDetectorAcceptWaveform(v, $0.baseAddress, Int32($0.count)) }
        SherpaOnnxVoiceActivityDetectorFlush(v)
        return SherpaOnnxVoiceActivityDetectorEmpty(v) == 0
    }

    deinit { SherpaOnnxDestroyVoiceActivityDetector(vad) }

    /// Start watching a new utterance.
    func reset() {
        queue.async { [self] in
            SherpaOnnxVoiceActivityDetectorReset(vad)
            inSpeech = false
            active = true
            fed = 0
        }
    }

    /// Stop reporting until the next reset (feeding while inactive costs nothing).
    func pause() { queue.async { [self] in active = false } }

    func feed(_ samples: [Float]) {
        queue.async { [self] in
            guard active else { return }
            samples.withUnsafeBufferPointer {
                SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, $0.baseAddress, Int32($0.count))
            }
            fed += samples.count
            if !inSpeech, SherpaOnnxVoiceActivityDetectorDetected(vad) == 1 {
                inSpeech = true
                onEvent?(.speechStarted, fed)
            }
            if inSpeech, SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 {
                SherpaOnnxVoiceActivityDetectorClear(vad)
                inSpeech = false
                onEvent?(.speechEnded, fed)
            }
        }
    }

    /// Blocks until everything fed so far has been processed (offline self-tests).
    func sync() { queue.sync {} }

    /// Ends the current utterance immediately (used by offline self-tests at end of file).
    func flush() {
        queue.async { [self] in
            guard active else { return }
            SherpaOnnxVoiceActivityDetectorFlush(vad)
            if inSpeech || SherpaOnnxVoiceActivityDetectorEmpty(vad) == 0 {
                SherpaOnnxVoiceActivityDetectorClear(vad)
                inSpeech = false
                active = false
                onEvent?(.speechEnded, fed)
            }
        }
    }
}
