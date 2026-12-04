import Foundation
import Testing
@testable import Aethera

// MARK: - Notch geometry

@Suite("NotchGeometry")
struct NotchGeometryTests {
    // 14" MacBook Pro: 1512x982 points, notch ~185x32.
    let mbp = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                            notchSize: CGSize(width: 185, height: 32))

    @Test("Panel is glued to the top edge and centred, so the shape grows out of the real notch")
    func topCentred() {
        let r = mbp.topCentredRect(size: CGSize(width: 300, height: 64))
        #expect(r.midX == 756)
        #expect(r.maxY == 982)
        #expect(r.height == 64)
    }

    @Test("A secondary display left of the main one has a negative origin — centring must use that screen")
    func offsetScreen() {
        let ext = NotchGeometry(screenFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), notchSize: .zero)
        let r = ext.topCentredRect(size: CGSize(width: 180, height: 30))
        #expect(r.midX == -960)
        #expect(r.maxY == 1080)
    }

    @Test("Without a notch the collapsed state falls back to the virtual pill, never to zero size")
    func virtualNotch() {
        let ext = NotchGeometry(screenFrame: .init(x: 0, y: 0, width: 1920, height: 1080), notchSize: .zero)
        #expect(!ext.hasNotch)
        #expect(ext.collapsedSize(virtual: CGSize(width: 180, height: 30)) == CGSize(width: 180, height: 30))
        #expect(mbp.collapsedSize(virtual: CGSize(width: 180, height: 30)) == CGSize(width: 185, height: 32))
    }
}

// MARK: - Hold-to-talk

@Suite("DictationKeyLogic")
struct DictationKeyLogicTests {
    @Test("Key-down starts capture at once — waiting for the hold threshold would clip the first word")
    func beginsImmediately() {
        var k = DictationKeyLogic()
        #expect(k.keyDown(at: 10.0) == .start)
    }

    @Test("Releasing after the threshold types what was said")
    func holdFinishes() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 10.0)
        #expect(k.keyUp(at: 11.2) == .finish)
        #expect(!k.isActive)
    }

    @Test("A single quick fn tap (input source, emoji) is dropped once the double-tap window passes")
    func singleTapIsDropped() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 10.0)
        #expect(k.keyUp(at: 10.1) == .none)
        #expect(k.tick(at: 10.3) == .none)  // still inside the window: a second tap may come
        #expect(k.tick(at: 10.6) == .cancel)
        #expect(!k.isActive)
    }

    @Test("With hands-free off a short tap cancels at once, as before the feature")
    func tapCancelsWhenHandsFreeOff() {
        var k = DictationKeyLogic()
        k.handsFree = false
        _ = k.keyDown(at: 10.0)
        #expect(k.keyUp(at: 10.1) == .cancel)
    }

    @Test("Two quick taps lock listening on; the next fn press types the dictation")
    func doubleTapLocks() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 10.0)
        _ = k.keyUp(at: 10.1)
        #expect(k.keyDown(at: 10.3) == .lock)
        #expect(k.isLocked)
        #expect(k.keyUp(at: 10.35) == .none)  // releasing the second tap must not end hands-free
        #expect(k.otherKey() == .none)  // typing while hands-free is allowed
        #expect(k.keyDown(at: 40.0) == .finish)
        #expect(!k.isActive)
    }

    @Test("A second press after the window ran out starts a fresh dictation instead of locking")
    func lateSecondPressRestarts() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 10.0)
        _ = k.keyUp(at: 10.1)
        #expect(k.keyDown(at: 11.0) == .restart)
        #expect(k.keyUp(at: 12.0) == .finish)
    }

    @Test("Esc cancels a hold and hands-free alike; with nothing running it does nothing")
    func escapeCancels() {
        var k = DictationKeyLogic()
        #expect(k.escape() == .none)
        _ = k.keyDown(at: 1)
        #expect(k.escape() == .cancel)
        _ = k.keyDown(at: 5); _ = k.keyUp(at: 5.1); _ = k.keyDown(at: 5.2)
        #expect(k.escape() == .cancel)
        #expect(!k.isActive)
    }

    @Test("Another key while fn is held is a shortcut (fn+F, fn+arrow), not dictation")
    func otherKeyCancelsHold() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 1)
        #expect(k.otherKey() == .cancel)
        #expect(k.keyUp(at: 2) == .none)  // the release after the shortcut types nothing
    }

    @Test("Repeated fn-down edges (other modifiers while fn is held) must not restart the recording")
    func ignoresRepeats() {
        var k = DictationKeyLogic()
        _ = k.keyDown(at: 1)
        #expect(k.keyDown(at: 1.5) == .none)
        #expect(k.keyUp(at: 2) == .finish)
        #expect(k.keyUp(at: 2.1) == .none)
    }

    @Test("A forgotten hands-free dictation or a lost fn release ends on its own and keeps what was said")
    func dictationTimesOut() {
        var k = DictationKeyLogic()
        #expect(k.timeOut() == .none)
        _ = k.keyDown(at: 1); _ = k.keyUp(at: 1.1); _ = k.keyDown(at: 1.2)
        #expect(k.timeOut() == .finish)
        _ = k.keyDown(at: 5)  // held, release never seen (secure input, sleep)
        #expect(k.timeOut() == .finish)
        #expect(k.keyUp(at: 900) == .none)  // the late release types nothing twice
    }
}

// MARK: - Light clean-up

@Suite("TextCleaner")
struct TextCleanerTests {
    @Test("Hesitation sounds are removed in both languages")
    func removesFillers() {
        #expect(TextCleaner.clean("ээ напомни мне ммм завтра") == "Напомни мне завтра")
        #expect(TextCleaner.clean("um send it uh tomorrow") == "Send it tomorrow")
    }

