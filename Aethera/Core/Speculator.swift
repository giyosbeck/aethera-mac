import Foundation

/// The owner's idea (2026-11-12): listen ahead while the user is still talking.
/// Every ~0.4 s of new speech, the audio so far is transcribed (Neural Engine); a partial that already covers the
/// whole utterance replaces the final transcription, and every partial tells a real barge-in from echo.
/// Until 2026-12-14 each changed partial was also routed (and questions answered) by the local model in the
/// background; with the AI on an API that would be a paid request every 0.4 s, so routing waits for the final words.
@MainActor
final class Speculator {
    private let transcriber: Transcriber
    private var loop: Task<Void, Never>?

    /// Latest wake-stripped partial command and how many samples of the capture it covered.
    private(set) var latestCommand = ""
    /// The same partial before the wake word was stripped (tells "Jarvis, YouTube" from a stray "YouTube").
    private(set) var latestRaw = ""
    /// The model's confidence in `latestRaw` (tinyasr reports none: 1; Parakeet's decided Uzbek until 2026-12-04).
    private(set) var latestConfidence: Float = 0
    private(set) var latestCovered = 0
    var speechStarted = false
    /// Every new partial transcript (raw, wake word included) — used to tell a real barge-in from echo.
    var onPartial: (@MainActor (String) -> Void)?

    init(transcriber: Transcriber) {
        self.transcriber = transcriber
    }

    func start(snapshot: @escaping @MainActor () -> [Float]) {
        stop()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                await self.step(audio: snapshot())
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        latestCommand = ""
        latestRaw = ""
        latestConfidence = 0
        latestCovered = 0
        speechStarted = false
    }

    /// What was prepared for one finished utterance — taken out before the speculator restarts for the next one.
    struct Harvest: Sendable {
        let transcript: String?          // raw words, set when a partial already covers the whole utterance
        var confidence: Float? = nil     // the model's, for `transcript`
    }

    /// Hands over this utterance's preparations (without cancelling them) and resets for the next utterance.
    func harvest(sampleCount: Int) -> Harvest {
        let covers = coversAll(sampleCount: sampleCount)
        let h = Harvest(transcript: covers ? latestRaw : nil, confidence: covers ? latestConfidence : nil)
        stop()
        return h
    }

    /// A partial that already covers the whole utterance (taken during the closing silence) can replace final STT.
    func coversAll(sampleCount: Int) -> Bool {
        !latestCommand.isEmpty && latestCovered >= sampleCount - 4_800  // within 0.3 s of the end
    }

    private func step(audio: [Float]) async {
        guard speechStarted, audio.count - latestCovered >= 4_800 else { return }
        guard let out = try? await transcriber.transcribe(audio) else { return }
        onPartial?(out.text)
        let command = WakePhrase.strip(out.text)
        latestRaw = out.text
        latestConfidence = out.confidence
        latestCommand = command
        latestCovered = audio.count
    }

    /// Same words regardless of case, punctuation and spacing.
    nonisolated static func key(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
