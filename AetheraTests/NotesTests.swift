import Foundation
import Testing
@testable import Aethera

/// Notes (plan C3): a call is recorded as two channels — the microphone (the owner) and the Mac's sound (the others) —
/// and put back together as one honest transcript. These tests pin down the parts that decide what the note says.
@Suite("Notes — echo filter")
struct NoteEchoTests {
    /// The Mac's sound: speech bursts of the others (0.1) with quiet gaps (0.001), 20 ms frames.
    private func system(frames: Int = 600) -> [Float] {
        (0..<frames).map { ($0 / 50) % 2 == 0 ? 0.1 + 0.02 * Float($0 % 7) / 7 : 0.001 }
    }

    @Test("Without headphones the others leak into the mic: words that are only that echo are not written as the owner's")
    func echoRemoved() {
        let sys = system()
        // The speakers leak into the mic 3 frames (60 ms) later at a third of the level; the room floor is 0.0005.
        let mic = sys.indices.map { i in i >= 3 ? sys[i - 3] * 0.3 + 0.0005 : 0.0005 }
        // A word inside the first burst of the others (frames 10–30): heard by the mic only as echo.
        let echoWord = TimedWord(text: "budget", start: 0.2, end: 0.6)
        let result = NoteEcho.removing([echoWord], micLevels: mic, sysLevels: sys)
        #expect(result.words.isEmpty && result.removed == 1)
    }

    @Test("The owner talking over the others is kept — his voice is far louder than their echo")
    func ownerKept() {
        let sys = system()
        var mic = sys.indices.map { i in i >= 3 ? sys[i - 3] * 0.3 + 0.0005 : 0.0005 }
        for f in 110...130 { mic[f] = 0.4 }  // he speaks during the others' third burst
        let mine = TimedWord(text: "agreed", start: 2.24, end: 2.56)
        #expect(NoteEcho.removing([mine], micLevels: mic, sysLevels: sys).words == [mine])
    }

    @Test("When the Mac plays nothing (headphones, no call) nothing is removed — there is no echo to explain")
    func quietMacKeepsAll() {
        let words = [TimedWord(text: "hello", start: 0.1, end: 0.4)]
        let mic = [Float](repeating: 0.05, count: 300), sys = [Float](repeating: 0, count: 300)
        #expect(NoteEcho.removing(words, micLevels: mic, sysLevels: sys).removed == 0)
    }

    @Test("Three or more of the others' words in a row, at the same moment, in the mic are echo — two are not enough")
    func echoByWords() {
        let others = ["we", "ship", "on", "friday"].enumerated().map { TimedWord(text: $1, start: Double($0), end: Double($0) + 0.5) }
        let echoed = others.map { TimedWord(text: $0.text, start: $0.start + 0.1, end: $0.end + 0.1) }
        #expect(NoteBuilder.removingEchoWords(echoed, others: others).isEmpty)
        let mine = [TimedWord(text: "we", start: 0.1, end: 0.4), TimedWord(text: "agree", start: 5, end: 5.4)]
        #expect(NoteBuilder.removingEchoWords(mine, others: others) == mine)
    }
}

@Suite("Notes — echo at sentence edges")
struct NoteEchoEdgeTests {
    @Test("A lone echoed word at the edge of their sentence goes; the owner repeating it later stays")
    func edges() {
        let others = [TimedWord(text: "Sure,", start: 5.0, end: 5.3)]
        let echo = TimedWord(text: "sure", start: 5.1, end: 5.4)
        let his = TimedWord(text: "Sure.", start: 7.5, end: 7.8)
        #expect(NoteBuilder.removingEchoEdges([echo, his], others: others) == [his])
    }

