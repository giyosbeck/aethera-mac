import FluidAudio
import Foundation

/// Russian + English speech to text: Telegram's tinyasr en-ru-uk model (owner 2026-12-03). Parakeet, which did this
/// until then and stayed as the fallback, was removed on 2026-12-04 (owner: "the old STT models are no longer needed").
/// Without tinyasr's models on this Mac (`SpeechEngine.tinyasr`) every call throws `TinyASR.Failure.modelMissing`.
/// The model loads in ~0.1 s on first use and is released after 5 idle minutes unless kept loaded (`TinyASR`).
actor Transcriber {
    struct Output: Sendable {
        let text: String
        /// tinyasr reports no confidence: always 1 (the event log still has the column).
        let confidence: Float
        let seconds: TimeInterval
        /// The text came from the Uzbek model (no 4B punctuation/polish on it).
        var uzbek = false
    }

    /// Fixed per instance (tests pass false to get a Mac without the models).
    private let available: Bool

    init(tinyasr: Bool = SpeechEngine.tinyasr) {
        available = tinyasr
    }

    var isReady: Bool { available }

    /// Aethera mode keeps the model resident: an idle unload would add a reload to the next command.
    func setKeepLoaded(_ on: Bool) {
        if available { TinyASR.shared.setKeepLoaded(on, model: .russianEnglish) }
    }

    /// Safe to call often (every key-down): loads only if not loaded.
    func warmUp() async throws {
        guard available else { throw TinyASR.Failure.modelMissing("en-ru-uk.tzf") }
        try await TinyASR.shared.warmUp(.russianEnglish)
    }

    func transcribe(_ samples: [Float]) async throws -> Output {
        try await transcribeWords(samples).output
    }

    /// Notes: the text with each word's time in `samples` (seconds from their start).
    func transcribeWords(_ samples: [Float]) async throws -> (output: Output, words: [WordTiming]) {
        guard available else { throw TinyASR.Failure.modelMissing("en-ru-uk.tzf") }
        let r = try await TinyASR.shared.transcribe(samples, model: .russianEnglish)
        return (Output(text: r.text, confidence: 1, seconds: r.seconds), r.words)
    }
}
