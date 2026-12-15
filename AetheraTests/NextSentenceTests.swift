import AppKit
import Testing
@testable import Aethera

/// He says a sentence, the answer to it starts, and he says the next one. Until 2026-12-15 the second waited for the whole
/// first answer (8.8 s to its first sound in his log). The real turn code, with the words given instead of heard, a
/// player that plays in silence, and only requests that need no AI.
@MainActor
@Suite("The next sentence doesn't wait for the answer to the last one", .serialized)
struct NextSentenceTests {
    /// Plays as long as it is told to, or until it is stopped.
    private final class Player: VoiceOutput {
        private(set) var isPlaying = false
        private var stopped = false
        func play(_ chunk: PCMChunk) async {
            stopped = false
            isPlaying = true
            defer { isPlaying = false }
            let end = ContinuousClock.now + .milliseconds(Int(Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate * 1000))
            while !stopped, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func enqueue(_ chunk: PCMChunk) {}
        func stopPlayback() { stopped = true }
        func setVolume(_ volume: Float) {}
    }

    @MainActor
    private final class Talk {
        let controller: AssistantController
        let player = Player()

        init() throws {
            NSSound(named: "Tink")?.volume = 0
            let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "next-\(UUID().uuidString)")))
            settings.language = .english
            let log = try EventLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("next-\(UUID().uuidString).sqlite"))
            controller = AssistantController(model: NotchModel(), recorder: AudioRecorder(rehearsalSwitch: 0), transcriber: Transcriber(),
                                             brain: CommandBrain(), speaker: Speaker(settings: settings, output: player) { text in
                                                 // Silence, as long as the words take to say.
                                                 SpeechAudio.buffer([Float](repeating: 0, count: text.count * 1600), sampleRate: 24_000)
                                                     .map(PCMChunk.init)
                                             },
                                             settings: settings, log: log)
            controller.heardAs = { AssistantController.Heard(text: $0, uzbek: false, output: nil, switchTo: nil, outside: false) }
            controller.startSession()
            controller.sessionTurns = 1
        }

        func say(_ words: String) { controller.enqueueTurn(samples: [], knownText: words, harvest: nil) }

        func until(_ seconds: Double, _ done: @escaping @MainActor () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                guard ContinuousClock.now < end else { return false }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return true
        }

        /// The skill list: a long answer said from code.
        func startLongAnswer() async -> Bool {
            say("What can you do?")
            return await until(20) { self.player.isPlaying && self.controller.answering != nil }
        }
    }

    @Test("An answer stops for his next sentence, which is answered at once")
    func answerGivesWay() async throws {
        let talk = try Talk()
        #expect(await talk.startLongAnswer())
        let t0 = ContinuousClock.now
        talk.say("What time is it now?")
        #expect(await talk.until(10) { talk.controller.lastSpoken.contains(":") || talk.controller.lastSpoken.contains("o'clock") })
        // The list takes over 10 s to say; the clock's line needs a render, not a wait for it.
        #expect(t0.duration(to: .now) < .seconds(3))
        talk.controller.endSession()
    }

    @Test("Its own words coming back through the microphone, and a stray word, don't cut the answer")
    func echoAndNoiseDoNot() async throws {
        let talk = try Talk()
        #expect(await talk.startLongAnswer())
        let before = talk.controller.speaker.interruptions
        talk.say(talk.controller.speaker.currentText.split(separator: " ").prefix(6).joined(separator: " "))
        talk.say("Vale.")
        #expect(await talk.until(5) { talk.controller.turnsInFlight == 1 })  // both were dropped; the answer goes on
        #expect(talk.controller.speaker.interruptions == before)
        #expect(talk.controller.speaker.isSpeaking)
        talk.controller.endSession()
    }

    @Test("What an action did is said to the end, and the action is done, whatever he says next")
    func confirmationStays() async throws {
        let talk = try Talk()
        var done: [Tool] = []
        // No AI is connected in tests, so these facts are said as they are.
        let confirmation = "Telegram is open, and it is in front of everything else on this screen now."
        talk.controller.runner.standIn = { intent, _, _, _ in done.append(intent.tool); return confirmation }
        talk.say("Open Telegram")
        #expect(await talk.until(20) { talk.player.isPlaying })
        #expect(talk.controller.lastSpoken == confirmation && talk.controller.answering == nil)
        let before = talk.controller.speaker.interruptions
        let t0 = ContinuousClock.now
        talk.say("What time is it now?")
        #expect(await talk.until(20) { talk.controller.lastSpoken != confirmation })
        #expect(t0.duration(to: .now) > .seconds(2))  // it waited for the confirmation
        #expect(talk.controller.speaker.interruptions == before)
        #expect(done == [.browserOpen])
        talk.controller.endSession()
    }

    @Test("A question left without its answer is the first half of what he says next only when the words go on with it")
    func oneThought() {
        let now = Date.now
        #expect(AssistantController.joined("and in Samarkand", cutOff: ("What is the weather like in Tashkent", now)) != nil)
        #expect(AssistantController.joined("What time is it?", cutOff: ("Tell me about Samarkand.", now)) == nil)
    }
}