    @Test("Lone words are only taken as echo when the speakers really reach the mic — not with headphones")
    func leakGate() {
        let sys: [Float] = (0..<600).map { ($0 / 50) % 2 == 0 ? 0.1 : 0.001 }
        let leaky = sys.indices.map { i in i >= 3 ? sys[i - 3] * 0.3 + 0.0005 : 0.0005 }
        let headphones = sys.indices.map { i in (i / 70) % 2 == 0 ? Float(0.08) : 0.0005 }  // his own voice only
        #expect(NoteEcho.leaks(mic: leaky, sys: sys))
        #expect(!NoteEcho.leaks(mic: headphones, sys: sys))
    }
}

@Suite("Notes — transcript and speakers")
struct NoteBuilderTests {
    private func words(_ text: String, at start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(text: String($1), start: start + Double($0) * 0.3, end: start + Double($0) * 0.3 + 0.25) }
    }

    @Test("Lines from both channels come out in the order they were said, the owner as “Me”")
    func ordering() {
        let built = NoteBuilder.build(mine: words("hi there", at: 0) + words("sounds good", at: 10),
                                      others: words("hello how are you", at: 4), turns: [])
        #expect(built.lines.map(\.text) == ["hi there", "hello how are you", "sounds good"])
        #expect(built.speakers.first == NoteSpeaker(id: NoteBuilder.meID, name: "Me", isMe: true))
    }

    @Test("Without a diarizer the others are one speaker, “Them”; with one, each voice is numbered by first appearance")
    func labels() {
        let others = words("first voice talks", at: 0) + words("second voice answers", at: 5)
        #expect(NoteBuilder.build(mine: words("ok", at: 9), others: others, turns: []).speakers.map(\.name) == ["Me", "Them"])
        let turns = [SpeakerTurn(speaker: "B", start: 0, end: 2), SpeakerTurn(speaker: "A", start: 4.5, end: 7)]
        let built = NoteBuilder.build(mine: words("ok", at: 9), others: others, turns: turns)
        #expect(built.speakers.map(\.name) == ["Me", "Speaker 1", "Speaker 2"])
        #expect(built.lines.map(\.speaker) == ["s1", "s2", NoteBuilder.meID])
    }

    @Test("A file has no “Me”: every voice is a numbered speaker")
    func room() {
        let turns = [SpeakerTurn(speaker: "x", start: 0, end: 2), SpeakerTurn(speaker: "y", start: 3, end: 6)]
        let built = NoteBuilder.buildRoom(words: words("one two", at: 0) + words("three four", at: 3.2), turns: turns)
        #expect(built.speakers.map(\.name) == ["Speaker 1", "Speaker 2"] && !built.speakers.contains { $0.isMe })
    }

    @Test("A voice heard only in short bits (“yeah”) is someone already there, not a new person")
    func fragments() {
        let turns = [SpeakerTurn(speaker: "A", start: 0, end: 10), SpeakerTurn(speaker: "C", start: 10.2, end: 10.8),
                     SpeakerTurn(speaker: "B", start: 11, end: 20)]
        let merged = NoteBuilder.mergingFragments(turns)
        #expect(Set(merged.map(\.speaker)) == ["A", "B"])
    }

    @Test("The Uzbek model (through UzbekTranscriber) gives no word times: a piece's words are spread over it, in order, inside the piece")
    func spread() {
        let w = NoteBuilder.spread("bir ikki uch", start: 10, end: 13)
        #expect(w.map(\.text) == ["bir", "ikki", "uch"] && w.first?.start == 10 && w.last?.end == 13)
    }

    @Test("A call when the Mac's sound carried words; the mic alone is split into voices only when there is enough")
    func layout() {
        #expect(NotesPipeline.layout(micWords: 100, systemWords: 30) == .call)
        #expect(NotesPipeline.layout(micWords: 100, systemWords: 0) == .room)
        #expect(NotesPipeline.layout(micWords: 5, systemWords: 0) == .call)
    }
}

