import Foundation
import Testing
@testable import Aethera

/// The Video page's edit (docs/VIDEO-STUDIO.md): one value, changed only by operations, that no wrong answer can break.
struct VideoEditTests {
    private static func source(_ id: Int = 0, seconds: Double = 60, scene: FilmScene? = nil) -> VideoEdit.Source {
        .init(id: id, url: URL(fileURLWithPath: "/tmp/\(id).mov"), seconds: seconds, width: 1920, height: 1080, scene: scene)
    }

    /// Words of a second each at these moments, and a room that is loud only while they last.
    private static func speech(_ starts: [Double], seconds: Double = 60, text: (Int) -> String = { "word\($0)" }) -> SpeechMap {
        let words = starts.enumerated().map { SpokenWord(text: text($0), start: $1, end: $1 + 1) }
        let levels = stride(from: 0, to: seconds, by: SpeechMap.step).map { t in words.contains { t >= $0.start && t < $0.end } ? Float(-18) : -60 }
        return SpeechMap(words: words, levels: levels, language: "en")
    }

    private let edit = VideoEdit(sources: [source()])

    @Test("A long silence goes, the air around the words stays, and a short breath is left alone")
    func pauses() {
        let context = EditContext(speech: [0: Self.speech([1, 2.3, 20])])
        let cut = edit.applying(.cutPauses(longerThan: 0.6), context)
        #expect(cut.clips.count == 2)
        #expect(cut.clips[0].start <= 1 - SpeechMap.before + 0.03 && cut.clips[0].end >= 3.3 + SpeechMap.after - 0.03)
        #expect(cut.clips[1].start <= 20 - SpeechMap.before + 0.03 && cut.clips[1].start > 10)
        #expect(cut.seconds < 5)
    }

    @Test("Something as loud as the voice between two words is never cut: the speech model may have missed it")
    func loudGap() {
        var map = Self.speech([1, 20])
        for i in map.levels.indices where Double(i) * SpeechMap.step > 5 && Double(i) * SpeechMap.step < 15 { map.levels[i] = -16 }
        let cut = edit.applying(.cutPauses(longerThan: 0.6), .init(speech: [0: map]))
        #expect(cut.timeline(of: 10, in: 0) != nil)
    }

    @Test("Words cut out come back at their own place")
    func restore() throws {
        let context = EditContext(speech: [0: Self.speech([1, 3, 5, 7])])
        let cut = edit.applying(.cutWords(source: 0, from: 1, to: 1), context)
        #expect(cut.timeline(of: 3.5, in: 0) == nil && cut.timeline(of: 5.5, in: 0) != nil)
        let back = cut.applying(.restoreWords(source: 0, from: 1, to: 1), context)
        let at = try #require(back.timeline(of: 3.5, in: 0)), next = try #require(back.timeline(of: 5.5, in: 0))
        #expect(at < next)
    }

    @Test("Nothing an AI may answer empties the edit or makes a piece that can't be played", arguments: [
        EditOp.cutTime(from: 0, to: 1_000), .cutTime(from: 40, to: 10), .cutWords(source: 0, from: -3, to: 90), .cutWords(source: 7, from: 0, to: 1),
        .keepWords([.init(source: 0, from: 5, to: 2)]), .speed(900, clip: nil), .speed(-1, clip: nil), .clipVolume(50, clip: nil), .removeClip(UUID()),
        .moveClip(UUID(), to: -4), .captions(style: "no such style", words: nil), .look("no such look"), .split(at: -5), .keyWords(source: 3, [1]),
        .trimClip(UUID(), start: 9, end: 1), .title(.init(text: "   ")),
    ])
    func unbreakable(_ op: EditOp) {
        let after = edit.applying(op, .init(speech: [0: Self.speech([1, 3])]))
        #expect(!after.clips.isEmpty && after.seconds > 0)
        #expect(after.clips.allSatisfy { $0.end > $0.start && VideoEdit.speeds.contains($0.speed) && (0...1).contains($0.volume) && $0.start >= 0 && $0.end <= 60 })
        #expect(after.titles.isEmpty && after.look == edit.look && after.captions == nil)
    }