    @Test("Drawn-out vowels are hesitation (real owner dictation: 'Здорово, здорово. Оооо.')")
    func removesDrawnOutVowels() {
        #expect(TextCleaner.clean("Здорово, здорово. Оооо.") == "Здорово, здорово.")
        #expect(TextCleaner.clean("ааа давай завтра") == "Давай завтра")
        #expect(TextCleaner.clean("ooh okay") == "Okay")
    }

    @Test("A single 'о' / 'а' is a real Russian word and stays ('о чём', 'а ты')")
    func keepsSingleVowelWords() {
        #expect(TextCleaner.clean("о чём ты") == "О чём ты")
        #expect(TextCleaner.clean("а ты") == "А ты")
    }

    @Test("Meaningful Russian words that look like fillers are kept (ну, типа, а)")
    func keepsMeaningfulWords() {
        #expect(TextCleaner.clean("ну давай типа завтра") == "Ну давай типа завтра")
        #expect(TextCleaner.clean("а потом позвони") == "А потом позвони")
    }

    @Test("Filler words inside real words are untouched (summer, эмоция, hummus)")
    func noPartialMatches() {
        #expect(TextCleaner.clean("summer эмоция hummus") == "Summer эмоция hummus")
    }

    @Test("Spacing before punctuation and leading punctuation left by removed fillers are fixed")
    func tidiesPunctuation() {
        #expect(TextCleaner.clean("ээ, привет , как дела ?") == "Привет, как дела?")
    }

    @Test("Empty or filler-only speech yields empty text, so nothing is pasted")
    func emptyResult() {
        #expect(TextCleaner.clean("эээ мм") == "")
        #expect(TextCleaner.clean("   ") == "")
    }
}

// MARK: - Notch sizes

@MainActor
@Suite("NotchModel")
struct NotchModelTests {
    @Test("Idle on a notched Mac: only Aethera's mark, in an ear right of the camera (the notch used to hide the app entirely)")
    func idleIsNotchSized() {
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        #expect(m.visibleSize == CGSize(width: 185 + Tokens.Size.markWing, height: 32))  // no taller than the notch
        #expect(m.shapeOffsetX == Tokens.Size.markWing / 2)  // grows right only: left edge stays on the notch
        #expect(!m.isExpanded)
        m.hasNotch = false  // external display: the floating pill holds the mark, centred
        m.collapsedSize = Tokens.Size.virtualNotch
        #expect(m.visibleSize == Tokens.Size.virtualNotch)
        #expect(m.shapeOffsetX == 0)
    }

    @Test("Waveform keeps a fixed number of bars and clamps levels to 0...1")
    func levelsWindow() {
        let m = NotchModel()
        m.push(level: 5)
        m.push(level: -1)
        #expect(m.levels.count == Tokens.Size.waveformBars)
        #expect(m.levels.suffix(2) == [1, 0])
    }
}

// MARK: - Audio level

@Suite("AudioRecorder.rms")
struct RMSTests {
    @Test("Silence is zero and full-scale input is 1 — the waveform never draws outside its frame")
    func bounds() {
        #expect(AudioRecorder.rms([]) == 0)
        #expect(AudioRecorder.rms(Array(repeating: 0, count: 100)) == 0)
        #expect(AudioRecorder.rms(Array(repeating: 1, count: 100)) == 1)
        #expect(AudioRecorder.level(fromRMS: 0) == 0)
        #expect(AudioRecorder.level(fromRMS: 1) == 1)
    }

    @Test("Normal speech (RMS 0.01–0.05) draws clearly visible bars, not a flat line")
    func speechIsVisible() {
        let quiet = AudioRecorder.level(fromRMS: 0.01)
        let normal = AudioRecorder.level(fromRMS: 0.05)
        #expect(quiet > 0.25)
        #expect(normal > 0.55 && normal < 0.95)
        #expect(AudioRecorder.level(fromRMS: 0.001) == 0)  // room noise stays flat
    }
}

// MARK: - Event log

@Suite("EventLog")
struct EventLogTests {
    @Test("Every dictation is stored with its timings and read back newest first — the data the owner analyses")
    func roundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try EventLog(url: url)
        let a = EventLog.Entry(kind: "dictation", app: "com.apple.Notes", transcript: "ээ привет", output: "Привет",
                               audioMs: 1200, sttMs: 90, insertMs: 180, totalMs: 300, confidence: 0.9,
                               audioFile: "1.m4a", error: nil)
        var b = a
        b.transcript = "second"; b.app = nil; b.error = "secure_input"
        try await log.append(a)
        try await log.append(b)
        let rows = try await log.recent(limit: 10)
        #expect(rows.count == 2)
        #expect(rows[0] == b)
        #expect(rows[1] == a)
    }
}

@Suite("Barge-in loudness probe")
struct BargeInProbeTests {
    @Test("A person keeps talking when Aethera ducks; echo falls with Aethera's volume (javis-os duck-probe)")
    func decision() {
        // Owner's real level ~0.006 RMS before the duck.
        #expect(BargeInProbe.isPerson(before: 0.006, during: [0.005, 0.004, 0.006, 0.002]))
        // Echo: ducking to 12 % drops it ~18 dB.
        #expect(!BargeInProbe.isPerson(before: 0.006, during: [0.0008, 0.0007, 0.0009, 0.0006]))
        // One loud blip is not a person.
        #expect(!BargeInProbe.isPerson(before: 0.006, during: [0.005, 0.0004, 0.0003, 0.0002]))
        // Room-noise-level "speech" never counts, whatever the ratio.
        #expect(!BargeInProbe.isPerson(before: 0.0004, during: [0.0004, 0.0004, 0.0004, 0.0004]))
    }

    @Test("Level history averages ~20 ms chunks into 100 ms slices")
    func bins() {
        let h = LevelHistory()
        for i in 0..<20 { h.add(i < 10 ? 0.001 : 0.009, at: 100 + Double(i) * 0.02) }
        let b = h.bins(last: 0.4, now: 100.4)
        #expect(b.count == 4)
        #expect(b.first! < 0.002 && b.last! > 0.008)
        #expect(abs(h.mean(last: 0.2, now: 100.4) - 0.009) < 0.0001)
    }
}