@Suite("Notes — live pieces")
struct NoteChannelTests {
    @Test("A late or interrupted channel is padded with silence so both channels keep one clock")
    func clock() {
        // The Mac's sound opened 0.4 s after the mic: 0.4 s of silence goes first.
        #expect(NoteChannel.gap(written: 0, elapsed: 0.5, incoming: 1600, first: true) == 6400)
        // Normal jitter is left alone; a 2 s hole (tap rebuilt for new headphones) is filled.
        #expect(NoteChannel.gap(written: 16000, elapsed: 1.2, incoming: 1600, first: false) == 0)
        #expect(NoteChannel.gap(written: 16000, elapsed: 3.1, incoming: 1600, first: false) == 32000)
    }

    @Test("A piece goes to the model when it ends on a pause, or is too long to wait, or the recording ended")
    func ready() {
        #expect(!NoteChannel.ready(seconds: 2, tailRMS: 0, force: false))           // too short
        #expect(!NoteChannel.ready(seconds: 8, tailRMS: 0.05, force: false))        // mid-sentence
        #expect(NoteChannel.ready(seconds: 8, tailRMS: 0.001, force: false))        // a pause
        #expect(NoteChannel.ready(seconds: 15, tailRMS: 0.05, force: false))        // a monologue
        #expect(NoteChannel.ready(seconds: 1, tailRMS: 0.05, force: true))          // Stop
    }

    @Test("Pieces keep their place in the recording, and silence is never sent to the model")
    func pieces() throws {
        let channel = try NoteChannel(url: nil, origin: nil)
        let speech = (0..<80_000).map { Float(sin(Double($0) / 9)) * 0.2 }  // 5 s of “voice”
        channel.append(speech + [Float](repeating: 0, count: 16_000))        // then 1 s of quiet
        let first = try #require(channel.takeChunk())
        #expect(first.start == 0 && !first.silent && first.samples.count == 96_000)
        channel.append([Float](repeating: 0, count: 80_000))
        let second = try #require(channel.takeChunk())
        #expect(second.start == 6 && second.silent)
        #expect(channel.levels.count == 176_000 / NoteEcho.frameSamples)
    }
}

@Suite("Notes — summary")
struct NoteSummaryTests {
    @Test("Long calls are cut into ~1,500-word parts without losing or reordering a word")
    func chunks() {
        let lines = (0..<40).map { i in (0..<100).map { "w\(i)_\($0)" }.joined(separator: " ") }
        let parts = NoteSummarizer.chunks(lines, maxWords: 1_500)
        #expect(parts.count == 3)
        #expect(parts.allSatisfy { $0.joined(separator: " ").split(separator: " ").count <= 1_500 })
        #expect(parts.flatMap { $0 } == lines)
        // One line longer than a part is cut by words, never dropped.
        let long = [(0..<3_200).map { "x\($0)" }.joined(separator: " ")]
        #expect(NoteSummarizer.chunks(long, maxWords: 1_500).flatMap { $0 }.joined(separator: " ") == long[0])
    }

    @Test("The model's reply is read into title, summary, points and actions; “none” is no action")
    func parse() throws {
        let reply = "TITLE: Warehouse budget\nSUMMARY: They reviewed the rent.\nIt rose.\nPOINTS:\n- Rent is 4,200\n- Shelves move\nACTIONS:\n- none"
        let s = try #require(NoteSummarizer.parse(reply))
        #expect(s.title == "Warehouse budget" && s.summary == "They reviewed the rent. It rose.")
        #expect(s.points == ["Rent is 4,200", "Shelves move"] && s.actions.isEmpty)
    }

    @Test("A number or a name the transcript doesn't have is dropped — the note never states what nobody said")
    func faithful() {
        let transcript = "[0:02] Me: The rent went up to 4,200 a month.\n[0:07] Speaker 1: Lola signs the contract on Friday."
        let s = NoteSummary(title: "Rent", summary: "Rent rose to 4,200. It will reach 5,000 next year.",
                            points: ["Rent is 4,200", "The budget is approved by Akmal"],
                            actions: ["Lola: sign the contract on Friday", "Me: pay 9,999 by March 3",
                                      "Akmal: send the invoice"])
        let c = NoteSummarizer.checked(s, against: transcript)
        #expect(c.summary == "Rent rose to 4,200.")
        #expect(c.points == ["Rent is 4,200"])
        #expect(c.actions == ["Lola: sign the contract on Friday"])
    }
}

