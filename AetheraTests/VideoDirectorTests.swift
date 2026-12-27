import Foundation
import Testing
@testable import Aethera

/// What the AI answers and what becomes of it. No AI is called: the answers are written here.
struct VideoDirectorTests {
    /// Six sentences of five words, two seconds each.
    private static let context: EditContext = {
        let words = (0..<30).map { i in SpokenWord(text: i % 5 == 4 ? "end\(i)." : "word\(i)", start: Double(i) * 0.4, end: Double(i) * 0.4 + 0.35) }
        return EditContext(speech: [0: SpeechMap(words: words, language: "en")])
    }()
    private static let edit = VideoEdit(sources: [.init(id: 0, url: URL(fileURLWithPath: "/tmp/a.mov"), seconds: 12, width: 1920, height: 1080)])
    private static let phrases = Phrases.split(context, sources: [0])

    private func ops(_ json: String) throws -> [EditOp] {
        Director.ops(try #require(DirectorAnswer.read(json)), phrases: Self.phrases, edit: Self.edit, context: Self.context)
    }

    @Test("The transcript is split into its sentences, numbered from one")
    func phrases() { #expect(Self.phrases.map(\.id) == Array(1...6) && Self.phrases.allSatisfy { $0.to - $0.from == 4 && $0.closes }) }

    @Test("Phrase numbers become the exact words behind them")
    func cut() throws { #expect(try ops(#"{"cut":[[2,3]]}"#) == [.cutWords(source: 0, from: 5, to: 14)]) }

    @Test("One malformed field doesn't cost the others, and talk around the JSON is ignored")
    func forgiving() throws {
        let all = try ops(#"Here you go: {"cut":"all of it","speed":9,"frame":"3:7","hook":"Five things nobody told you","titles":[{"at":99,"kind":"chapter","text":"x"}]} Enjoy!"#)
        #expect(all.count == 2 && all[0] == .speed(2, clip: nil))
        guard case .title(let title) = all[1] else { Issue.record("no hook"); return }
        #expect(title.kind == .hook && title.text == "Five things nobody told you")
    }

    @Test("Key words are found by what was said, whatever the case and marks")
    func keywords() throws { #expect(try ops(#"{"keywords":[{"at":1,"words":["END4"]},{"at":2,"words":["never said"]}]}"#) == [.keyWords(source: 0, [4])]) }

    @Test("An answer that isn't an answer is an error, not an empty edit")
    func unreadable() async {
        let director = Director { _, _, _ in "I can't help with that." }
        await #expect(throws: Director.Failure.self) {
            _ = try await director.plan(brief: "", wanted: "", titles: [], edit: Self.edit, context: Self.context)
        }
    }

    @Test("A moment starts and ends with a sentence, has an allowed length, and the best ones share no words")
    func moments() async throws {
        let director = Director { _, _, _ in
            #"{"moments":[{"from":2,"to":3,"hook":"A","score":60},{"from":3,"to":4,"hook":"B","score":90},{"from":1,"to":1,"hook":"C","score":70},{"from":40,"to":50,"score":99}]}"#
        }
        let found = try await director.moments(3, seconds: 1.5...5, brief: "", wanted: "", edit: Self.edit, context: Self.context)
        #expect(found.map(\.hook) == ["C", "B"])
        #expect(found.allSatisfy { $0.words.from % 5 == 0 && $0.words.to % 5 == 4 })
    }
}

/// Videos made from nothing: the script, the timing, the pages the scenes are drawn on.
struct FilmTests {
    private func task(_ topic: String, _ language: FilmLanguage = .english) throws -> FilmOrder.Task {
        var order = FilmOrder()
        order.topic = topic
        order.language = language
        order.styles = ["line-explainer"]
        return try #require(order.tasks.first)
    }

    @Test("201 looks, each with its own id, a name in all three languages, letters that can be read on its paper")
    func styles() {
        #expect(FilmStyle.all.count == 201 && Set(FilmStyle.all.map(\.id)).count == 201)
        #expect(FilmStyle.usual?.id == "line-explainer" && FilmStyle.named("star-explainer") != nil)
        for style in FilmStyle.all {
            #expect(["en", "uz", "ru"].allSatisfy { !(style.title[$0] ?? "").isEmpty }, "\(style.id)")
            #expect(Self.contrast(style.ink, style.bg) >= 4.5, "\(style.id)")
            // Ours colour whole words with the accent; the brand's blue and red would fail on most grounds.
            if style.group == .own { #expect(Self.contrast(style.accent, style.bg) >= 4.5, "\(style.id)") }
        }
    }

    /// WCAG contrast of two #rrggbb colours.
    private static func contrast(_ a: String, _ b: String) -> Double {
        func light(_ hex: String) -> Double {
            let n = Int(hex.dropFirst(), radix: 16) ?? 0
            func part(_ shift: Int) -> Double {
                let c = Double((n >> shift) & 255) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("Every look's card has words of its own in every language", arguments: FilmLanguage.allCases)
    func samples(_ language: FilmLanguage) {
        for style in FilmStyle.all { #expect(!FilmSample.scene(style, language).drawn.title.isEmpty, "\(style.id)") }
    }

    @Test("Without an AI the person's own text is said word for word, sentence by sentence, figures shown big")
    func plain() throws {
        let film = FilmWriter.plain(try task("Coffee gives you no energy, it only hides how tired you are.\nHalf of it is still there after 5 hours, so the evening cup stays.\nThat is why the last cup belongs before noon."))
        #expect(film.scenes.map(\.kind) == [.title, .number, .end])
        #expect(film.scenes[1].number == "5" && film.scenes[1].say.hasPrefix("Half of it is still there after 5 hours"))
    }

    @Test("The AI's script: broken fields are left out, a picture without its parts is a statement, Uzbek letters are put right")
    func script() throws {
        let answer = #"```json\#n{"title":"Kofe","scenes":[{"kind":"chart","title":"Bo'sh","bars":"none","say":"Bu yo'q."},{"kind":"dance","title":7,"say":"Ha."},{"say":"","title":""}]}\#n```"#
        let film = try #require(FilmWriter.read(answer, try task("kofe", .uzbek)))
        #expect(film.scenes.count == 2 && film.scenes[0].drawn.kind == .statement && film.scenes[0].title == "Bo\u{02BB}sh")
        #expect(FilmWriter.read("sorry", try task("kofe")) == nil)
    }

    @Test("The words of a sentence fill its sound from the first to the last, in order")
    func timed() {
        let words = FilmVoice.timed("Tea, coffee and 25 cups", from: 1, to: 4)
        #expect(words.count == 5 && words[0].start == 1 && abs(words[4].end - 4) < 0.001)
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-9 })
        #expect(words[1].start > words[0].end, "a comma is a breath")
    }

    @Test("Without a voice a scene lasts as long as it takes to read, in whole frames")
    func silent() async throws {
        let speech = try await FilmVoice(.english, voiced: false).say("One two three four five six seven eight nine. Ten.", least: 2)
        #expect(speech.starts.count == 2 && speech.seconds > 4 && speech.samples.allSatisfy { $0 == 0 })
        #expect(abs(speech.seconds * 30 - (speech.seconds * 30).rounded()) < 1e-6 && speech.samples.count == Int((speech.seconds * FilmSpeech.rate).rounded()))
    }

    @Test("Named parts cover the film without a gap; one part alone is no bar") @MainActor
    func chapters() {
        var scenes = (0..<4).map { FilmScene(title: "\($0)") }
        scenes[1].chapter = "First"
        #expect(FilmMaker.chapters(scenes, [1, 2, 3, 4]).isEmpty)
        scenes[3].chapter = "Second"
        let parts = FilmMaker.chapters(scenes, [1, 2, 3, 4])
        #expect(parts.map(\.title) == ["First", "Second"] && parts.map(\.from) == [0, 6] && parts.map(\.to) == [6, 10])
    }

    @Test("Text from outside can't leave the page's data, and a drawing can't load anything or touch our script")
    func page() throws {
        let style = try #require(FilmStyle.usual)
        var scene = FilmScene(title: "</script><script>alert(1)</script>", say: "x")
        let html = FilmPage(scene: scene, style: style, language: .english, size: CGSize(width: 100, height: 100), seconds: 3).html
        #expect(!html.contains("alert(1)</script>") && html.contains("default-src 'none'"))
        scene.html = #"<script type="x">const words = 1</script><icon name="coffee" style="width:9px"></icon>"#
        let own = FilmPage.own(scene.html!)
        #expect(own.contains("(() => {") && own.contains("<svg") && !own.contains("<icon"))
    }

    @Test("A drawing comes out of an answer with fences or a whole page around it; words alone are no drawing")
    func fragment() throws {
        #expect(try FilmWriter.fragment("Sure!\n```html\n<h1>A</h1>\n```\nDone") == "<h1>A</h1>")
        #expect(try FilmWriter.fragment("<html><body class=x><p>B</p></body></html>") == "<p>B</p>")
        #expect(throws: (any Error).self) { try FilmWriter.fragment("I would draw a cup") }
    }

    @Test("The language is heard from the text", arguments: [("Почему небо голубое?", FilmLanguage.russian), ("Kofe sizga kuch bermaydi", .uzbek), ("Restoran egasi uchun kassa nima beradi", .uzbek),
                                                            ("Sotuvni oshirish", .uzbek), ("Why is the sky blue?", .english), ("How coffee works", .english), ("Three habits that save an hour a day", .english)])
    func language(_ text: String, _ language: FilmLanguage) { #expect(FilmLanguage.of(text) == language) }
}