@Suite("Speech endpointer")
struct SpeechEndpointerTests {
    @Test("Keeps hearing utterance after utterance without a reset — a session must hear the command after 'Yes, sir?'")
    func continuous() throws {
        let clip = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bench/audio/en_cmd.wav")
        guard FileManager.default.fileExists(atPath: ModelPaths.vad.path),
              let speech = AudioSelfTest.load(clip),
              let vad = SpeechEndpointer(model: ModelPaths.vad) else { return }  // models not installed here
        final class Events: @unchecked Sendable {
            let lock = NSLock()
            var list: [SpeechEndpointer.Event] = []
            func add(_ e: SpeechEndpointer.Event) { lock.lock(); list.append(e); lock.unlock() }
        }
        let events = Events()
        vad.onEvent = { e, _ in events.add(e) }
        vad.reset()
        let silence = [Float](repeating: 0, count: 16_000)
        for part in [speech, silence, speech, silence] {
            stride(from: 0, to: part.count, by: 512).forEach { vad.feed(Array(part[$0..<min($0 + 512, part.count)])) }
        }
        vad.sync()
        #expect(events.list == [.speechStarted, .speechEnded, .speechStarted, .speechEnded])
    }
}

@Suite("Memory M1")
struct MemoryTests {
    private func store() throws -> (MemoryStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mem-\(UUID().uuidString).sqlite")
        return (try MemoryStore(url: url), url)
    }

    @Test("Saved memories are found again by any word, also Russian word forms (trigram)")
    func saveAndFind() async throws {
        let (m, url) = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        try await m.save("My sister's name is Lola")
        try await m.save("Мама любит розы")
        #expect(await m.search("what is my sister called").first?.text == "My sister's name is Lola")
        #expect(await m.search("что любит мама").first?.text == "Мама любит розы")
        #expect(await m.search("weather").isEmpty)
    }

    @Test("Forget deletes the memory and past rounds about it")
    func forget() async throws {
        let (m, url) = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        let id = try await m.save("The car is parked on level 3")
        await m.addRound(user: "where did I park the car", reply: "Level 3.")
        #expect(await m.delete(ids: [id]) == 1)
        let rounds = await m.searchRounds("car")
        #expect(await m.deleteRounds(ids: rounds.map(\.id)) == rounds.count)
        let memoriesLeft = await m.search("car"), roundsLeft = await m.searchRounds("car")
        #expect(memoriesLeft.isEmpty && roundsLeft.isEmpty)
    }

    @Test("Passwords, codes and card numbers are never stored")
    func secrets() {
        #expect(MemoryStore.looksSecret("my password is hunter2"))
        #expect(MemoryStore.looksSecret("код из смс 482913"))
        #expect(MemoryStore.looksSecret("card 4111 1111 1111 1111"))
        #expect(!MemoryStore.looksSecret("my sister's birthday is on 12 May"))
    }

    @Test("Memory commands route by rule and keep the user's capitals")
    func rules() {
        #expect(RuleRouter.route("Remember that my sister's name is Lola")?.args == ["my sister's name is Lola"])
        #expect(RuleRouter.route("Запомни: машина на третьем этаже")?.tool == .memorySave)
        #expect(RuleRouter.route("Forget about the car")?.args == ["the car"])
        #expect(RuleRouter.route("What do you know about me?")?.tool == .memoryRecall)
        #expect(RuleRouter.route("Off the record")?.tool == .offRecord)
    }
}


@Suite("Memory M2")
struct MemoryM2Tests {
    private func round(_ id: Int64, _ user: String, _ reply: String = "OK.") -> MemoryStore.Round {
        MemoryStore.Round(id: id, date: .now, user: user, reply: reply)
    }

    @Test("A fact is kept only when its quote is really in the user's words — never Aethera's own reply")
    func evidence() {
        let rounds = [round(1, "Remind me, my daughter Malika starts school on Monday!", "Your son starts school soon.")]
        let real = Consolidation.Fact(text: "The user's daughter Malika starts school on Monday",
                                      quote: "my daughter Malika starts school")
        #expect(Consolidation.verify(real, in: rounds)?.id == 1)
        // Invented by the model from Aethera's reply: no evidence in what the user said.
        let invented = Consolidation.Fact(text: "The user has a son", quote: "Your son starts school")
        #expect(Consolidation.verify(invented, in: rounds) == nil)
        // A one-word quote proves nothing.
        #expect(Consolidation.verify(.init(text: "x", quote: "Malika"), in: rounds) == nil)
        // Secrets never become facts, even with evidence.
        let secret = [round(2, "my password is hunter2 for the bank")]
        #expect(Consolidation.verify(.init(text: "Password is hunter2", quote: "my password is hunter2"), in: secret) == nil)
    }

    @Test("Model output is parsed line by line; NONE and broken lines give nothing")
    func parse() {
        let raw = "FACT: Likes jazz | QUOTE: \"I really like jazz\"\nNONE\nFACT: no quote here\n"
        #expect(Consolidation.parseFacts(raw) == [.init(text: "Likes jazz", quote: "I really like jazz")])
        #expect(Consolidation.parseFacts("NONE").isEmpty)
    }

