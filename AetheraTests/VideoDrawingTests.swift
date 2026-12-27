import AVFoundation
import Foundation
import Testing
@testable import Aethera

/// Pictures drawn over footage: they belong to the words they explain, whatever is cut, sped up or undone around them.
struct VideoDrawingTests {
    /// Twelve sentences of five words, two seconds each.
    private static let context: EditContext = {
        let text = ["Bugun", "savdo", "haqida", "gaplashamiz", "doʻstlar."]
        let words = (0..<60).map { i in SpokenWord(text: text[i % 5], start: Double(i) * 0.4, end: Double(i) * 0.4 + 0.35) }
        return EditContext(speech: [0: SpeechMap(words: words, language: "uz")])
    }()
    private static let edit = VideoEdit(sources: [.init(id: 0, url: URL(fileURLWithPath: "/tmp/a.mov"), seconds: 24, width: 1920, height: 1080)])

    private static func drawing(_ id: Int, seconds: Double = 20) -> VideoEdit.Source {
        .init(id: id, url: URL(fileURLWithPath: "/tmp/\(id).mov"), seconds: seconds, width: 1080, height: 1080, hasSound: false, scene: FilmScene(title: "*Rasm* \(id)"))
    }

    private static func with(_ stretches: [(Double, Double)], _ edit: VideoEdit = edit) -> VideoEdit {
        stretches.enumerated().reduce(edit) { e, one in
            e.applying(.insert(drawing(one.offset + 1), .init(source: one.offset + 1, over: 0, from: one.element.0, until: one.element.1, style: "atlas")))
        }
    }

    // MARK: Its place

    @Test("A drawing moves with its words, is gone sooner when they are said faster, and goes when they are cut")
    func follows() throws {
        let drawn = Self.with([(10, 14)])
        #expect(drawn.shownInserts.map(\.range) == [10...14])
        #expect(drawn.applying(.cutTime(from: 0, to: 4)).shownInserts.map(\.range) == [6...10])
        #expect(drawn.applying(.speed(2, clip: nil)).shownInserts.map(\.range) == [5...7])
        #expect(drawn.applying(.cutTime(from: 9, to: 15)).shownInserts.isEmpty)
        #expect(drawn.applying(.cutTime(from: 10.5, to: 14)).shownInserts.isEmpty, "half a second of a picture is a flash")
    }

