import Foundation

/// What turns a dictation into text. tinyasr's en-ru-uk model hears Russian and English; Uzbek has its own model.
protocol DictationEngine: Actor {
    var isReady: Bool { get }
    func warmUp() async throws
    func transcribe(_ samples: [Float]) async throws -> Transcriber.Output
}

extension Transcriber: DictationEngine {}

/// Uzbek speech: Telegram's tinyasr uz model (owner 2026-12-03 — WER 7.5% against Kotib's 10.4% on the owner's own
/// reference, ~1.5% of real time). Kotib (Whisper via WhisperKit) was removed on 2026-12-04: owner "Kotib kerak emas,
/// faqat Telegram modellari", with Aethera Mac going GPL-3.0 so every build can carry tinyasr. Without tinyasr's models
/// on this Mac (`SpeechEngine.tinyasr`) there is no Uzbek: every call throws `Failure.modelMissing`.
actor UzbekTranscriber: DictationEngine {
    enum Failure: Error, Equatable {
        /// tinyasr's models are not on this Mac (scripts/build-tinyasr.sh puts them there).
        case modelMissing
    }

    /// Fixed per instance (tests pass false to get a Mac without the models).
    private let available: Bool

    init(tinyasr: Bool = SpeechEngine.tinyasr) {
        available = tinyasr
    }

    var isReady: Bool { available }

    /// While Aethera listens for its name the model stays loaded: an Uzbek command shouldn't wait for a reload.
    func setKeepLoaded(_ on: Bool) {
        if available { TinyASR.shared.setKeepLoaded(on, model: .uzbek) }
    }

    /// Uzbek can be heard on this Mac.
    nonisolated static func isInstalled() -> Bool { SpeechEngine.tinyasr }

    /// Called on every dictation key-down.
    func warmUp() async throws {
        guard available else { throw Failure.modelMissing }
        try await TinyASR.shared.warmUp(.uzbek)
    }

    /// Dictation, Uzbek commands, Notes. tinyasr reports no confidence: 1 is stored; language decisions read the
    /// words (and tinylid in Mixed mode).
    func transcribe(_ samples: [Float]) async throws -> Transcriber.Output {
        guard available else { throw Failure.modelMissing }
        let r = try await TinyASR.shared.transcribe(samples, model: .uzbek)
        return Transcriber.Output(text: r.text, confidence: 1, seconds: r.seconds, uzbek: true, paragraphs: r.paragraphs)
    }
}