    @Test("Chunks stay inside the model's context budget")
    func chunking() {
        let lines = (0..<50).map { "USER: line \($0) " + String(repeating: "я", count: 120) }
        let chunks = Consolidation.chunks(lines)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= Consolidation.chunkCharacters })
        #expect(chunks.joined(separator: "\n") == lines.joined(separator: "\n"))  // nothing lost
    }

    @Test("Only finished days and weeks are consolidated (today and this week are still going)")
    func periods() {
        let cal = Consolidation.calendar()
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 3))!  // a Friday
        #expect(Consolidation.pastDays(before: now, days: 2).map(Consolidation.dayKey) == ["2026-11-12", "2026-11-11"])
        #expect(Consolidation.pastWeeks(before: now, weeks: 1).map(Consolidation.dayKey) == ["2026-11-02"])
    }

    @Test("Summaries: one per period, searchable, and removed by forget")
    func summaries() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m2-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let m = try MemoryStore(url: url)
        await m.saveSummary(.init(kind: "day", period: "2026-11-12", text: "Planned the dentist visit."))
        await m.saveSummary(.init(kind: "day", period: "2026-11-12", text: "Planned the dentist visit on Friday."))
        #expect(await m.summary(kind: "day", period: "2026-11-12")?.text == "Planned the dentist visit on Friday.")
        #expect(await m.searchSummaries("when is the dentist").count == 1)
        #expect(await m.deleteSummaries(mentioning: "dentist") == 1)
        #expect(await m.searchSummaries("dentist").isEmpty)
    }

    @Test("Rounds are read back per day, so a day summary sees only that day")
    func roundsByDay() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m2r-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let m = try MemoryStore(url: url)
        let day = Consolidation.calendar().startOfDay(for: .now)
        await m.addRound(user: "yesterday", reply: "a", at: day.addingTimeInterval(-60))
        await m.addRound(user: "today", reply: "b", at: day.addingTimeInterval(60))
        #expect(await m.rounds(from: day, to: day.addingTimeInterval(86_400)).map(\.user) == ["today"])
    }

    @Test("Forget also purges the raw event log and names the audio to delete; other events stay")
    func purgeLog() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("m2e-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try EventLog(url: url)
        func entry(_ t: String, audio: String?) -> EventLog.Entry {
            EventLog.Entry(kind: "jarvis", app: nil, transcript: t, output: "", audioMs: 0, sttMs: 0, insertMs: 0,
                           totalMs: 0, confidence: 1, audioFile: audio, error: nil, reply: "noted")
        }
        try await log.append(entry("The car is on Level 3", audio: "1.m4a"))
        try await log.append(entry("open youtube", audio: "2.m4a"))
        #expect(await log.purge(containing: ["the car"]) == ["1.m4a"])
        #expect(try await log.recent().map(\.transcript) == ["open youtube"])
        #expect(await log.purge(containing: ["ab"]).isEmpty)  // too short to mean anything: nothing is purged
        #expect(try await log.recent().count == 1)
    }

    @Test("Audio deletion never leaves the archive folder")
    func audioPaths() {
        #expect(AudioArchive.delete(["../memory.sqlite", "/etc/hosts", "..", ""]) == 0)
    }
}

@Suite("Vocabulary")
struct VocabularyTests {
    @Test("Words the speech model mishears are fixed as whole words only, any case, longest entry first")
    func replace() {
        let table = ["aetera": "Aethera", "джарвис": "Aethera", "code": "код", "vs code": "VS Code"]
        #expect(Vocabulary.apply("open aetera settings", table: table) == "open Aethera settings")
        #expect(Vocabulary.apply("Джарвис, привет", table: table) == "Aethera, привет")
        #expect(Vocabulary.apply("aeterane stays", table: table) == "aeterane stays")  // not inside another word
        #expect(Vocabulary.apply("open vs code now", table: table) == "open VS Code now")
    }

    @Test("A missing or broken file means no replacements, never a crash or lost text")
    func badFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vocab-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(Vocabulary.table(at: url).isEmpty)
        try Data("not json".utf8).write(to: url)
        #expect(Vocabulary.table(at: url).isEmpty)
        try Data(#"{"aetera":"Aethera"}"#.utf8).write(to: url)
        // Same-second rewrite may keep the old mtime; read via a fresh path to check parsing.
        let url2 = url.deletingLastPathComponent().appendingPathComponent("vocab2-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url2) }
        try Data(#"{"aetera":"Aethera"}"#.utf8).write(to: url2)
        #expect(Vocabulary.table(at: url2) == ["aetera": "Aethera"])
    }
}

// MARK: - The Mac's own audio (videos saying "Aethera")

@Suite("Computer audio filter")
struct ComputerAudioTests {
    @Test("System audio arrives at 48 kHz; speech recognition needs 16 kHz — a third of the samples, level unchanged")
    func downsampleRate() {
        let x = [Float](repeating: 0.25, count: 4_800)
        let y = SystemAudioTap.downsample(x, from: 48_000, to: 16_000)
        #expect(y.count == 1_600)
        #expect(y.allSatisfy { abs($0 - 0.25) < 1e-6 })
    }

    @Test("Speech frequencies survive the box filter, or the video's words could not be recognised")
    func speechSurvives() {
        let x = (0..<48_000).map { Float(sin(2 * Double.pi * 1_000 * Double($0) / 48_000)) }
        let y = SystemAudioTap.downsample(x, from: 48_000, to: 16_000)
        func rms(_ v: [Float]) -> Float { (v.map { $0 * $0 }.reduce(0, +) / Float(v.count)).squareRoot() }
        #expect(rms(y) / rms(x) > 0.9)
    }

    @Test("Already 16 kHz (or lower) passes through untouched")
    func noUpsampling() {
        let x: [Float] = [0.1, 0.2, 0.3]
        #expect(SystemAudioTap.downsample(x, from: 16_000, to: 16_000) == x)
    }

    @Test("A sentence from a video, heard by the mic with small errors, matches the video's own words")
    func videoSpeechIsDropped() {
        #expect(Conversation.isEcho(heard: "and then we open the settings page",
                                    spoken: "And then we open the settings page, right here."))
    }

    @Test("The user's own command over a playing video is not the video's words — it must still run")
    func userOverVideoRuns() {
        #expect(!Conversation.isEcho(heard: "open youtube and search lo-fi beats",
                                     spoken: "Welcome back to the channel, today we are building a desk."))
    }

    @Test("A video saying the wake word is recognised in the system audio transcript")
    func videoWake() {
        #expect(WakePhrase.containsWake("Hey Ethera, what's the weather like today?"))
        #expect(!WakePhrase.containsWake("Welcome back to the channel"))
    }
}

// MARK: - Notch cards, home view, live activity

