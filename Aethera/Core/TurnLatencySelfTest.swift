import AppKit
import os

/// `--selftest-turns [--runs N] [--only CASE] [--first] [--whole]`: what the user waits for — the end of his words to the first
/// sound of the reply — through the real conversation code: `AssistantController` with its voice activity detection,
/// Smart Turn, tinyasr, the router, the connected AI and the voices. Only the two ends are stand-ins: questions read by
/// Aethera's own voices arrive in real time where the microphone's audio would, and the reply goes to a muted player.
/// The microphone is never opened, and history and memory live in a throwaway folder (`AppPaths`).
///
/// Turns follow each other inside one conversation; with `--first` every turn opens a new one, which also pays for the
/// switch to echo cancellation (a stand-in pause, as long as the real switch in the owner's log of 2026-12-15). A reply
/// is stopped once its first sound is known; `--whole` plays it to the end and reports the longest silence inside it.
@MainActor
enum TurnLatencySelfTest {
    struct Case {
        let key: String
        let mode: AppSettings.AssistantLanguage
        let voice: SpokenLanguage
        /// One per run, so no answer leans on an earlier one.
        let said: [String]
    }

    static let cases: [Case] = [
        Case(key: "uz-question", mode: .uzbek, voice: .uzbek,
             said: ["Urush va tinchlik romanini kim yozgan?", "Oy Yerdan qancha uzoqlikda joylashgan?",
                    "Osmon nima uchun koʻk rangda koʻrinadi?"]),
        Case(key: "ru-question", mode: .russian, voice: .russian,
             said: ["Кто написал роман Война и мир?", "Сколько километров от Земли до Луны?", "Почему небо голубое?"]),
        Case(key: "en-question", mode: .english, voice: .english,
             said: ["Who wrote the novel War and Peace?", "How far is the Moon from the Earth?", "Why is the sky blue?"]),
        Case(key: "uz-timer", mode: .uzbek, voice: .uzbek,
             said: ["Besh daqiqaga taymer qoʻy.", "Oʻn daqiqaga taymer qoʻy.", "Yigirma daqiqaga taymer qoʻy."]),
        Case(key: "uz-time", mode: .uzbek, voice: .uzbek, said: ["Hozir soat nechchi?"]),
        Case(key: "ru-time", mode: .russian, voice: .russian, said: ["Который сейчас час?"]),
        Case(key: "en-time", mode: .english, voice: .english, said: ["What time is it now?"]),
        // Routed by the AI to a command: an answer started meanwhile must leave no trace.
        Case(key: "uz-command", mode: .uzbek, voice: .uzbek, said: ["Batareya zaryadi qancha qoldi?"]),
        // Really looked for; the page it would open is not opened.
        Case(key: "uz-youtube", mode: .uzbek, voice: .uzbek,
             said: ["YouTubeda Yulduz Usmonovaning Muhabbat qoʻshigʻini qoʻyib ber.", "Hamdam Sobirovning oxirgi videosini qoʻyib ber."]),
    ]

    /// The real switch took 332 ms in one conversation and 1,380 ms in the first one after a restart.
    static let echoSwitch = 0.33