@Suite("Notes — recording, files, routing")
struct NotesFlowTests {
    @Test("One job at a time: no second start while recording, no stop with nothing recording, no file mid-note")
    func machine() {
        let now = Date.now
        let recording = NotesPhase.idle.next(.start(now))
        #expect(recording == .recording(since: now))
        #expect(recording?.next(.start(now)) == nil)
        #expect(NotesPhase.idle.next(.stop) == nil)
        let writing = recording?.next(.stop)
        #expect(writing?.isBusy == true && writing?.isRecording == false)
        #expect(writing?.next(.file("a.m4a")) == nil)
        #expect(writing?.next(.step("Writing the summary", 0.7)) == .processing(title: "Call notes", step: "Writing the summary", progress: 0.7))
        #expect(writing?.next(.finished) == .idle)
        #expect(NotesPhase.idle.next(.file("Interview")) != nil)
    }

    @Test("The notch shows a recording as recording (red dot), a note being written as progress, nothing when idle")
    func notchActivity() {
        #expect(NotchModel.NotesActivity(.idle) == nil)
        #expect(NotchModel.NotesActivity(.recording(since: .now))?.recording == true)
        #expect(NotchModel.NotesActivity(.processing(title: "x", step: "y", progress: 0.5))?.recording == false)
    }

