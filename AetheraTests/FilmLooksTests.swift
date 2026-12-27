@testable import Aethera
import AppKit
import Testing

/// What is drawn here and not collected: the living pictures, the backdrops, the ways words come in. Each is looked at on
/// the page that draws the films.
@MainActor
struct FilmLooksTests {
    private func stage(_ html: String?, _ change: (inout FilmPage) -> Void = { _ in }) async throws -> FilmStage {
        var scene = FilmScene(title: "One *two* three", say: "One two three")
        scene.html = html
        let size = CGSize(width: 540, height: 960)
        var page = FilmPage(scene: scene, style: try #require(FilmStyle.usual), language: .english, size: size, seconds: 6)
        change(&page)
        let stage = FilmStage(size: size)
        try await stage.load(page)
        return stage
    }

    @Test("Every living picture can be drawn, moves, and looks the same at a moment however one gets there")
    func acts() async throws {
        let stage = try await stage(FilmAct.all.map { "<act name=\"\($0.name)\"></act>" }.joined())
        defer { stage.close() }
        func look(_ t: Double) async throws -> [String] {
            try await stage.seek(t)
            return try #require(try await stage.run("return [...document.querySelectorAll('[data-act] svg')].map(e => e.innerHTML)") as? [String])
        }
        let (first, _, other, again) = (try await look(2.1), try await look(0.2), try await look(4.4), try await look(2.1))
        #expect(first.count == FilmAct.all.count && Set(first).count == first.count)
        for (i, act) in FilmAct.all.enumerated() where first.indices.contains(i) {
            #expect(first[i] == again[i], "\(act.name) depends on what was shown before")
            #expect(first[i] != other[i], "\(act.name) stands still")
            #expect(!first[i].contains("NaN"), "\(act.name)")
        }
        #expect(try await stage.run("return Object.keys(acts).length") as? Int == FilmAct.all.count)
    }

    @Test("Every look has its backdrop and its way in")
    func looks() async throws {
        let stage = try await stage(nil)
        defer { stage.close() }
        let grounds = Set(try #require(try await stage.run("return Object.keys(backdrops)") as? [String]))
        let ways = Set(try #require(try await stage.run("return [...document.styleSheets].flatMap(s => [...s.cssRules]).filter(r => r instanceof CSSKeyframesRule).map(r => r.name)") as? [String]))
        for style in FilmStyle.all {
            #expect(grounds.contains(style.backdrop), "\(style.id): \(style.backdrop)")
            #expect(ways.contains(style.motion), "\(style.id): \(style.motion)")
        }
    }

    @Test("Our backdrops draw without an error, tall and wide", arguments: [CGSize(width: 270, height: 480), CGSize(width: 480, height: 270)])
    func backdrops(_ size: CGSize) async throws {
        let stage = FilmStage(size: size)
        defer { stage.close() }
        for style in FilmStyle.all where style.group == .own {
            try await stage.load(FilmPage(scene: FilmSample.scene(style, .uzbek), style: style, language: .uzbek, size: size, seconds: 5, start: 40))
            try await stage.seek(3)
            #expect(try await stage.check().isEmpty, "\(style.id)")
        }
    }

    @Test("A word calls for its picture; a word that only begins like it doesn't", arguments: [
        ("Pul jimgina oqib ketadi", FilmLanguage.uzbek, "leak"), ("Pult stol ustida", .uzbek, nil), ("Pul koʻp emas", .uzbek, "coins"), ("Mijozlar bilan suhbat va savollar", .uzbek, "chat"), ("Oʼsish sekin boshlanadi", .uzbek, "plant"),
        ("Время идёт, а части не сходятся", .russian, nil), ("Это часто происходит", .russian, nil), ("Команда решает проблему", .russian, "crowd"),
        ("The window is open in winter", .english, nil), ("We win the prize", .english, "win"), ("Every step of the process is a step up", .english, "climb")
    ] as [(String, FilmLanguage, String?)])
    func fitting(_ text: String, _ language: FilmLanguage, _ name: String?) { #expect(FilmAct.fitting(text, language)?.name == name) }

    @Test("The script's picture is kept only if there is one of that name; scenes saved before there were any still open")
    func named() throws {
        func scene(_ json: String) throws -> FilmScene { try JSONDecoder().decode(FilmScene.self, from: Data(json.utf8)).tidy(.english) }
        #expect(try scene(#"{"kind":"title","title":"A","act":"Rocket"}"#).act == "rocket")
        #expect(try scene(#"{"kind":"title","title":"A","act":"explosion","icon":"bomb"}"#).act == nil)
        let old = try scene(#"{"id":"6F1B1C0E-5B0B-4B39-8E0D-0E7C9A9E2C11","kind":"statement","title":"A *b*","items":[],"bars":[],"icon":"store","say":"A b.","show":"a store"}"#)
        #expect(old.act == nil && old.icon == "store" && old.title == "A *b*")
    }

    @Test("The room the AI is told is the room there is", arguments: [true, false])
    func room(_ captions: Bool) async throws {
        var told = CGSize.zero
        let stage = try await stage("<h1>A</h1>") {
            $0.captions = captions
            told = $0.room.stage($0.size)
        }
        defer { stage.close() }
        let real = try #require(try await stage.run("const s = document.getElementById('stage'); return [s.clientWidth / u, s.clientHeight / u]") as? [Double])
        #expect(abs(real[0] - told.width) < 1 && abs(real[1] - told.height) < 1)
    }

    @Test("A drawing that fits keeps its size, with a stylesheet of its own too; one that doesn't is made smaller and the AI is told")
    func shrunk() async throws {
        let fits = try await stage("<style>.x { color: red }</style><h1 class=\"x\">A</h1>")
        defer { fits.close() }
        #expect(try await fits.run("return shrunk") as? Double == 1)
        let large = try await stage("<div style=\"height:calc(var(--u) * 260);width:calc(var(--u) * 20);flex:none\"><p>low</p></div>")
        defer { large.close() }
        #expect(try #require(try await large.run("return shrunk") as? Double) < 0.8)
        #expect(try await large.check().contains { $0.contains("smaller") })
    }
}