    static func run(_ args: [String]) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let value = { (flag: String) in args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        let runs = value("--runs").flatMap(Int.init) ?? 3, only = value("--only"), first = args.contains("--first")
        let whole = args.contains("--whole")
        guard let config = LLMConfig.current() else { print(#"{"error":"no AI connected"}"#); return }
        print(line(["provider": config.provider.rawValue, "model": config.model, "first_turns": first]))
        NSSound(named: "Tink")?.volume = 0  // the conversation's opening sound
        let chosen = cases.filter { only == nil || $0.key.hasPrefix(only ?? "") }
        var clips: [String: Clip] = [:]
        for c in chosen {
            for text in c.said { clips[text] = await Clip(text, voice: c.voice) }
        }
        guard let stage = await Stage() else { print(#"{"error":"stage"}"#); return }
        // One turn nobody counts, with a question of its own (the next ones would lean on its answer): models and
        // connections are loaded by it, as they are after the day's first talk.
        let warmUp = Case(key: "warm-up", mode: .uzbek, voice: .uzbek, said: ["Fransiyaning poytaxti qaysi shahar?"])
        if let clip = await Clip(warmUp.said[0], voice: .uzbek) { _ = await stage.turn(warmUp, clip, newConversation: true, whole: false) }
        var firsts: [String: [Int]] = [:]
        for run in 0..<runs {
            for c in chosen {
                let text = c.said[run % c.said.count]
                guard let clip = clips[text] else { print(line(["case": c.key, "said": text, "error": "no clip"])); continue }
                let row = await stage.turn(c, clip, newConversation: first, whole: whole)
                print(line(["case": c.key, "run": run + 1, "said": text].merging(row) { a, _ in a }))
                if let ms = row["first_ms"] as? Int { firsts[c.key, default: []].append(ms) }
            }
        }
        for c in chosen {
            let ms = (firsts[c.key] ?? []).sorted()
            guard !ms.isEmpty else { continue }
            print(line(["summary": c.key, "runs": ms.count, "median_ms": ms[ms.count / 2], "min_ms": ms[0], "max_ms": ms[ms.count - 1]]))
        }
    }

    static func line(_ row: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// A question as 16 kHz audio, and where its last word ends.
    struct Clip {
        let samples: [Float]
        let speechEnd: Int

        init(samples: [Float], speechEnd: Int) {
            self.samples = samples
            self.speechEnd = speechEnd
        }

        init?(_ text: String, voice: SpokenLanguage) async {
            guard let engine = Voices.usable(for: voice).first, let render = VoiceSelfTest.renderer(engine),
                  let (raw, rate) = await render(text), !raw.isEmpty else { return nil }
            samples = VoiceSelfTest.resampled(raw, from: rate, to: AudioRecorder.sampleRate)
            speechEnd = Self.lastWord(samples)
        }

        /// The end of the last 20 ms that is louder than 1 % (−40 dB) of the loudest 20 ms.
        static func lastWord(_ samples: [Float]) -> Int {
            let size = 320
            let levels = stride(from: 0, to: samples.count, by: size).map {
                AudioRecorder.rms(Array(samples[$0..<min($0 + size, samples.count)]))
            }
            let floor = (levels.max() ?? 0) * 0.01
            return min(samples.count, ((levels.lastIndex { $0 > floor } ?? levels.count - 1) + 1) * size)
        }
    }

    /// The controller on a muted player, and the microphone's stand-in.
    @MainActor
    final class Stage {
        private let controller: AssistantController
        private let probe = FirstSoundSelfTest.Probe()
        private let settings: AppSettings
        private let log: EventLog
        private let feeder: Feeder

        init?() async {
            let suite = "aethera-turns"
            guard let defaults = UserDefaults(suiteName: suite) else { return nil }
            defaults.removePersistentDomain(forName: suite)
            settings = AppSettings(defaults: defaults)
            guard let log = try? EventLog(url: EventLog.defaultURL()) else { return nil }
            self.log = log
            let recorder = AudioRecorder(rehearsalSwitch: TurnLatencySelfTest.echoSwitch)
            let transcriber = Transcriber(), uzbek = UzbekTranscriber()
            let speaker = Speaker(settings: settings, output: probe)
            probe.speaker = speaker
            controller = AssistantController(model: NotchModel(), recorder: recorder, transcriber: transcriber,
                                             brain: CommandBrain(), speaker: speaker, settings: settings, log: log)
            controller.uzbekEngine = AutoDictationEngine(russianEnglish: transcriber, uzbek: uzbek)
            controller.runner.openPage = { _, _ in }
            feeder = Feeder(recorder: recorder)
        }

        func turn(_ c: Case, _ clip: Clip, newConversation: Bool, whole: Bool) async -> [String: Any] {
            settings.language = c.mode
            if newConversation, controller.phase == .session { controller.endSession() }
            if controller.phase != .session {
                await wait(5) { self.controller.phase == .off }
                controller.talkFromNotch()
                await wait(10) { self.controller.phase == .session }
                // He starts talking about a second after Talk.
                try? await Task.sleep(for: .milliseconds(1000))
            }
            controller.context = SessionContext()
            controller.lastSpoken = ""
            controller.cutOff = nil
            let turns = controller.turnCounter
            let ended = await feeder.say(clip)
            guard await wait(8, until: { self.controller.turnCounter > turns }) else { return ["error": "not heard"] }
            let endpoint = SelfTest.ms(ended.duration(to: .now))
            let spoke = await wait(30) { self.probe.events.contains { $0.at > ended } }
            let sound = probe.events.first { $0.at > ended }?.at
            try? await Task.sleep(for: .milliseconds(150))  // an early first sentence has the rest of its turn behind it
            await wait(20) { self.controller.model.state == .result(self.controller.lastSpoken) }
            if !whole { controller.speaker.stop() }
            await wait(40) { self.controller.turnsInFlight == 0 }
            try? await Task.sleep(for: .milliseconds(400))
            var row: [String: Any] = ["endpoint_ms": endpoint]
            if whole { row["longest_silence_ms"] = silence(since: ended) }
            if spoke, let sound { row["first_ms"] = SelfTest.ms(ended.duration(to: sound)) }
            if let e = try? await log.recent(limit: 1).first {
                row["heard"] = e.transcript
                row["reply"] = e.reply ?? ""
                row["intent"] = e.intent ?? ""
                row["stt_ms"] = e.sttMs
                row["route_ms"] = e.routeMs
                row["total_ms"] = e.totalMs
                row["logged_hold_ms"] = e.holdMs ?? -1
                row["logged_first_ms"] = e.firstSoundMs ?? -1
            }
            return row
        }

        /// The longest wait between two pieces of one reply: the player had finished one and the next had not come.
        private func silence(since ended: ContinuousClock.Instant) -> Int {
            var end: ContinuousClock.Instant?, longest = 0
            for e in probe.events where e.at > ended {
                if let end, e.at > end { longest = max(longest, SelfTest.ms(end.duration(to: e.at))) }
                end = max(e.at, end ?? e.at) + .milliseconds(Int(e.seconds * 1000))
            }
            return longest
        }

        /// Looks every 2 ms until `done`, at most `seconds`; whether it happened.
        @discardableResult
        private func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                guard ContinuousClock.now < end else { return false }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return true
        }
    }

    /// Feeds the recorder a chunk every 32 ms, as a microphone does: a quiet room, with a clip in it when asked.
    final class Feeder: Sendable {
        private struct State {
            var clip: [Float] = []
            var next = 0
            var speechEnd = 0
            var ended: CheckedContinuation<ContinuousClock.Instant, Never>?
        }
        private static let chunk = 512
        private let state = OSAllocatedUnfairLock(uncheckedState: State())

        init(recorder: AudioRecorder) {
            Task.detached(priority: .high) { [state] in
                let start = ContinuousClock.now
                var n = 0
                while !Task.isCancelled {
                    let (samples, ended) = Self.next(state)
                    recorder.rehearse(samples)
                    if let ended { ended.waiting.resume(returning: .now - .microseconds(ended.ago * 1_000_000 / 16_000)) }
                    n += 1
                    try? await Task.sleep(until: start + .milliseconds(32 * n), tolerance: .milliseconds(1), clock: .continuous)
                }
            }
        }

        /// Plays the clip into the room; returns the moment its last word ended.
        func say(_ clip: Clip) async -> ContinuousClock.Instant {
            await withCheckedContinuation { c in
                state.withLockUnchecked { $0 = State(clip: clip.samples, next: 0, speechEnd: clip.speechEnd, ended: c) }
            }
        }

        private typealias Ended = (waiting: CheckedContinuation<ContinuousClock.Instant, Never>, ago: Int)

        private static func next(_ state: OSAllocatedUnfairLock<State>) -> ([Float], Ended?) {
            state.withLockUnchecked { s in
                let room = (0..<chunk).map { _ in Float.random(in: -0.0003...0.0003) }
                guard s.next < s.clip.count else { return (room, nil) }
                let end = min(s.next + chunk, s.clip.count)
                let samples = zip(room, s.clip[s.next..<end] + [Float](repeating: 0, count: chunk - (end - s.next))).map(+)
                s.next += chunk
                guard s.next >= s.speechEnd, let waiting = s.ended else { return (samples, nil) }
                s.ended = nil
                return (samples, (waiting, s.next - s.speechEnd))
            }
        }
    }
}