@Suite("Notch cards")
struct NotchCardTests {
    @Test("A list in the facts becomes rows on the card — tabs, files, mail are read at a glance, not only heard")
    func listRows() {
        let card = NotchCard.result(for: .browserTabs, spoken: "Three tabs are open.",
                                    facts: "3 tabs open in Google Chrome: Inbox; YouTube; Aethera docs.")
        #expect(card.items == ["Inbox", "YouTube", "Aethera docs"])
        #expect(card.kind == .result)
        #expect(card.symbol == "safari.fill")
    }

    @Test("A plain fact has no rows; a failed action is marked as a problem")
    func plainAndProblem() {
        #expect(NotchCard.items(fromFacts: "Battery at 84%, charging.").isEmpty)
        #expect(NotchCard.result(for: .uiClick, spoken: "x", facts: "Couldn't find Save in Finder.").kind == .problem)
        #expect(NotchCard.result(for: .mailReadLatest, spoken: "x", facts: "Mail needs permission first.").kind == .problem)
    }

    @Test("Questions get buttons room; a long list never grows the notch past its maximum")
    func heights() {
        let q = NotchCard.confirm("trash.fill", "Move 3 items to the Trash?", items: ["a", "b", "c"])
        let r = NotchCard.result(for: .systemInfo, spoken: "Battery at 84%.", facts: "Battery at 84%.")
        #expect(q.height > r.height)
        let huge = NotchCard(kind: .confirm, symbol: "x", title: "t", detail: "d", items: Array(repeating: "row", count: 40))
        #expect(huge.height <= Tokens.Size.cardMaxHeight)
        #expect(NotchCard.confirm("x", "t", items: Array(repeating: "row", count: 9)).items.count == 4)
    }

    @Test("Words with no text field to go to wait on a card the pointer can click, with room for the Copy button")
    @MainActor
    func copyCard() {
        let card = NotchCard.copy("Send the contract to Lola by Friday and ask her to sign the second page as well.")
        let plain = NotchCard(kind: .result, symbol: "x", title: card.title, detail: "short")
        #expect(card.detailLines == 2)  // the words themselves are read, not one cut line
        #expect(card.height > plain.height)
        let model = NotchModel()
        var copied: String?
        var confirmed: Bool?
        model.onCopy = { copied = $0 }
        model.onConfirm = { confirmed = $0 }
        model.state = .result("x")
        model.card = card
        #expect(model.isInteractive)  // otherwise the click goes through to the app below
        model.answerCard(true)
        #expect(copied == card.detail)
        #expect(confirmed == nil)  // Copy must never answer a pending Aethera yes/no
        model.state = .listening
        #expect(model.card == nil)  // a new press: the old words don't hang over the listening view
    }

    @Test("After the buttons: yes that worked is a result, a refusal or a failure is shown as such")
    func settled() {
        #expect(NotchCard.settled(yes: true, facts: "Sent the email to l@x.uz.", spoken: "Sent.").kind == .result)
        #expect(NotchCard.settled(yes: false, facts: "Cancelled — nothing was done.", spoken: "Cancelled.").kind == .problem)
        #expect(NotchCard.settled(yes: true, facts: "Couldn't press Delete.", spoken: "No.").kind == .problem)
    }
}

@MainActor
@Suite("Notch sizes and clicks")
struct NotchSizeClickTests {
    @Test("Idle notch is the hardware notch plus the mark's ear; a running timer widens it into a live activity; hover opens home")
    func idleSizes() {
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        #expect(m.visibleSize == CGSize(width: 185 + Tokens.Size.markWing, height: 32))
        #expect(!m.isInteractive)  // clicks pass through to the menu bar
        m.timerEnds = [Date.now.addingTimeInterval(60)]
        #expect(m.visibleSize.width == 185 + Tokens.Size.liveEar)
        #expect(m.shapeOffsetX == Tokens.Size.liveEar / 2)  // all of it right of the camera, the menus stay free
        m.home = true
        #expect(m.visibleSize == Tokens.Size.home)
        #expect(m.isInteractive)
    }

    @Test("Any activity closes the home view, so dictation never opens on top of widgets")
    func activityClosesHome() {
        let m = NotchModel()
        m.home = true
        m.state = .listening
        #expect(!m.home)
    }

    @Test("Only a question card takes clicks while listening; a result card lets them through")
    func cardClicks() {
        let m = NotchModel()
        m.state = .listening
        m.card = .confirm("trash.fill", "Move it?")
        #expect(m.isInteractive)
        #expect(m.visibleSize.width == Tokens.Size.cardWidth)
        m.card = .result(for: .systemInfo, spoken: "84%", facts: "Battery at 84%.")
        #expect(!m.isInteractive)
    }

    @Test("The pointer pushed against the top edge above the notch counts as on it; beside it does not")
    func hover() {
        let shape = CGRect(x: 663, y: 950, width: 185, height: 32)
        #expect(NotchGeometry.hovers(CGPoint(x: 700, y: 981), shape: shape))
        #expect(NotchGeometry.hovers(CGPoint(x: 700, y: 960), shape: shape))
        #expect(!NotchGeometry.hovers(CGPoint(x: 400, y: 981), shape: shape))
        #expect(!NotchGeometry.hovers(CGPoint(x: 700, y: 800), shape: shape))
    }
}

@MainActor
@Suite("Timers on the notch")
struct TimerNotchTests {
    @Test("Starting and cancelling a timer updates the live activity; the cancelled one never fires")
    func startCancel() async {
        let t = TimerCenter()
        var ends: [Date] = []
        var fired = false
        t.onChange = { ends = $0 }
        t.onFire = { _ in fired = true }
        t.start(seconds: 0.3, language: .english)
        #expect(ends.count == 1)
        t.cancel(end: ends[0])
        #expect(ends.isEmpty)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(!fired)
    }

