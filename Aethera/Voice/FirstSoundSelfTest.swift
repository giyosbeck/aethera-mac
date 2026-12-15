import Foundation

/// `--selftest-first-sound`: Uzbek replies through the real `Speaker` and a real (muted) player, timed from `say` to the
/// first buffer handed to the player — what the user waits for once the reply's text is ready. Each reply gets a fresh
/// Speaker (no phrase cache) with Gapiring loaded and warmed, as after `warmUp`. Also checks that a stop is obeyed at
/// once and that a newer reply is never cut by the rest of an older reply in parts. Prints one JSON line per case.
/// Touches no settings and no history; nothing is heard (the player is muted).
@MainActor
enum FirstSoundSelfTest {
    static let replies = [
        "Xoʻp, taymer oʻn daqiqaga qoʻyildi.",
        "Ertaga Toshkentda havo bulutli boʻladi, kunduzi oʻn besh daraja issiq. Kechqurun yomgʻir yogʻishi mumkin.",
    ] + (VoiceSelfTest.cases.first { $0.0 == .uzbek }?.1 ?? [])

    /// Lines that take the whole-sentence path: the other languages' voices, and an Uzbek line already in the phrase
    /// cache (`fresh` prerenders «Salom.»).
    static let wholeSentence: [(String, SpokenLanguage)] = [
        ("Done. I set a timer for ten minutes.", .english), ("Готово. Я поставил таймер на десять минут.", .russian),
        ("Salom.", .uzbek),
    ]

    static func run() async {
        guard GapiringSynth.bundledDirectory != nil else { print(#"{"error":"Gapiring not bundled"}"#); return }
        for text in replies { await measure("first-sound", text, .uzbek) }
        for (text, language) in wholeSentence { await measure("whole-sentence", text, language) }
        await stopCheck()
        await supersedeCheck()
    }

    private static func measure(_ name: String, _ text: String, _ language: SpokenLanguage) async {
        let (speaker, probe) = await fresh(warm: language)
        let t0 = ContinuousClock.now
        await speaker.say(text, language: language)
        let total = t0.duration(to: .now)
        guard let first = probe.events.first else { print(line(["case": name, "text": text, "error": "nothing played"])); return }
        print(line(["case": name, "lang": language.rawValue, "text": text, "first_ms": SelfTest.ms(t0.duration(to: first.at)),
                    "total_ms": SelfTest.ms(total), "audio_ms": Int(probe.events.map(\.seconds).reduce(0, +) * 1000),
                    "buffers": probe.events.count, "max_gap_ms": probe.maxGapMs]))
    }

    /// "Stop" in the middle of a sentence: `say` returns at once and nothing more reaches the player.
    private static func stopCheck() async {
        let (speaker, probe) = await fresh()
        let task = Task { await speaker.say(replies[1], language: .uzbek) }
        while probe.events.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(300))
        let stopAt = ContinuousClock.now
        speaker.stop()
        await task.value
        let late = probe.events.filter { $0.at > stopAt }.count
        let returned = SelfTest.ms(stopAt.duration(to: .now))
        print(line(["case": "stop", "returned_ms": returned, "buffers_after_stop": late,
                    "ok": late == 0 && returned < 250]))
    }

    /// A reply in parts (Uzbek, a Russian quote, Uzbek) is followed by a newer reply: the older one's remaining parts
    /// must not cut the newer one.
    private static func supersedeCheck() async {
        let (speaker, probe) = await fresh()
        let older = "Aziz yozibdi: «Привет, я задержусь на полчаса». Javob yozaymi?"
        let newer = "Yangi xabar keldi."
        let task = Task { await speaker.say(older, language: .uzbek) }
        while probe.events.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(300))
        let startAt = ContinuousClock.now
        await speaker.say(newer, language: .uzbek)
        await task.value
        let olderAfter = probe.events.filter { $0.at > startAt && $0.text != newer }.count
        let newerPlayed = probe.events.contains { $0.text == newer }
        print(line(["case": "supersede", "parts": Speaker.voiced(older, language: .uzbek).count,
                    "older_buffers_after_newer": olderAfter, "newer_played": newerPlayed,
                    "ok": olderAfter == 0 && newerPlayed]))
    }

    /// A Speaker on a muted player with Gapiring (and `warm`'s voice) loaded and one line rendered (the first run of a
    /// model is slower).
    private static func fresh(warm: SpokenLanguage = .uzbek) async -> (Speaker, Probe) {
        let probe = Probe()
        let speaker = Speaker(settings: AppSettings(defaults: UserDefaults(suiteName: "aethera-first-sound") ?? .standard),
                              output: probe)
        probe.speaker = speaker
        await speaker.prerender(["Salom."], language: .uzbek)
        if warm != .uzbek { await speaker.prerender([warm == .russian ? "Хорошо." : "Okay."], language: warm) }
        return (speaker, probe)
    }

    private static func line(_ row: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// The muted player, noting when each buffer reaches it, how long it plays and which text Speaker was saying.
    @MainActor
    final class Probe: VoiceOutput {
        struct Event { let at: ContinuousClock.Instant; let seconds: Double; let text: String }
        private let inner = StandaloneOutput(muted: true)
        weak var speaker: Speaker?
        private(set) var events: [Event] = []
        /// Longest silence the player would have waited for the next buffer (an audible gap), after the first.
        private(set) var maxGapMs = 0
        private var playheadEnd: ContinuousClock.Instant?

        func play(_ chunk: PCMChunk) async {
            note(chunk)
            await inner.play(chunk)
        }

        func enqueue(_ chunk: PCMChunk) {
            note(chunk)
            inner.enqueue(chunk)
        }

        func stopPlayback() {
            playheadEnd = nil
            inner.stopPlayback()
        }

        func setVolume(_ volume: Float) { inner.setVolume(volume) }

        private func note(_ chunk: PCMChunk) {
            let now = ContinuousClock.now
            let seconds = Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate
            if let end = playheadEnd, now > end { maxGapMs = max(maxGapMs, SelfTest.ms(end.duration(to: now))) }
            playheadEnd = max(now, playheadEnd ?? now) + .milliseconds(Int(seconds * 1000))
            events.append(Event(at: now, seconds: seconds, text: speaker?.currentText ?? ""))
        }
    }
}
