import Foundation

/// The owner's idea (2026-11-12): think while the user is still talking.
/// Every ~0.4 s of new speech, the audio so far is transcribed (Neural Engine) and — if the words changed —
/// routed (and, for questions, answered) in the background. When the user stops, the final words are compared
/// with the speculated ones: on a match the prepared result is used instantly; on a mismatch the normal path
/// runs, so speculation can only make Aethera faster, never slower or wrong.
/// Side effects (opening, reminders, messages) are NEVER executed here — only thinking.
@MainActor
final class Speculator {
    private let transcriber: Transcriber
    private let brain: CommandBrain
    private var loop: Task<Void, Never>?
    private var routeTask: (key: String, task: Task<CommandBrain.Routed, Error>)?
    private var answerTask: (key: String, task: Task<String, Error>)?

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
    /// Draft answers while the user talks. Off with the 4B speaking model: both models on the GPU at once slowed
    /// routing from ~280 to ~600 ms (owner's test, 2026-11-13).
    var speculateAnswers = true
    /// Context line for prepared answers — must be the same one the final answer would get.
    var answerContext: (@MainActor () -> String)?

    init(transcriber: Transcriber, brain: CommandBrain) {
        self.transcriber = transcriber
        self.brain = brain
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
        routeTask?.task.cancel()
        answerTask?.task.cancel()
        routeTask = nil
        answerTask = nil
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
        let routeKey: String?
        let route: Task<CommandBrain.Routed, Error>?
        let answerKey: String?
        let answer: Task<String, Error>?

        func routed(for command: String) -> Task<CommandBrain.Routed, Error>? {
            routeKey == Speculator.key(command) ? route : nil
        }

        func answer(for command: String) -> Task<String, Error>? {
            answerKey == Speculator.key(command) ? answer : nil
        }

        /// Frees the LLM from speculative work nobody will use (no-op for tasks already finished).
        func discard() {
            route?.cancel()
            answer?.cancel()
        }
    }

    /// Hands over this utterance's preparations (without cancelling them) and resets for the next utterance.
    func harvest(sampleCount: Int) -> Harvest {
        let covers = coversAll(sampleCount: sampleCount)
        let h = Harvest(transcript: covers ? latestRaw : nil, confidence: covers ? latestConfidence : nil,
                        routeKey: routeTask?.key, route: routeTask?.task,
                        answerKey: answerTask?.key, answer: answerTask?.task)
        routeTask = nil
        answerTask = nil
        stop()
        return h
    }

    /// A partial that already covers the whole utterance (taken during the closing silence) can replace final STT.
    func coversAll(sampleCount: Int) -> Bool {
        !latestCommand.isEmpty && latestCovered >= sampleCount - 4_800  // within 0.3 s of the end
    }

    /// The speculative routing for exactly this command, if one was started.
    func routed(for command: String) -> Task<CommandBrain.Routed, Error>? {
        routeTask.flatMap { $0.key == Self.key(command) ? $0.task : nil }
    }

    func answer(for command: String) -> Task<String, Error>? {
        answerTask.flatMap { $0.key == Self.key(command) ? $0.task : nil }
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
        let key = Self.key(command)
        guard !key.isEmpty, key != routeTask?.key else { return }
        routeTask?.task.cancel()
        answerTask?.task.cancel()
        answerTask = nil
        let brain = self.brain
        let rt = Task { try await brain.route(command) }
        routeTask = (key, rt)
        // Questions: start writing the answer too — the slowest part of a reply (~0.8 s on the 2B model).
        Task { [weak self] in
            guard self?.speculateAnswers == true,
                  let r = try? await rt.value, r.intent.tool == .answer, !Task.isCancelled,
                  let self, self.routeTask?.key == key else { return }
            let language = SpokenLanguage.detect(command)
            let context = self.answerContext?() ?? LocationProvider.shared.contextLine()
            self.answerTask = (key, Task { try await brain.answer(command, language: language, context: context) })
        }
    }

    /// Same words regardless of case, punctuation and spacing.
    nonisolated static func key(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