    @Test("A finished timer leaves the notch and announces itself")
    func finishes() async {
        let t = TimerCenter()
        var ends: [Date] = []
        var fired = false
        t.onChange = { ends = $0 }
        t.onFire = { _ in fired = true }
        t.start(seconds: 0.1, language: .english)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(fired)
        #expect(ends.isEmpty)
    }
}

@Suite("Notch card text room")
struct NotchCardRoomTests {
    @Test("A long answer gets room for four lines; a short one doesn't leave an empty black band")
    func answerRoom() {
        let long = NotchCard(kind: .answer, symbol: "x", title: String(repeating: "word ", count: 50))
        let short = NotchCard(kind: .answer, symbol: "x", title: "Yes, sir.")
        #expect(long.titleLines == 4)
        #expect(short.titleLines == 1)
        #expect(long.height - short.height == 3 * Tokens.Size.rowHeight)
    }
}

@Suite("Rolling summary storage")
struct RollingSummaryStoreTests {
    @Test("The rolling summary is rewritten, never piled up, and remembers which exchange it covers")
    func replaceKeepsOne() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try MemoryStore(url: url)
        await store.replaceSummary(.init(kind: "rolling", period: "3", text: "Talked about invoices."))
        await store.replaceSummary(.init(kind: "rolling", period: "7", text: "Invoices, then suppliers."))
        let latest = await store.latestSummary(kind: "rolling")
        #expect(latest?.period == "7")
        #expect(latest?.text == "Invoices, then suppliers.")
        #expect(await store.summary(kind: "rolling", period: "3") == nil)
    }
}

@Suite("Notch player, peeks, shelf, meetings")
struct NotchFeatureTests {
    @Test("Spotify's own notification gives the track — duration in ms, position in s")
    func spotifyNotification() {
        let t = NowPlaying.parse(["Name": "Midnight City", "Artist": "M83", "Player State": "Playing",
                                  "Duration": 243_000.0, "Playback Position": 81.5, "Track ID": "spotify:track:1"],
                                 app: "Spotify")
        #expect(t?.title == "Midnight City" && t?.playing == true)
        #expect(t?.duration == 243 && t?.position == 81.5)
        #expect(NowPlaying.parse(["Name": "x", "Player State": "Stopped"], app: "Spotify") == nil)
    }

    @Test("Apple Music's notification has 'Total Time' in ms and no position")
    func musicNotification() {
        let t = NowPlaying.parse(["Name": "Song", "Artist": "A", "Player State": "Paused", "Total Time": 180_000.0],
                                 app: "Music")
        #expect(t?.duration == 180 && t?.playing == false && t?.position == 0)
    }

    @Test("The progress bar moves on its own while playing and stops when paused, never past the end")
    func position() {
        let at = Date(timeIntervalSince1970: 1000)
        var t = NotchModel.Track(title: "t", artist: "a", app: "Spotify", playing: true, duration: 100, position: 10,
                                 positionAt: at, id: "1")
        #expect(t.position(at: at.addingTimeInterval(5)) == 15)
        #expect(t.position(at: at.addingTimeInterval(500)) == 100)
        t.playing = false
        #expect(t.position(at: at.addingTimeInterval(5)) == 10)
        #expect(NotchProgress.clock(81) == "1:21")
    }

    @Test("Meeting links are found in an event's notes or location; ordinary links are not")
    func meetingLinks() {
        #expect(NotchHome.meetingLink(in: "Agenda: https://us02web.zoom.us/j/123?pwd=x")?.host == "us02web.zoom.us")
        #expect(NotchHome.meetingLink(in: "Room 4 · https://meet.google.com/abc-defg-hij")?.host == "meet.google.com")
        #expect(NotchHome.meetingLink(in: "See https://example.com/doc") == nil)
    }

    @MainActor @Test("Media playing (music or video) widens the closed notch to the right only, artwork and bars together; a peek adds a line; home wins over both")
    func sizes() {
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        m.track = .init(title: "t", artist: "a", app: "Spotify", playing: true, duration: 100, position: 0,
                        positionAt: .now, id: "1")
        #expect(m.visibleSize.width == 185 + Tokens.Size.liveEarMedia)
        #expect(m.shapeOffsetX == Tokens.Size.liveEarMedia / 2)
        m.hasNotch = false  // no camera to dodge: the floating pill spreads them on both sides as before
        #expect(m.visibleSize.width == 185 + 2 * Tokens.Size.liveWing)
        #expect(m.shapeOffsetX == 0)
        m.hasNotch = true
        #expect(m.isInteractive)
        m.showPeek(.init(symbol: "music.note", text: "Song — Artist"), for: 60)
        #expect(m.visibleSize.height == 32 + Tokens.Size.peekLine)
        m.home = true
        #expect(m.visibleSize == Tokens.Size.home)
    }

    @MainActor @Test("Tests and previews never overwrite the owner's real shelf")
    func shelfNotPersistedInTests() {
        ShelfStore.persists = false
        defer { ShelfStore.persists = true }
        let before = try? Data(contentsOf: ShelfStore.url)
        let m = NotchModel()
        m.shelf = [URL(fileURLWithPath: "/tmp/never-saved")]
        #expect((try? Data(contentsOf: ShelfStore.url)) == before)
    }
}

@Suite("Now Playing for every app (media adapter)")
struct MediaAdapterTests {
    @Test("A YouTube video in Chrome becomes the notch's track, times from microseconds")
    func youtubeInChrome() {
        let s: [String: Any] = ["bundleIdentifier": "com.google.Chrome", "playing": true, "title": "OMG Thierry Henry",
                                "durationMicros": 2_186_061_000, "elapsedTimeMicros": 60_000_000,
                                "timestampEpochMicros": 1_794_550_000_000_000]
        let t = MediaAdapter.track(from: s)
        #expect(t?.app == "Chrome" && t?.playing == true)
        #expect(t?.duration == 2186.061 && t?.position == 60)
        #expect(MediaAdapter.track(from: [:]) == nil)  // nothing playing anywhere
    }

