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

    /// Dictation and commands (the foreground) come first; CRM voice messages (`transcribeInBackground`) wait for them.
    /// Owner's Mac 2026-11-22: a 17-voice CRM batch ran on this same model right after launch, and his dictation
    /// waited behind it (177 s from key release to text). `foreground` counts calls in flight; `lastForeground` is the
    /// last key-down (`warmUp`) or finished call, because a held key types its pieces into the same queue.
    private var foreground = 0
    private var lastForeground = ContinuousClock.now - .seconds(3600)
    /// Background work starts only this long after the last foreground use: the pauses inside one dictation, and a
    /// second press right after the first, stay free of a CRM job.
    nonisolated static let backgroundQuiet: Duration = .seconds(20)

    /// Called on every dictation key-down, so it also marks the foreground as busy (even when the model is missing).
    func warmUp() async throws {
        lastForeground = .now
        guard available else { throw Failure.modelMissing }
        try await TinyASR.shared.warmUp(.uzbek)
    }

    /// Foreground: dictation, Uzbek commands, Notes.
    func transcribe(_ samples: [Float]) async throws -> Transcriber.Output {
        foreground += 1
        lastForeground = .now
        defer {
            foreground -= 1
            lastForeground = .now
        }
        return try await run(samples)
    }

    /// Background (CRM voice messages): waits until no dictation has used the model for `backgroundQuiet`, so it
    /// never sits in front of a key press. A background job already running still finishes first.
    func transcribeInBackground(_ samples: [Float]) async throws -> Transcriber.Output {
        try await waitForForegroundQuiet()
        return try await run(samples)
    }

    /// Other background work (the CRM's speaker split) waits the same way.
    func waitForForegroundQuiet() async throws {
        while !Self.mayRunBackground(foreground: foreground, sinceForeground: lastForeground.duration(to: .now)) {
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    nonisolated static func mayRunBackground(foreground: Int, sinceForeground: Duration) -> Bool {
        foreground == 0 && sinceForeground >= backgroundQuiet
    }

    /// tinyasr reports no confidence: 1 is stored; language decisions read the words (and tinylid in Mixed mode).
    private func run(_ samples: [Float]) async throws -> Transcriber.Output {
        guard available else { throw Failure.modelMissing }
        let r = try await TinyASR.shared.transcribe(samples, model: .uzbek)
        return Transcriber.Output(text: r.text, confidence: 1, seconds: r.seconds, uzbek: true)
    }
}
