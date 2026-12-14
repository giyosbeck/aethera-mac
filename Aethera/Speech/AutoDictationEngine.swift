import Foundation

/// Automatic dictation language (owner 2026-11-14: his Uzbek came out as nonsense because the setting still said
/// Russian/English — he expected it to just work). Since 2026-12-04 (owner: "use Telegram's language detection
/// ourselves") Telegram's tinylid listens first, as Telegram does: speech it hears as Russian or English goes to tinyasr's
/// en-ru-uk model alone, and only speech it hears as Uzbek goes to the uz model — whose text must also read as Uzbek
/// (`pick`). tinylid alone is not enough on the owner's own voice: on his 551 logged utterances it heard his accented
/// English as Uzbek ("Open my downloads folder" → uz 0.63) — 83 false Uzbek against 25 by the words alone, 21 with
/// both (Uzbek kept 62 of 75, words alone 67, three of which were English); see CLAUDE.md. Without tinylid's model the
/// uz model hears every press and the words decide, as before.
actor AutoDictationEngine: DictationEngine {
    private let russianEnglish: Transcriber
    private let uzbek: UzbekTranscriber
    private(set) var isReady = false

    init(russianEnglish: Transcriber, uzbek: UzbekTranscriber) {
        self.russianEnglish = russianEnglish
        self.uzbek = uzbek
    }

    /// Aethera on: the Uzbek model stays loaded for Uzbek commands; off: it may unload when idle.
    func keepUzbekLoaded(_ on: Bool) async {
        await uzbek.setKeepLoaded(on)
        if on, UzbekTranscriber.isInstalled() { try? await uzbek.warmUp() }
    }

    func warmUp() async throws {
        try await russianEnglish.warmUp()
        isReady = true
        let uzbek = self.uzbek
        Task.detached(priority: .utility) {
            try? await uzbek.warmUp()
            try? await TinyLID.shared.warmUp()
        }
    }

    /// The Uzbek model alone (Uzbek mode): nil without the model or without speech in `samples`.
    func uzbekOnly(_ samples: [Float]) async -> Transcriber.Output? {
        guard UzbekTranscriber.isInstalled(), SpeechEndpointer.containsSpeech(samples) != false else { return nil }
        return try? await uzbek.transcribe(samples)
    }

    func transcribe(_ samples: [Float]) async throws -> Transcriber.Output {
        async let heard = Self.language(samples)
        let p = try await russianEnglish.transcribe(samples)
        return await secondOpinion(p, samples, language: await heard)
    }

    /// The Russian/English model already heard `samples` as `p`: when tinylid heard Uzbek (`language`; nil = tinylid
    /// is missing or failed, so it may be), the Uzbek model hears them too and `pick` chooses. Voice commands use this
    /// (owner 2026-11-14: "I speak Uzbek to Aethera, not only in dictation") with `checkWords`: voice turns are noisier,
    /// and the Uzbek model writes Russian in Uzbek letters — so one Uzbek word (`UzbekText.uzbekWord`) is not enough there.
    func secondOpinion(_ p: Transcriber.Output, _ samples: [Float], language: TinyLID.Guess?,
                       checkWords: Bool = false) async -> Transcriber.Output {
        // The Uzbek model only when it is there and Silero hears speech (a model can write words where nobody spoke).
        guard Self.asksUzbek(language), UzbekTranscriber.isInstalled(),
              SpeechEndpointer.containsSpeech(samples) != false,
              let k = try? await uzbek.transcribe(samples) else { return p }
        var chosen = Self.pick(russianEnglish: p, uzbek: k)
        if checkWords, chosen.uzbek, !UzbekText.mostlyUzbek(k.text) {
            chosen = Transcriber.Output(text: p.text, confidence: p.confidence, seconds: chosen.seconds,
                                        paragraphs: p.paragraphs)
        }
        Log.dictation.notice("auto language: tinylid=\(language.map { "\($0.language.rawValue) \(String(format: "%.2f", $0.sureness))" } ?? "-", privacy: .public) -> \(chosen.uzbek ? "uzbek" : "ru/en")")
        return chosen
    }

    /// tinylid on `samples`, or nil when its model is missing or it failed (the words decide then).
    nonisolated static func language(_ samples: [Float]) async -> TinyLID.Guess? {
        guard TinyLID.isInstalled() else { return nil }
        do { return try await TinyLID.shared.guess(samples) } catch {
            Log.dictation.error("tinylid failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: - Pure (tested)

    /// The Uzbek model listens when tinylid's likeliest language is Uzbek — or tinylid couldn't say.
    nonisolated static func asksUzbek(_ language: TinyLID.Guess?) -> Bool {
        (language?.language ?? .uzbek) == .uzbek
    }

    /// The Uzbek text when it reads as Uzbek — on Russian or English speech the uz model writes words that don't (the
    /// same word check voice commands use); one word: `UzbekText.uzbekWord`. tinyasr gives no confidence to compare
    /// (Kotib's confidence decided here until 2026-12-04). The time is both models' time (that's what the owner waited).
    nonisolated static func pick(russianEnglish p: Transcriber.Output, uzbek k: Transcriber.Output) -> Transcriber.Output {
        let seconds = p.seconds + k.seconds
        let uzbekWins = UzbekText.mostlyUzbek(k.text) || UzbekText.uzbekWord(k.text)
        guard uzbekWins, !k.text.isEmpty else {
            return Transcriber.Output(text: p.text, confidence: p.confidence, seconds: seconds, paragraphs: p.paragraphs)
        }
        return Transcriber.Output(text: k.text, confidence: k.confidence, seconds: seconds, uzbek: true,
                                  paragraphs: k.paragraphs)
    }
}