    @Test("Diffs update the last full state; null removes a key; a full payload replaces everything")
    func merge() {
        let full = MediaAdapter.merge([:], ["title": "A", "artist": "X", "playing": true], diff: false)
        let paused = MediaAdapter.merge(full, ["playing": false, "artist": NSNull()], diff: true)
        #expect(paused["title"] as? String == "A")
        #expect(paused["playing"] as? Bool == false)
        #expect(paused["artist"] == nil)
        #expect(MediaAdapter.merge(paused, ["title": "B"], diff: false).count == 1)
    }
}

@MainActor
@Suite("Browser inside the island")
struct BrowserIslandTests {
    @Test("An open browser makes the island its size and clickable; dictation still shows its small state")
    func sizes() {
        let m = NotchModel()
        m.home = true
        m.browserOpen = true
        #expect(!m.home)
        #expect(m.visibleSize == Tokens.Size.browserIsland)
        #expect(m.isInteractive && m.isExpanded)
        m.state = .transcribing
        #expect(m.visibleSize == Tokens.Size.listening)
        m.state = .idle
        m.browserOpen = false
        #expect(m.showsMarkOnly)  // back to the closed notch: just Aethera's mark beside the camera
        #expect(m.visibleSize.height == m.collapsedSize.height)
    }

    @Test("The island fits on the panel; the closed live island is exactly as tall as the notch (owner 2026-11-14)")
    func fits() {
        #expect(Tokens.Size.browserIsland.width <= Tokens.Size.panelMax.width)
        #expect(Tokens.Size.browserIsland.height <= Tokens.Size.panelMax.height)
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        m.timerEnds = [Date.now.addingTimeInterval(60)]
        #expect(m.visibleSize.height == 32)
        m.timerEnds = []
        m.track = .init(title: "x", artist: "y", app: "Spotify", playing: true, duration: 1, position: 0,
                        positionAt: .now, id: "t")
        #expect(m.visibleSize == CGSize(width: 185 + Tokens.Size.liveEarMedia, height: 32))  // media: one ear, right
    }

    @Test("'Next slide' presses the right arrow instead of reading the screen (owner 13:37)")
    func slides() {
        #expect(RuleRouter.route("Next slide.") == Intent(tool: .uiKey, args: ["right"]))
        #expect(RuleRouter.route("Предыдущий слайд") == Intent(tool: .uiKey, args: ["left"]))
    }
}

/// Media in the closed notch is video too (owner 2026-11-14: "not only music — video too — that's why I say media"):
/// a YouTube thumbnail stays wide instead of being cropped to a square like album art.
@Suite("Media artwork")
struct MediaArtworkTests {
    @Test("16:9 thumbnails are wide, album covers are square")
    func shapes() {
        #expect(SmallArtwork.isWide(CGSize(width: 1280, height: 720)))
        #expect(!SmallArtwork.isWide(CGSize(width: 600, height: 600)))
        #expect(!SmallArtwork.isWide(.zero))
    }

    @Test("A wide thumbnail and the bars fit in the media ear")
    func fits() {
        let content = Tokens.Size.artworkWide.width + Tokens.Space.s + 4 * 3 + 3 * 2  // artwork, gap, MusicBars
        #expect(content < Tokens.Size.liveEarMedia)
    }
}

@Suite("Dictation statistics")
struct DictationStatsTests {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tashkent")!
        return c
    }()
    private func day(_ d: Int, _ h: Int = 10) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
    }

    @Test("Speed counts only dictations whose words were kept — audio-only rows would drag it to zero")
    func speed() {
        let rows = [DictationStats.Row(date: day(17), words: 60, audioMs: 30_000, app: "com.apple.Notes"),
                    DictationStats.Row(date: day(17), words: 0, audioMs: 600_000, app: "com.apple.Notes")]
        let s = DictationStats.compute(rows, now: day(17, 12), calendar: cal)
        #expect(s.wordsPerMinute == 120)
        #expect(s.words == 60 && s.wordsToday == 60)
        #expect(s.minutesSaved == 1)  // 60 words typed at 40 wpm = 1.5 min, minus 0.5 min spoken
    }

    @Test("The streak survives a morning with no dictation yet, and breaks on a missed day")
    func streak() {
        let rows = [16, 15, 14, 12].map { DictationStats.Row(date: day($0), words: 1, audioMs: 1000, app: nil) }
        #expect(DictationStats.compute(rows, now: day(17, 8), calendar: cal).streakDays == 3)
        #expect(DictationStats.compute(rows, now: day(18, 8), calendar: cal).streakDays == 0)
    }

    @Test("Most-used apps first; time saved is never negative when speaking was slower than typing")
    func appsAndFloor() {
        let rows = [DictationStats.Row(date: day(17), words: 1, audioMs: 120_000, app: "b"),
                    DictationStats.Row(date: day(17), words: 1, audioMs: 1000, app: "a"),
                    DictationStats.Row(date: day(17), words: 1, audioMs: 1000, app: "a")]
        let s = DictationStats.compute(rows, now: day(17), calendar: cal)
        #expect(s.topApps.map(\.app) == ["a", "b"])
        #expect(s.minutesSaved == 0)
    }

    @Test("Search ignores case and accents, so «ёлка» finds «елка» and o‘ finds o'")
    func search() {
        let d = EventLog.Dictation(id: 1, date: .now, text: "Ёлка и oʻzbek", app: nil)
        #expect(DictationStats.matches(d, query: "ЕЛКА", appName: nil))
        #expect(DictationStats.matches(d, query: "o'zbek", appName: nil))
        #expect(DictationStats.matches(d, query: "notes", appName: "Notes"))
        #expect(!DictationStats.matches(d, query: "mail", appName: "Notes"))
    }
}

@Suite("Snippets and per-app levels")
struct SnippetTests {
    private let sig = Snippet(trigger: "my signature", text: "Best regards,\nGiyos")