    @Test("Note files sort by date, carry the title, and never overwrite another note")
    func naming() throws {
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute) = (2026, 11, 17, 14, 5)
        let date = try #require(Calendar.current.date(from: c))
        #expect(NoteStore.stem(date: date, title: "Budget: Q4/Q1 review") == "2026-11-17 1405 — Budget Q4 Q1 review")
        #expect(NoteStore.stem(date: date, title: "  ") == "2026-11-17 1405 — Notes")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notes-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "x".write(to: dir.appendingPathComponent("2026-11-17 1405 — A.html"), atomically: true, encoding: .utf8)
        #expect(NoteStore.freeStem("2026-11-17 1405 — A", in: dir) == "2026-11-17 1405 — A 2")
        #expect(NoteStore.title(of: dir.appendingPathComponent("2026-11-17 1405 — A — B.html")) == "A — B")
    }

    @Test("A saved note is a page plus its raw transcript, and deleting moves both to the Trash together")
    func saveAndParts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notes-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = NoteDocument(title: "Call <b>", started: .now, seconds: 65, source: .call,
                               speakers: [NoteSpeaker(id: "me", name: "Me", isMe: true)],
                               lines: [NoteLine(speaker: "me", start: 1, end: 2, text: "<script>x</script>")],
                               summary: nil, language: .english)
        let page = try NoteStore.save(doc, in: dir)
        let html = try String(contentsOf: page, encoding: .utf8)
        #expect(!html.contains("<script>x") && html.contains("&lt;script&gt;"))  // transcript text is data, escaped
        #expect(NoteStore.parts(of: page).map(\.pathExtension) == ["html", "txt"])
    }

    @Test("Audio is kept only when asked AND Data keeps audio — Minimal never keeps it")
    func keepsAudio() {
        #expect(NotesController.keepsAudio(setting: true, level: .full))
        #expect(!NotesController.keepsAudio(setting: true, level: .minimal))
        #expect(!NotesController.keepsAudio(setting: false, level: .full))
    }

    @Test("Audio and video dropped on the notch become notes; other files stay on the shelf", arguments: [
        ("call.m4a", true), ("memo.mp3", true), ("rec.wav", true), ("zoom.mp4", true), ("screen.mov", true),
        ("contract.pdf", false), ("photo.png", false), ("notes.txt", false), ("noext", false),
    ])
    func media(_ name: String, _ isMedia: Bool) {
        #expect(NotesPipeline.isMedia(URL(fileURLWithPath: "/tmp/\(name)")) == isMedia)
    }

    @Test("The speech model follows the language setting; without the Uzbek model everything is en-ru-uk")
    func engineMode() {
        #expect(NoteEngines.mode(for: .uzbek, uzbekInstalled: true) == .uzbek)
        #expect(NoteEngines.mode(for: .automatic, uzbekInstalled: true) == .auto)
        #expect(NoteEngines.mode(for: .russian, uzbekInstalled: true) == .russianEnglish)
        #expect(NoteEngines.mode(for: .uzbek, uzbekInstalled: false) == .russianEnglish)
    }

    @Test("Uzbek calls get their summary in the language chosen for Uzbek replies; others in their own")
    func summaryLanguage() {
        #expect(NotesPipeline.summaryLanguage(transcript: "hello", uzbekShare: 0.8, uzbekReply: .russian) == .russian)
        #expect(NotesPipeline.summaryLanguage(transcript: "привет, как дела", uzbekShare: 0, uzbekReply: .english) == .russian)
        #expect(NotesPipeline.summaryLanguage(transcript: "hello there", uzbekShare: 0.1, uzbekReply: .russian) == .english)
    }

    @Test("“Take notes” / “stop the notes” record a call; “take a note that…” and our-conversation notes stay notes",
          arguments: [
              ("take notes", "start"), ("Aethera, take notes of this call", "start"), ("record this meeting", "start"),
              ("start recording the call", "start"), ("запиши этот звонок", "start"), ("веди заметки", "start"),
              ("stop the notes", "stop"), ("stop recording", "stop"), ("останови запись", "stop"),
              ("хватит записывать", "stop"),
          ])
    func route(_ said: String, _ arg: String) {
        #expect(RuleRouter.route(said) == Intent(tool: .meetingNotes, args: [arg]))
    }

    @Test("Notes in Apple Notes and the window's Notes page are not a recording")
    func notARecording() {
        #expect(RuleRouter.route("take a note that I owe Ali 50")?.tool == .notesCreate)
        #expect(RuleRouter.route("запиши наш разговор в заметки")?.args == [RuleRouter.conversationNote])
        #expect(RuleRouter.route("open my call notes") == Intent(tool: .appWindow, args: ["notes"]))
        #expect(RuleRouter.route("what notes do I have")?.tool != .meetingNotes)
        // The model's guess never starts a recording without the words for it.
        #expect(Intent(tool: .meetingNotes, args: ["start"]).guarded(for: "what notes do I have").tool == .answer)
        #expect(Intent(tool: .meetingNotes, args: ["start"]).guarded(for: "please record the call").tool == .meetingNotes)
    }

    @Test("Aethera knows it can take notes of calls, in what it says it can do")
    func selfKnowledge() {
        #expect(SelfKnowledge.full.contains("call notes"))
        #expect(SelfKnowledge.full.count < 1500)
    }
}

@Suite("Unfinished recordings")
struct UnfinishedRecordingTests {
    @Test("A call cut short by a crash is kept where the owner can find it — never deleted; empty leftovers go")
    func keepsAudio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-recover-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appendingPathComponent("work"), target = root.appendingPathComponent("Unfinished")
        let withAudio = work.appendingPathComponent("a"), empty = work.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: withAudio, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data(count: 4096).write(to: withAudio.appendingPathComponent("mic.wav"))
        try Data(count: NoteStore.emptyWAV).write(to: empty.appendingPathComponent("mic.wav"))
        #expect(NoteStore.moveLeftovers(from: work, to: target, name: "Unfinished recording") == 1)
        let kept = try FileManager.default.contentsOfDirectory(atPath: target.path)
        #expect(kept.count == 1)
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent(kept[0]).appendingPathComponent("mic.wav").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: work.path).isEmpty)
    }
}
