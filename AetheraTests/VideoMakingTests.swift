import AVFoundation
import Foundation
import Testing
@testable import Aethera

/// What only shows in the making: files whose tracks don't match, many files, a stop in the middle of a wait.
struct VideoMakingTests {
    private func source(_ id: Int, seconds: Double) -> VideoEdit.Source {
        .init(id: id, url: URL(fileURLWithPath: "/tmp/\(id).mov"), seconds: seconds, width: 1920, height: 1080)
    }

    private func media(_ id: Int, sound: Double) -> SourceMedia {
        let url = URL(fileURLWithPath: "/tmp/\(id).mov")
        return SourceMedia(id: id, url: url, videoTrack: 1, turn: .identity, voices: [SourceMedia.key(1): .init(url: url, track: 2, seconds: sound)])
    }

    @Test("Sound that ends a moment before its picture still plays: only the rest is silent, not the whole piece")
    func shortSound() throws {
        let edit = VideoEdit(sources: [source(0, seconds: 10)])
        let ready = try EditComposer.compose(edit, EditContext(), media: [0: media(0, sound: 9.97)])
        let parts = try #require(ready.composition.tracks(withMediaType: .audio).first).segments
        let heard = parts.filter { !$0.isEmpty }.reduce(0) { $0 + $1.timeMapping.target.duration.seconds }
        #expect(abs(heard - 9.97) < 0.001)
        #expect(ready.composition.duration.seconds == 10)
    }

    @Test("Forty clips of a trip share two picture tracks, neighbours never the same one; two cameras keep one each")
    func manyFiles() throws {
        let many = EditComposer.groups(VideoEdit(sources: (0..<40).map { source($0, seconds: 3) }))
        #expect(many.count == 2 && many.reduce(0) { $0 + $1.count } == 40)
        #expect((0..<39).allSatisfy { i in many.first { $0.contains(i) } != many.first { $0.contains(i + 1) } })
        #expect(EditComposer.groups(VideoEdit(sources: [source(0, seconds: 3), source(1, seconds: 3)])) == [[0], [1]])
    }

    @Test("An hour and a half of speech is searched for silences at once: the page must not freeze")
    func longTalk() {
        let words = (0..<12_000).map { SpokenWord(text: "a", start: Double($0) * 0.45, end: Double($0) * 0.45 + 0.3) }
        let map = SpeechMap(words: words, levels: (0..<270_000).map { Double($0 % 22) * 0.02 < 0.3 ? -20 : -60 })
        var found = 0
        let took = ContinuousClock().measure { found = map.pauses(longerThan: 0.1, seconds: 5400).count }
        #expect(found < 12_000 && took < .seconds(5))
    }

    @Test("Stop doesn't wait for an answer that is still on its way")
    func stopAtOnce() async {
        let stop = StopFlag(), clock = ContinuousClock(), start = clock.now
        Task { try await Task.sleep(for: .milliseconds(100)); stop.set() }
        await #expect(throws: CancellationError.self) { try await stop.until { try await Task.sleep(for: .seconds(30)); return 1 } }
        #expect(clock.now - start < .seconds(5))
    }

    @Test("An answer that came is given back, and an error stays that error")
    func answers() async throws {
        #expect(try await StopFlag().until { 7 } == 7)
        await #expect(throws: LLMError.noCredit) { try await StopFlag().until { () -> Int in throw LLMError.noCredit } }
    }

    @Test("A recording heard as Uzbek and as Russian has two transcripts")
    func twoLanguages() {
        var a = source(0, seconds: 3), b = a
        (a.heard, b.heard) = ("uz", "ru,en")
        #expect(SpeechReader.file(a) != SpeechReader.file(b))
        #expect(SpeechReader.file(a).pathExtension == "plist")
    }

    @Test("A video that failed is asked for again with one click, and what was typed is still known") @MainActor
    func again() async throws {
        let queue = VideoQueue(director: Director { _, _, _ in throw LLMError.notConnected }, maker: FilmMaker(writer: FilmWriter { _, _, _ in throw LLMError.noCredit }))
        var used: [String] = []
        queue.onScript = { used.append($0) }
        var order = FilmOrder()
        order.topic = "Coffee"
        queue.start(order)
        let project = try #require(queue.projects.first)
        for _ in 0..<500 where !project.stage.isOver { try await Task.sleep(for: .milliseconds(10)) }
        #expect(queue.canRetry(project) && used.isEmpty && !project.stop.isSet)
        queue.retry(project)
        #expect(!queue.canRetry(project) && queue.projects.count == 1)
        for _ in 0..<500 where !project.stage.isOver { try await Task.sleep(for: .milliseconds(10)) }
        #expect(queue.canRetry(project))
    }
}

struct FilmTextTests {
    @Test("A sentence too long for one picture is divided at a comma, and no word is lost")
    func parted() {
        let long = (1...70).map { $0 % 9 == 0 ? "soʻz\($0)," : "soʻz\($0)" }.joined(separator: " ")
        let parts = FilmWriter.parted(long)
        #expect(parts.count > 2 && parts.allSatisfy { $0.split(separator: " ").count <= 32 })
        #expect(parts.joined(separator: " ") == long)
        #expect(parts[0].hasSuffix(","))
        #expect(FilmWriter.parted("Qisqa gap.") == ["Qisqa gap."])
    }

    @Test("Stars mark words for the eye: the voice and the captions never get them")
    func stars() {
        #expect(FilmScene(title: "Kassa *yolgʻon* gapirmaydi").spoken == "Kassa yolgʻon gapirmaydi")
        #expect(FilmScene(title: "a", say: "Boshqa gap.").spoken == "Boshqa gap.")
    }

    @Test("A sentence the voice has no sound for is shown silently, long enough to read, and the film goes on")
    func unsaid() async throws {
        let voice = try FilmVoice(.english, voiced: true) { text in text.contains("Привет") ? nil : ([Float](repeating: 0.1, count: 24_000), 48_000) }
        let speech = try await voice.say("Hello there. Привет всем.", least: 1)
        #expect(speech.mute && speech.starts.count == 2 && speech.words.count == 4)
        #expect(try await !voice.say("Hello there.", least: 1).mute)
    }
}