    @Test("A trigger becomes a mark first, so the clean-up never rewrites the snippet's own text")
    func marks() {
        let set = Snippets.prepare("thanks for the call. My signature.", snippets: [sig])
        #expect(set.text == "thanks for the call. ⟦1⟧")
        #expect(Snippets.finish(set.text, marks: set.marks) == "thanks for the call. Best regards,\nGiyos")
    }

    @Test("Triggers match whole words only, any case and separator — «signatures» or «mysignature» don't fire")
    func wholeWords() {
        #expect(Snippets.prepare("My-Signature", snippets: [sig]).marks.count == 1)
        #expect(Snippets.prepare("my signatures", snippets: [sig]).marks.isEmpty)
        #expect(Snippets.prepare("mysignature", snippets: [sig]).marks.isEmpty)
    }

    @Test("A rewrite that dropped a mark is not used — the snippet would vanish from what is typed")
    func lostMark() {
        let set = Snippets.prepare("send it, my signature", snippets: [sig])
        #expect(!Snippets.keepsMarks("Send it.", set.marks))
        #expect(Snippets.keepsMarks("Send it, ⟦1⟧", set.marks))
    }

    @Test("Mail is polished and terminals typed as said out of the box; other apps follow the default level")
    @MainActor
    func appLevels() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "aethera-tests-\(UUID().uuidString)")!)
        settings.dictationPolish = .light
        #expect(settings.polish(for: "com.apple.mail") == .polished)
        #expect(settings.polish(for: "com.apple.Terminal") == .raw)
        #expect(settings.polish(for: "com.apple.Notes") == .light)
        #expect(settings.polish(for: nil) == .light)
    }
}

@Suite("Notch peek queue")
struct PeekQueueTests {
    private func peek(_ text: String, urgency: Int = 0, music: Bool = false) -> NotchModel.Peek {
        NotchModel.Peek(symbol: "x", text: text, music: music, urgency: urgency)
    }

    @Test("News waits its turn instead of wiping out what is on screen, first in first out")
    func fifo() {
        var q = PeekQueue()
        let a = peek("charging"), b = peek("remembered"), c = peek("other")
        let shownA = q.add(a), shownB = q.add(b), shownC = q.add(c)
        #expect(shownA && !shownB && !shownC)
        #expect(q.extra == 2)  // the "+2" beside the peek
        _ = q.finish(a.serial)
        #expect(q.current?.text == "remembered")
        _ = q.finish(b.serial)
        #expect(q.current?.text == "other")
        let ended = q.finish(c.serial)
        #expect(ended && q.current == nil)
    }

    @Test("Something more urgent shows at once; the interrupted peek comes back right after it")
    func urgent() {
        var q = PeekQueue()
        let song = peek("song", music: true), briefing = peek("Good morning", urgency: 2)
        _ = q.add(song)
        let interrupted = q.add(briefing)
        #expect(interrupted && q.current?.text == "Good morning")
        _ = q.finish(briefing.serial)
        #expect(q.current?.text == "song")
    }

    @Test("Skipping tracks shows only the newest song, never a backlog of old ones")
    func songs() {
        var q = PeekQueue()
        _ = q.add(peek("charging", urgency: 1))
        _ = q.add(peek("track 1", music: true))
        _ = q.add(peek("track 2", music: true))
        #expect(q.waiting.map(\.text) == ["track 2"])
        let stale = q.finish(UUID())
        #expect(!stale)  // a stale timer of a peek no longer shown changes nothing
    }
}

@Suite("What's new peek")
struct WhatsNewTests {
    @Test("Shown once after an update, never on a first install (onboarding covers it) or when nothing changed")
    func once() {
        #expect(WhatsNew.shouldShow(latest: "notes from calls", seen: "hands-free dictation"))
        #expect(!WhatsNew.shouldShow(latest: "notes from calls", seen: nil))
        #expect(!WhatsNew.shouldShow(latest: "notes from calls", seen: "notes from calls"))
        #expect(!WhatsNew.shouldShow(latest: nil, seen: "x"))
    }

    @Test("A long commit subject is cut to its first part so it fits the notch")
    func headline() {
        #expect(WhatsNew.headline("dictations page with your stats; the Mac goes quiet") == "Dictations page with your stats")
    }
}

@Suite("Settings search")
struct SettingsSearchTests {
    @Test("A setting is found by the words people use, in any of the owner's languages, without accents")
    func finds() {
        #expect(SettingsSearch.results("mute").map(\.tab) == [.general])
        #expect(SettingsSearch.results("звук").map(\.title) == ["Mute the Mac while you dictate"])
        #expect(SettingsSearch.results("OZBEKCHA").contains { $0.title == "Uzbek replies in" })
        #expect(SettingsSearch.results("battery power").map(\.title) == ["Power mode"])
    }

    @Test("An empty query shows the tabs, not every setting; nonsense finds nothing")
    func emptyAndMiss() {
        #expect(SettingsSearch.results("  ").isEmpty)
        #expect(SettingsSearch.results("zzqx").isEmpty)
    }

    @Test("Things that live in the Aethera window open that page, not a Settings tab with nothing to change")
    func windowEntries() {
        #expect(SettingsSearch.results("snippets").first?.window == .dictations)
        #expect(SettingsSearch.results("call notes").first?.window == .notes)
        #expect(SettingsSearch.results("mute").first?.window == nil)
    }

    @Test("Every tab has at least one searchable setting, so search can reach the whole window")
    func coverage() {
        #expect(Set(SettingsSearch.entries.map(\.tab)) == Set(SettingsTab.allCases))
    }
}

@Suite("Music bars")
struct MusicBarsTests {
    @Test("Bars still move between their two heights at 12 fps — cheaper, not frozen and never out of the ear")
    func heights() {
        let samples = stride(from: 0.0, to: 2.0, by: 1 / MusicBars.fps).map { MusicBars.height(bar: 0, at: $0) }
        #expect(samples.allSatisfy { (5...12).contains($0) })
        #expect((samples.max() ?? 0) - (samples.min() ?? 0) > 5)
    }
}