    @Test("The only piece can't be removed: an empty player is a dead end")
    func lastPiece() { #expect(edit.applying(.removeClip(edit.clips[0].id)) == edit) }

    @Test("After any number of cuts every length is whole sound samples, so voice and captions don't drift apart")
    func samples() {
        let cut = (0..<40).reduce(edit.applying(.speed(1.1, clip: nil))) { e, i in e.applying(.cutTime(from: Double(i) + 0.313, to: Double(i) + 0.677)) }
        #expect(cut.clips.count > 30)
        for clip in cut.clips { #expect(abs(clip.length * VideoEdit.samples - (clip.length * VideoEdit.samples).rounded()) < 1e-6) }
    }

    @Test("A title stays with its words when something before them is cut, and goes when they do")
    func titles() throws {
        let titled = edit.applying(.title(.init(text: "Prices", anchor: .source(0, 30))))
        let title = try #require(titled.titles.first)
        #expect(titled.range(of: title)?.lowerBound == 30)
        #expect(titled.applying(.cutTime(from: 0, to: 10)).range(of: title)?.lowerBound == 20)
        #expect(titled.applying(.cutTime(from: 25, to: 35)).range(of: title) == nil)
    }

    @Test("A scene drawn again takes its place and speed; the old drawing stays for undo")
    func scene() {
        let film = VideoEdit(sources: [Self.source(0, seconds: 4, scene: FilmScene(title: "a")), Self.source(1, seconds: 5, scene: FilmScene(title: "b"))])
            .applying(.speed(1.2, clip: nil))
        let new = Self.source(2, seconds: 7, scene: FilmScene(title: "c"))
        let after = film.applying(.scene(new, clip: film.clips[1].id))
        #expect(after.clips.map(\.source) == [0, 2] && after.clips[1].speed == 1.2 && after.clips[1].end == 7)
        #expect(after.sources.count == 3)
        #expect(after.applying(.scene(new, clip: after.clips[0].id)) == after, "a source's number is used once")
    }

    @Test("Captions on a drawn tall film leave the drawing's own place free; on footage the style decides")
    func captionHeight() {
        var film = VideoEdit(sources: [Self.source(scene: FilmScene(title: "a"))])
        film.ratio = .tall
        #expect(film.applying(.captions(style: "glass", words: .all)).captions?.height != nil)
        #expect(edit.applying(.captions(style: "glass", words: .all)).captions?.height == nil)
    }

    @Test("Undo, redo and a new step after an undo; a step that changes nothing isn't one")
    func history() {
        var history = EditHistory(edit)
        history.add(edit, line: "nothing")
        #expect(!history.canUndo)
        let fast = edit.applying(.speed(2, clip: nil)), slow = edit.applying(.speed(0.5, clip: nil))
        history.add(fast, line: "fast", byAI: true)
        history.undo()
        #expect(history.edit == edit && history.canRedo)
        history.redo()
        #expect(history.edit == fast)
        history.undo()
        history.add(slow, line: "slow")
        #expect(!history.canRedo && history.steps.map(\.line) == ["", "slow"])
    }
}

struct SpeechMapTests {
    @Test("A word that the model starts seconds too early begins where the voice does; a click of the lips is not a voice")
    func tightened() {
        var levels = [Float](repeating: -62, count: 250)
        levels[20] = -20
        for i in Array(100..<140) + Array(200..<250) { levels[i] = -18 }
        let map = SpeechMap(words: [SpokenWord(text: "salom", start: 0, end: 4), SpokenWord(text: "dunyo", start: 4, end: 5)], levels: levels).tightened()
        #expect(abs(map.words[0].start - 1.98) < 0.05 && abs(map.words[0].end - 2.85) < 0.06)
    }

    @Test("Without loudness nothing is guessed")
    func noLevels() {
        let map = SpeechMap(words: [SpokenWord(text: "salom", start: 0, end: 3)])
        #expect(map.tightened() == map)
    }
}

struct VideoLinkTests {
    @Test("Every way YouTube writes a video's address is the same video", arguments: [
        "https://www.youtube.com/watch?v=jNQXAC9IVRw&t=5s&list=PL123", "youtu.be/jNQXAC9IVRw?si=abc", "https://m.youtube.com/shorts/jNQXAC9IVRw",
        "https://youtube.com/live/jNQXAC9IVRw", "  https://www.youtube.com/embed/jNQXAC9IVRw ",
    ])
    func same(_ text: String) { #expect(VideoLink(text)?.id == "jNQXAC9IVRw") }

    @Test("Nothing else reaches the downloader", arguments: [
        "https://youtube.com.evil.example/watch?v=jNQXAC9IVRw", "https://evil.example/watch?v=jNQXAC9IVRw", "https://user@youtube.com/watch?v=jNQXAC9IVRw",
        "https://www.youtube.com/watch?v=--exec=ls", "https://www.youtube.com/playlist?list=PL123", "file:///etc/passwd", "https://www.youtube.com:8080/watch?v=jNQXAC9IVRw", "",
    ])
    func refused(_ text: String) { #expect(VideoLink(text) == nil) }

    @Test("The downloader gets the address last, after --, and never a setting from the person's own files")
    func arguments() throws {
        let args = LinkFetcher.arguments(try #require(VideoLink("youtu.be/jNQXAC9IVRw")), deno: URL(fileURLWithPath: "/d/deno"), to: URL(fileURLWithPath: "/c"), ffmpeg: nil)
        #expect(args.suffix(2) == ["--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"])
        #expect(args.contains("--ignore-config") && args.contains("--no-plugin-dirs") && args.contains("--no-playlist"))
    }

    @Test("The bar follows the downloader's own lines only")
    func percent() {
        #expect(LinkFetcher.percent("[download]  42.5% of 10MiB at 1MiB/s") == 0.425)
        #expect(LinkFetcher.percent("[youtube] 100% sure") == nil && LinkFetcher.percent("[download] Destination: x") == nil)
    }
}

struct VideoOrderTests {
    private func order(_ files: Int, _ styles: [String]) -> VideoOrder {
        var order = VideoOrder()
        order.add((0..<files).map { URL(fileURLWithPath: "/tmp/\($0).mp4") })
        order.styles = styles
        return order
    }

    @Test("Every file in every style: three videos in two styles are six results")
    func everyPair() throws {
        let plain = try #require(StyleCard.all.filter { $0.recipe.length == nil && $0.recipe.each == nil }.prefix(2).map(\.id) as [String]?)
        #expect(plain.count == 2)
        #expect(order(3, plain).tasks.count == 6 && order(3, plain).total == 6)
        var one = order(3, plain)
        one.together = true
        #expect(one.tasks.count == 2 && one.tasks.allSatisfy { $0.inputs.count == 3 })
    }

    @Test("Several Reels out of each long video; “every good moment” has no number yet")
    func reels() throws {
        let reel = try #require(StyleCard.all.first { $0.recipe.length != nil && $0.recipe.each == nil }?.id)
        var order = order(2, [reel])
        #expect(order.canSplit && order.total == 2)
        order.count = .some(5)
        #expect(order.total == 10)
        order.count = .all
        #expect(order.total == nil)
    }

    @Test("Without a card the written wish is enough; without either nothing starts")
    func wish() {
        var order = order(1, [])
        #expect(!order.ready && order.tasks.isEmpty)
        order.wanted = "  only the part about prices "
        #expect(order.ready && order.tasks.first?.wanted == "only the part about prices")
    }

    @Test("Files that aren't media are left out, and nothing is in the order twice")
    func add() {
        var order = VideoOrder()
        let link = URL(string: "https://youtu.be/jNQXAC9IVRw")!
        order.add([URL(fileURLWithPath: "/tmp/a.mp4"), URL(fileURLWithPath: "/tmp/a.pdf"), URL(fileURLWithPath: "/tmp/a.mp4"), link, link])
        order.add([URL(fileURLWithPath: "/tmp/a.mp4")])
        #expect(order.inputs.count == 2)
    }
}

struct StyleCardTests {
    @Test("Every card has its own name, and only looks, captions and lengths that exist")
    func cards() {
        #expect(Set(StyleCard.all.map(\.id)).count == StyleCard.all.count && StyleCard.all.count > 50)
        for card in StyleCard.all {
            #expect(VideoLook.all.contains { $0.name == card.recipe.look }, "\(card.id)")
            if let captions = card.recipe.captions { #expect(CaptionStyle.all.contains { $0.name == captions }, "\(card.id)") }
            if let length = card.recipe.length { #expect(length.lowerBound >= 5 && length.upperBound <= 600, "\(card.id)") }
        }
    }
}

struct VideoStoreTests {
    @Test("An edit is the same after it was kept, and a damaged one doesn't take the others with it")
    func keep() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-video-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var edit = VideoEdit(sources: [.init(id: 0, url: URL(fileURLWithPath: "/tmp/a.mov"), seconds: 9, width: 1080, height: 1920, scene: FilmScene(title: "a", say: "b"))])
        edit = edit.applying([.captions(style: "glass", words: .key), .title(.init(text: "T", anchor: .source(0, 2))), .cutTime(from: 1, to: 2)])
        let record = VideoRecord(id: UUID(), name: "a", card: "glass-reel", made: Date(timeIntervalSince1970: 1_000), edit: edit, lines: ["one"])
        VideoStore.save(record, to: dir)
        try Data("{".utf8).write(to: dir.appendingPathComponent("broken.json"))
        #expect(VideoStore.load(from: dir) == [record])
    }
}

struct ProcessExitTests {
    @Test("Waiting for a program ends when it does, on any thread, also when it ended before the wait")
    func wait() async throws {
        for _ in 0..<20 {
            await Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                let exit = ProcessExit(process)
                try? process.run()
                usleep(2_000)
                exit.wait()
                #expect(!process.isRunning && process.terminationStatus == 0)
            }.value
        }
    }
}
