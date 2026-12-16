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
        talk.controller.runner.standIn = { intent, _, _, _ in done.append(intent.tool); return Told(said: confirmation) }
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

    /// What the AI was asked to route, and a stand-in for every action.
    private final class Record { var routed: [String] = []; var ran: [Intent] = [] }

    private func talk(_ route: @escaping (String) -> (Int, Intent), actionTakes: Int = 0) throws -> (Talk, Record) {
        let talk = try Talk(), record = Record()
        talk.controller.routedAs = { text in
            record.routed.append(text)
            let (ms, intent) = route(text)
            try await Task.sleep(for: .milliseconds(ms))
            return intent
        }
        talk.controller.runner.standIn = { intent, _, _, _ in
            record.ran.append(intent)
            try? await Task.sleep(for: .milliseconds(actionTakes))
            return Told(said: "Done: \(intent.tool.rawValue).")
        }
        return (talk, record)
    }

    @Test("A word from the room is not put in front of his next question")
    func roomWord() async throws {
        let (talk, record) = try talk { ($0.hasPrefix("Nooo") ? 0 : 10, Intent(tool: $0.hasPrefix("Nooo") ? .noise : .webSearch, args: [])) }
        talk.say("Nooo.")
        talk.say("How far is the Moon from here?")
        #expect(await talk.until(10) { record.routed.count == 2 && talk.controller.turnsInFlight == 0 })
        #expect(record.routed.last == "How far is the Moon from here?")
        talk.controller.endSession()
    }

    @Test("A sentence cut by a pause is one request, even when its second half is one word said while the first is being understood")
    func halves() async throws {
        let (talk, record) = try talk { $0 == "How big is my" ? (200, Intent(tool: .noise, args: [])) : (0, Intent(tool: .fileQuery, args: [$0])) }
        talk.say("How big is my")
        talk.say("Downloads?")
        #expect(await talk.until(10) { !record.ran.isEmpty && talk.controller.turnsInFlight == 0 })
        #expect(record.routed == ["How big is my", "How big is my Downloads?"])
        #expect(record.ran.count == 1)
        talk.controller.endSession()
    }

    @Test("A request said right after \"enough about that\" is done: the talk is not closed under it")
    func wentOn() async throws {
        let (talk, record) = try talk { _ in (300, Intent(tool: .endTalk, args: ["quiet"])) }
        talk.say("OK that was enough about that")
        #expect(await talk.until(5) { record.routed.count == 1 })
        talk.say("Pause the music")
        #expect(await talk.until(10) { !record.ran.isEmpty })
        #expect(record.ran.first?.tool == .musicControl)
        #expect(talk.controller.phase == .session)
        talk.controller.endSession()
    }

    @Test("What was done is known to the next sentence, and never joined to it and done twice")
    func doneIsKnown() async throws {
        let (talk, record) = try talk({ _ in (0, Intent(tool: .timerSet, args: ["5 minutes"])) }, actionTakes: 300)
        talk.say("Set a timer for 5 minutes")
        #expect(await talk.until(5) { !record.ran.isEmpty })
        talk.say("What time is it now?")  // he has gone on: the timer's confirmation is not said
        #expect(await talk.until(10) { talk.controller.turnsInFlight == 0 })
        #expect(talk.controller.context.history.first?.did.contains("timer_set") == true)

        talk.controller.context = SessionContext()
        talk.controller.context.remember("Set a timer for 5 minutes", "Five minutes, started.", did: "timer_set")
        talk.controller.cutOff = nil
        talk.controller.noteCutOff()
        #expect(talk.controller.cutOff == nil)
        talk.controller.endSession()
    }

    @Test("One word of its own voice coming back is not a command; the same word as an answer to its question is")
    func ownWord() async throws {
        let (talk, record) = try talk { _ in (0, Intent(tool: .browserOpen, args: ["Telegram"])) }
        talk.controller.lastSpokenAt = .now
        talk.controller.lastSpoken = "Opening Telegram."
        talk.say("Telegram.")
        #expect(await talk.until(5) { talk.controller.turnsInFlight == 0 })
        #expect(record.routed.isEmpty && record.ran.isEmpty)
        talk.controller.lastSpokenAt = .now
        talk.controller.lastSpoken = "Telegram or Safari?"
        talk.say("Telegram.")
        #expect(await talk.until(5) { !record.ran.isEmpty })
        talk.controller.endSession()
    }

    @Test("A song by name: he hears at once that it is being looked for, and what was opened only when it is open")
    func lookingForVideo() async throws {
        let (talk, _) = try talk { _ in (0, Intent(tool: .youtubePlay, args: ["Some Singer"])) }
        var said: [String] = [], opened: [URL] = [], saidBeforeOpened = ""
        talk.controller.runner.standIn = nil
        talk.controller.runner.findOnYouTube = { _ in
            try? await Task.sleep(for: .seconds(2.5))
            return YouTubeFinder.channel("https://www.youtube.com/@SomeSinger") ?? .nothing
        }
        talk.controller.runner.openPage = { [controller = talk.controller] url, _ in
            opened.append(url)
            saidBeforeOpened = controller.speaker.currentText + controller.lastSpoken
        }
        let t0 = ContinuousClock.now
        talk.say("Put on the newest video of Some Singer")
        #expect(await talk.until(2) { talk.player.isPlaying })
        #expect(opened.isEmpty && talk.controller.speaker.currentText == Persona.looking(.english))
        #expect(t0.duration(to: .now) < .seconds(2))
        // Talked over, it is not the first half of a new request: the video would be opened twice.
        talk.controller.cutOff = nil
        talk.controller.noteCutOff()
        #expect(talk.controller.cutOff == nil && talk.controller.answering == nil)
        #expect(await talk.until(5) {
            if talk.controller.speaker.isSpeaking { said.append(talk.controller.speaker.currentText) }
            return said.last?.hasPrefix("Opened") == true
        })
        #expect(opened.map(\.absoluteString) == ["https://www.youtube.com/@SomeSinger/videos"])
        #expect(!saidBeforeOpened.contains("Opened"))
        #expect(said.last?.hasPrefix("Opened the videos of the YouTube channel") == true)  // whole: nothing of it cut off
        #expect(talk.controller.lastSpoken.hasPrefix("Opened the videos"))
        talk.controller.endSession()
    }
}