    @Test("It never stays longer than it was drawn for, nor into the next one; neighbours change without a gap")
    func lengths() {
        #expect(Self.edit.applying(.insert(Self.drawing(1, seconds: 3), .init(source: 1, over: 0, from: 10, until: 16, style: "atlas"))).shownInserts.map(\.range) == [10...13])
        let two = Self.with([(4, 9), (8, 12)]).shownInserts
        #expect(two.map(\.range) == [4...8, 8...12])
        #expect(two.map(\.enters) == [true, false] && two.map(\.leaves) == [false, true])
        let near = Self.with([(4, 7.9), (8, 12), (13, 16)]).shownInserts
        #expect(near.map(\.range) == [4...8, 8...12, 13...16], "a tenth of a second of the speaker between them would be a flash")
        #expect(near.map(\.leaves) == [false, true, true])
        // The second was drawn later, when the first one had no second to spare.
        #expect(Self.edit.applying([.insert(Self.drawing(1, seconds: 3.9), .init(source: 1, over: 0, from: 4, until: 7.9, style: "atlas")),
                                    .insert(Self.drawing(2), .init(source: 2, over: 0, from: 8, until: 12, style: "atlas"))]).shownInserts.map(\.range) == [4...7.9, 7.9...12])
        #expect(two[0].presence(at: 4) == 0 && two[0].presence(at: 6) == 1 && two[0].presence(at: 7.99) == 1)
    }

    @Test("Sped up afterwards, a drawing plays faster too: its points still come in with their words")
    func rate() throws {
        let drawn = Self.edit.applying(.insert(Self.drawing(1, seconds: 6), .init(source: 1, over: 0, from: 10, until: 16, style: "atlas", speed: 1)))
        let fast = drawn.applying(.speed(2, clip: nil)).shownInserts, slow = drawn.applying(.speed(0.5, clip: nil)).shownInserts
        #expect(drawn.shownInserts.map(\.rate) == [1] && fast.map(\.rate) == [2] && slow.map(\.rate) == [0.5])
        #expect(fast.map(\.range) == [5...8] && slow.map(\.range) == [20...32])
    }

    @Test("The opening line and the closing title have the screen to themselves")
    func room() {
        let titled = Self.edit.applying([.title(.init(text: "A", kind: .hook, anchor: .opening, seconds: 3)), .title(.init(text: "B", kind: .end, anchor: .ending, seconds: 3))])
        let shown: [ShownInsert] = Self.with([(0, 6), (18, 24)], titled).shownInserts
        #expect(shown.map(\.range.lowerBound) == [3, 18] && shown.last?.range.upperBound == 21)
    }

    @Test("Drawing the same words again replaces the picture; taking it off leaves the edit as it was")
    func again() throws {
        let once = Self.with([(10, 14)]), twice = Self.with([(10, 14), (10.5, 14)])
        #expect(twice.inserts?.map(\.source) == [2])
        let id = try #require(once.inserts?.first?.id)
        #expect(once.applying(.removeInsert(id)).shownInserts.isEmpty)
        #expect(once.applying(.removeInsert(UUID())) == once)
        #expect(once.applying(.insert(Self.drawing(5), .init(source: 5, over: 9, from: 1, until: 4, style: "atlas"))) == once, "over footage that isn't there")
    }

    @Test("Beside the speaker it is a square: above them in a tall video, at the right in a wide one; a square video has no room for two")
    func areas() {
        #expect(VideoInsert.Place.beside.area(in: .init(width: 1080, height: 1920)) == .init(x: 0, y: 840, width: 1080, height: 1080))
        #expect(VideoInsert.Place.beside.area(in: .init(width: 1920, height: 1080)) == .init(x: 840, y: 0, width: 1080, height: 1080))
        #expect(VideoInsert.Place.beside.area(in: .init(width: 1080, height: 1080)).width == 1080)
    }

    @Test("White words turn dark or get a plate on a light drawing, and only there")
    func readable() {
        #expect(FilmStyle.light.contains("aethera-day") && !FilmStyle.light.contains("aethera-night") && !FilmStyle.light.contains("aethera-blue"))
        let build = CaptionStyle.named("build"), story = CaptionStyle.named("story")
        #expect(build.on(light: true).ink && story.on(light: true).ink && build.on(light: true, alone: false).plate == .dark && build.on(light: false) == build)
        #expect(CaptionStyle.named("glass").on(light: true).plate == .dark)
        #expect(["bold", "paper", "news"].allSatisfy { CaptionStyle.named($0).on(light: true) == CaptionStyle.named($0) })
    }

    // MARK: Kept and played

    @Test("A video made by version 85, which knew no drawings, still opens")
    func old() throws {
        let kept = #"{"accent":"lapis","captions":{"height":0.24,"key":[],"style":"glass","words":"key"},"clips":[{"end":1,"id":"7246CD11-67A6-4A7D-8C1D-68CA7161BFEA","source":0,"speed":1,"start":0,"volume":1},{"end":9,"id":"98369DAD-4889-4B44-9351-D0C8D8C38A36","source":0,"speed":1,"start":2,"volume":1}],"fit":"fill","focus":{},"look":"natural","progressBar":false,"ratio":"9:16","sources":[{"hasSound":true,"height":1920,"id":0,"scene":{"bars":[],"id":"1C43BD50-52FB-474B-A7EA-73DC9E1419DE","items":[],"kind":"statement","say":"b","show":"","title":"a"},"seconds":9,"url":"file:///tmp/a.mov","width":1080}],"titles":[{"anchor":{"source":{"_0":0,"_1":2}},"id":"EFE0D29D-AD02-4291-9252-8E219F75FFED","kind":"chapter","seconds":3,"text":"T"}]}"#
        let edit = try JSONDecoder().decode(VideoEdit.self, from: Data(kept.utf8))
        #expect(edit.shownInserts.isEmpty && edit.sources[0].scene?.title == "a" && edit.clips.count == 2)
    }

    @Test("An edit with drawings is the same after it was kept")
    func kept() throws {
        let edit = Self.with([(4, 8), (12, 15)])
        #expect(try JSONDecoder().decode(VideoEdit.self, from: JSONEncoder().encode(edit)) == edit)
    }

    @Test("The drawing plays on its own track at its own moment, and the voice under it is whole")
    func track() throws {
        func media(_ id: Int, _ voices: [Int: SourceMedia.Voice]) -> SourceMedia {
            SourceMedia(id: id, url: URL(fileURLWithPath: "/tmp/\(id).mov"), videoTrack: 1, turn: .identity, voices: voices)
        }
        let file = URL(fileURLWithPath: "/tmp/0.mov"), edit = Self.with([(10, 14)])
        let ready = try EditComposer.compose(edit, EditContext(), media: [0: media(0, [SourceMedia.key(1): .init(url: file, track: 2, seconds: 24)]), 1: media(1, [:])])
        let pictures = ready.composition.tracks(withMediaType: .video)
        #expect(pictures.count == 2 && ready.composition.duration.seconds == 24)
        let drawn = try #require(pictures.last).segments.filter { !$0.isEmpty }
        #expect(drawn.count == 1 && drawn[0].timeMapping.target.start.seconds == 10 && drawn[0].timeMapping.target.duration.seconds == 4)
        let heard = try #require(ready.composition.tracks(withMediaType: .audio).first).segments.filter { !$0.isEmpty }
        #expect(heard.reduce(0) { $0 + $1.timeMapping.target.duration.seconds } == 24)
    }

    @Test("A drawing that can't be found any more is left out, and the video plays")
    func lost() throws {
        let file = URL(fileURLWithPath: "/tmp/0.mov")
        let media = SourceMedia(id: 0, url: file, videoTrack: 1, turn: .identity, voices: [SourceMedia.key(1): .init(url: file, track: 2, seconds: 24)])
        let ready = try EditComposer.compose(Self.with([(10, 14)]), EditContext(), media: [0: media])
        #expect(ready.composition.duration.seconds == 24)
    }

    // MARK: When its parts come in

    @Test("Each point comes in when it is said; one that isn't said waits between its neighbours, and none stands in the title's way")
    func times() {
        let words = ["bugun", "narxlar", "haqida", "va", "yetkazib", "berish", "haqida"].enumerated().map { SpokenWord(text: $1, start: Double($0) * 1.5, end: Double($0) * 1.5 + 1) }
        #expect(VideoDrawing.times(["Narx", "Yetkazish"], words, seconds: 12) == [1.4, 6])
        let three = VideoDrawing.times(["Narx", "Sifat", "Yetkazish"], words, seconds: 12)
        #expect(three.count == 3 && three[1] > three[0] && three[1] < three[2])
        let unsaid = VideoDrawing.times(["Alpha", "Beta", "Gamma", "Delta"], [], seconds: 6)
        #expect(unsaid == unsaid.sorted() && unsaid[0] <= 1.4 && unsaid.last! < 5 && zip(unsaid, unsaid.dropFirst()).allSatisfy { $1 - $0 >= 0.349 })
    }

    @Test("Too few words for a picture take the next ones with them; words that were cut out get none")
    func shortest() throws {
        let one = VideoDrawing(scene: FilmScene(title: "a"), source: 0, from: 20, to: 21, style: "atlas")
        let insert = try #require(one.insert(id: 1, in: Self.edit, Self.context)), room = try #require(Self.edit.room(for: insert))
        #expect(room.upperBound - room.lowerBound >= VideoDrawing.least - 0.02 && insert.from <= 8 && insert.style == "atlas")
        #expect(one.insert(id: 1, in: Self.edit.applying(.cutTime(from: 7, to: 10)), Self.context) == nil)
        #expect(VideoDrawing(scene: FilmScene(title: "a"), source: 0, from: 50, to: 90).insert(id: 1, in: Self.edit, Self.context) == nil)
    }

    @Test("A kept video opens though the files of its drawings are gone: of one still in it, and of one taken off as the note advises",
          .enabled(if: FFmpegAudioTests.installed), .timeLimit(.minutes(1))) @MainActor
    func reopened() async throws {
        let clip = try Self.clip(["gray"], each: 6)
        defer { try? FileManager.default.removeItem(at: clip) }
        let footage = VideoEdit(sources: [.init(id: 0, url: clip, seconds: 6, width: 320, height: 180, hasSound: false)])
        let both = footage.applying([.insert(Self.drawing(1), .init(source: 1, over: 0, from: 1, until: 3, style: "atlas")),
                                     .insert(Self.drawing(2), .init(source: 2, over: 0, from: 4, until: 6, style: "atlas"))])
        let taken = both.applying(.removeInsert(try #require(both.inserts?.first).id))
        #expect(taken.sources.count == 3, "undo still needs it")

        let record = VideoRecord(id: UUID(), name: "a", edit: taken)
        VideoStore.save(record)
        defer { VideoStore.remove(record.id) }
        let queue = VideoQueue()
        queue.load()
        queue.open = record.id
        let project = try #require(queue.opened)
        defer { queue.open = nil }
        while project.stage != .ready, !project.stage.isOver { try await Task.sleep(for: .milliseconds(20)) }
        #expect(project.stage == .ready && project.isOpen)
        #expect(project.note?.contains("Rasm 2") == true && project.note?.contains("Rasm 1") == false)
        #expect(try await project.composed(taken, longSide: 320).plan.inserts.isEmpty)
    }

    @Test("In the finished frames too: twice as fast, the second half of a drawing comes at half the time",
          .enabled(if: FFmpegAudioTests.installed), .timeLimit(.minutes(1))) @MainActor
    func keepsStep() async throws {
        let files = [try Self.clip(["gray"], each: 8), try Self.clip(["black", "white"], each: 2)]
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        let sources = files.enumerated().map { VideoEdit.Source(id: $0, url: $1, seconds: $0 == 0 ? 8 : 4, width: 320, height: 180, hasSound: false) }
        let edit = VideoEdit(sources: [sources[0]]).applying(.insert(sources[1], .init(source: 1, over: 0, from: 2, until: 6, style: "atlas", speed: 1)))
        let project = VideoProject(VideoRecord(id: UUID(), name: "a", edit: edit))
        for source in sources { project.know(try await SourceReader.open(source.url, id: source.id, cache: VideoPaths.cache).1, source.id) }
        for (speed, dark, light) in [(1.0, 3.0, 5.0), (2, 1.5, 2.5)] {
            let ready = try await project.composed(edit.applying(.speed(speed, clip: nil)), longSide: 320)
            let (first, second) = (try await Self.brightness(ready, at: dark), try await Self.brightness(ready, at: light))
            #expect(first < 0.1 && second > 0.9, "\(speed)×")
        }
    }

    /// A small film of plain colours, one after another.
    private static func clip(_ colours: [String], each seconds: Int) throws -> URL {
        let url = VideoPaths.made(VideoPaths.links).appendingPathComponent("\(UUID()).mp4")
        let inputs = colours.flatMap { ["-f", "lavfi", "-i", "color=c=\($0):s=320x180:r=25:d=\(seconds)"] }
        try FFmpegAudioTests.run(inputs + ["-filter_complex", "concat=n=\(colours.count):v=1:a=0", "-c:v", "h264_videotoolbox", url.path])
        return url
    }

    private static func brightness(_ ready: ComposedEdit, at time: Double) async throws -> Double {
        let image = try #require(await EditSaver.frame(ready, at: time))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        try #require(context).draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(pixel[0]) / 255
    }

    // MARK: Who asks for it

    @Test("The AI's drawings: a broken one, one over words that are gone and an unknown look cost nothing else")
    func answer() async throws {
        let director = Director { _, _, _ in
            #"{"draw":[{"from":2,"to":3,"place":"beside","kind":"list","title":"Uch *qadam*","items":["bir","ikki"]},{"from":"x"},{"from":40,"kind":"statement","title":"yoʻq"},{"from":5,"kind":"statement","title":"Pul","act":"leak"}],"drawLook":"adras","titles":[{"at":2,"kind":"chapter","text":"Ustma-ust"},{"at":9,"kind":"chapter","text":"Keyin"}]}"#
        }
        let plan = try await director.plan(brief: "", wanted: "", titles: [.chapter], draws: .init(often: 5, style: "atlas"), edit: Self.edit, context: Self.context)
        #expect(plan.drawings.map(\.from) == [5, 20] && plan.drawings.map(\.to) == [14, 24])
        #expect(plan.drawings.map(\.place) == [.beside, .whole] && plan.drawings.allSatisfy { $0.style == "adras" })
        #expect(plan.drawings[0].scene.items == ["bir", "ikki"] && plan.drawings[1].scene.act == "leak")
        #expect(plan.ops.count == 1, "a title over a drawing would be read by nobody")
    }

    @Test("Words typed beside the player, and the brush at a sentence, end in a drawing — the brush even when the AI refuses", .timeLimit(.minutes(1))) @MainActor
    func asked() async throws {
        func project() -> VideoProject {
            let project = VideoProject(name: "a", card: nil)
            project.begin(Self.edit, Self.context, [:])
            project.stage = .ready
            project.illustrate = { p, wanted in
                let inserts = wanted.enumerated().compactMap { $1.insert(id: $0 + 1, in: Self.edit, Self.context) }
                await p.perform(inserts.map { .insert(Self.drawing($0.source), $0) })
            }
            return project
        }
        func settled(_ p: VideoProject) async throws { while p.asking { try await Task.sleep(for: .milliseconds(5)) } }

        let wished = project()
        wished.ask("2-gapga rasm chiz", director: Director { _, user, _ in
            #expect(user.contains("2-gapga rasm chiz"))
            return #"{"draw":[{"from":2,"kind":"statement","title":"Savdo"}],"note":"Chizdim."}"#
        })
        try await settled(wished)
        #expect(wished.edit?.shownInserts.count == 1 && wished.note == "Chizdim.")
        wished.undo()
        #expect(wished.edit == Self.edit, "one undo takes the drawing off")

        let brushed = project(), phrase = try #require(Phrases.split(Self.context, sources: [0]).dropFirst().first)
        brushed.draw(phrase, director: Director { _, _, _ in throw LLMError.notConnected })
        try await settled(brushed)
        #expect(brushed.edit?.inserts?.count == 1 && abs((brushed.edit?.inserts?.first?.from ?? 0) - phrase.start) < 0.5)
    }

    @Test("Stop ends the wait for an AI that never answers: nothing changes, nothing is said, and the next wish starts afresh",
          .timeLimit(.minutes(1))) @MainActor
    func stopped() async throws {
        let silent = Director { _, _, _ in try await Task.sleep(for: .seconds(600)); return "{}" }
        let phrase = try #require(Phrases.split(Self.context, sources: [0]).dropFirst().first)
        for ask in [{ $0.ask("rasm chiz", director: silent) }, { $0.draw(phrase, director: silent) }] as [@MainActor (VideoProject) -> Void] {
            let project = VideoProject(name: "a", card: nil)
            project.begin(Self.edit, Self.context, [:])
            project.stage = .ready
            project.illustrate = { _, _ in Issue.record("nothing is drawn after Stop") }
            ask(project)
            #expect(project.asking && project.stage == .thinking && project.stage.isWorking, "the page shows Stop")
            try await Task.sleep(for: .milliseconds(50))
            VideoQueue().cancel(project)
            while project.asking { try await Task.sleep(for: .milliseconds(5)) }
            #expect(project.stage == .ready && project.note == nil && project.edit == Self.edit && !project.stop.isSet)
        }
    }

    @Test("A brush at words that are no longer in the video says so instead of doing nothing") @MainActor
    func noRoom() async throws {
        let project = VideoProject(name: "a", card: nil)
        project.begin(Self.edit.applying(.cutTime(from: 0, to: 8)), Self.context, [:])
        try await VideoQueue().draw([VideoDrawing(scene: FilmScene(title: "a"), source: 0, from: 0, to: 4)], in: project)
        #expect(project.note != nil && project.edit?.inserts == nil)
    }

    @Test("However many drawings the AI wants, a video gets at most two dozen")
    func capped() async throws {
        let all = (0..<60).map { #"{"from":\#($0 % 12 + 1),"kind":"statement","title":"a"}"# }.joined(separator: ",")
        let plan = try await Director { _, _, _ in "{\"draw\":[\(all)]}" }.plan(brief: "", wanted: "", titles: [], edit: Self.edit, context: Self.context)
        #expect(plan.drawings.count == Recipe.Drawings.most)
    }

    @Test("Without an AI they are spread over the whole video, not used up at its beginning")
    func spread() {
        let phrases = (0..<30).map { i in
            Phrase(id: i + 1, source: 0, from: i * 5, to: i * 5 + 4, text: "Savdo \(i + 10) foizga oshdi albatta.", start: Double(i) * 10, end: Double(i) * 10 + 4, closes: true)
        }
        let chosen = VideoDrawing.plain(phrases, { _ in .uzbek }, most: 3, .init(often: 3, style: "atlas"), captions: true).map(\.from)
        #expect(chosen.count == 3 && (chosen.last ?? 0) >= 90 && Set(chosen).count == 3)
    }

    @Test("A film is drawn already: no drawing goes over it")
    func film() async throws {
        var film = Self.edit
        film.sources[0].scene = FilmScene(title: "a")
        let director = Director { _, user, _ in
            #expect(user.contains("send no \"draw\""))
            return #"{"draw":[{"from":2,"kind":"statement","title":"a"}]}"#
        }
        #expect(try await director.plan(brief: "", wanted: "", titles: [], edit: film, context: Self.context).drawings.isEmpty)
    }

    @Test("Without an AI only sentences that name a picture or a figure are drawn, apart from each other, never the first")
    func plain() {
        let said = ["Savdo 40 foizga oshdi albatta.", "Bugun havo ochiq boʻldi.", "Mijozlar 30 foizga koʻpaydi keyin.", "Pul har kuni kassadan oqib ketadi.", "Endi 25 foiz chegirma beramiz sizga."]
        let phrases = said.enumerated().map { i, text in
            Phrase(id: i + 1, source: 0, from: i * 5, to: i * 5 + 4, text: text, start: Double(i) * 6, end: Double(i) * 6 + 3, closes: true)
        }
        let wanted = Recipe.Drawings(often: 5, place: .beside, style: "aethera-blue")
        let drawn = VideoDrawing.plain(phrases, { _ in .uzbek }, most: 9, wanted, captions: true)
        #expect(!drawn.isEmpty && drawn.allSatisfy { $0.from >= 10 && $0.place == .beside && $0.style == "aethera-blue" })
        #expect(drawn.contains { $0.scene.kind == .number && $0.scene.number == "30" })
        #expect(drawn.allSatisfy { $0.scene.title.isEmpty && !$0.scene.name.isEmpty }, "the captions say it already")
        #expect(VideoDrawing.plain(phrases, { _ in .uzbek }, most: 9, wanted, captions: false).allSatisfy { !$0.scene.title.isEmpty })
        #expect(VideoDrawing.plain(phrases, { _ in .uzbek }, most: 1, wanted, captions: true).count == 1)
    }

    @Test("Every card of ours draws in a look that exists, a number of pictures that leaves the speaker on screen")
    func cards() {
        let drawing = StyleCard.all.filter { $0.recipe.draws != nil }
        #expect(drawing.count == StyleCard.drawn.count && drawing.allSatisfy { $0.group == .own })
        for card in drawing {
            guard let draws = card.recipe.draws else { continue }
            #expect(FilmStyle.named(draws.style) != nil, "\(card.id)")
            #expect((1...8).contains(draws.often) && draws.count(60) <= 8 && draws.count(5) == 1 && draws.count(9_000) == 24, "\(card.id)")
        }
    }

    @Test("The places of several drawings are settled together, before any is drawn: none is made longer than it is shown") @MainActor
    func shots() throws {
        let wanted = [(5, 14), (15, 19), (90, 95)].map { VideoDrawing(scene: FilmScene(title: "a"), source: 0, from: $0.0, to: $0.1, place: .beside, style: "atlas") }
        var edit = Self.edit
        edit.ratio = .tall
        let shots = VideoQueue.shots(wanted, edit, Self.context, name: "x")
        #expect(shots.map(\.insert.source) == [1, 2])
        #expect(shots.allSatisfy { $0.shot.size == CGSize(width: 1080, height: 1080) && $0.shot.over && $0.shot.start > 0 })
        #expect(shots[0].shot.speech.seconds < 4.6 && shots[1].shot.speech.seconds >= VideoInsert.shortest)
    }

    @Test("Titles that stood where a drawing comes go; the opening one and those elsewhere stay") @MainActor
    func cleared() throws {
        let titled = Self.edit.applying([.title(.init(text: "A", kind: .hook, anchor: .opening, seconds: 2)), .title(.init(text: "B", kind: .chapter, anchor: .source(0, 11), seconds: 2)),
                                         .title(.init(text: "C", kind: .chapter, anchor: .source(0, 18), seconds: 2))])
        let gone = VideoQueue.clearing(.init(source: 1, over: 0, from: 10, until: 14, style: "atlas"), titled)
        #expect(gone == [.removeTitle(try #require(titled.titles.first { $0.text == "B" }).id)])
    }
}
