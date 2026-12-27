import Foundation

/// A drawing wanted over some words of the footage, before it is made: what the AI answers, what a card adds by itself and
/// what a hand asks for are all this.
struct VideoDrawing: Equatable, Sendable {
    var scene: FilmScene
    let source: Int
    /// Indices of the source's words.
    var from: Int
    var to: Int
    var place = VideoInsert.Place.whole
    /// A `FilmStyle`'s id; nil: the one the video has already.
    var style: String?

    /// Before the first word and after the last one, in seconds of the footage.
    static let air = (before: 0.12, after: 0.35)
    static let usual = "aethera-night"

    // MARK: Without an AI

    /// The picture or the figure a sentence speaks of. `captions`: they say it already, so it isn't written twice.
    /// `whole`: a sentence that has neither is drawn as its own words.
    static func plain(_ phrase: Phrase, _ language: FilmLanguage, place: VideoInsert.Place = .whole, style: String? = nil, captions: Bool, whole: Bool = true) -> VideoDrawing? {
        var scene = FilmScene(title: FilmScene.short(phrase.text, words: 7), say: phrase.text)
        if let figure = FilmWriter.figure(in: phrase.text) {
            (scene.kind, scene.number, scene.unit) = (.number, figure.number, figure.unit)
        } else {
            scene.act = FilmAct.fitting(phrase.text, language)?.name
            guard whole || scene.act != nil else { return nil }
        }
        if captions, scene.kind == .number || scene.act != nil { scene.title = "" }
        return VideoDrawing(scene: scene.tidy(language), source: phrase.source, from: phrase.from, to: phrase.to, place: place, style: style)
    }

    /// Up to `most` sentences that call for a picture, not too close to each other and never the first one.
    static func plain(_ phrases: [Phrase], _ language: (Int) -> FilmLanguage, most: Int, _ wanted: Recipe.Drawings, captions: Bool) -> [VideoDrawing] {
        var used: Set<String> = [], last: Phrase?
        let all = phrases.dropFirst().compactMap { p -> VideoDrawing? in
            guard last.map({ $0.source != p.source || p.start - $0.end > 5 }) ?? true, p.to - p.from >= 2,
                  let one = plain(p, language(p.source), place: wanted.place, style: wanted.style, captions: captions, whole: false),
                  used.insert(one.scene.act ?? one.scene.number ?? "").inserted else { return nil }
            last = p
            return one
        }
        // Spread over the whole video, not all at its beginning.
        return all.count > most ? (0..<max(most, 0)).map { all[$0 * all.count / most] } : all
    }

    // MARK: Where and how long

    /// Its place in the edit; words too few for a picture take some of the next ones with them. nil: they are cut out.
    func insert(id: Int, in edit: VideoEdit, _ context: EditContext) -> VideoInsert? {
        guard let words = context.speech[source]?.words, words.indices.contains(from), words.indices.contains(to), from <= to,
              let footage = edit.source(source) else { return nil }
        var insert = VideoInsert(source: id, over: source, from: max(0, words[from].start - Self.air.before), until: min(footage.seconds, words[to].end + Self.air.after),
                                 place: place, style: style ?? edit.inserts?.last?.style ?? Self.usual,
                                 speed: edit.speed(of: source, at: words[from].start))
        guard edit.stretch(of: source, insert.from, insert.until) != nil else { return nil }
        for _ in 0..<10 {
            let missing = Self.least - (edit.room(for: insert).map { $0.upperBound - $0.lowerBound } ?? 0)
            guard missing > 0.01, insert.until < footage.seconds else { break }
            insert.until = min(footage.seconds, insert.until + max(0.3, missing))
        }
        insert.until = min(insert.until, insert.from + Self.longest * (insert.speed ?? 1))
        return edit.room(for: insert) == nil ? nil : insert
    }

    static let least = FilmMaker.shortest
    /// A picture that stays longer than this has nothing more to say.
    static let longest = 16.0

    /// The words said while it is on screen, counted from its first moment, and when each of its parts comes in.
    func speech(_ range: ClosedRange<Double>, _ edit: VideoEdit, _ context: EditContext) -> FilmSpeech {
        let words = CaptionLayout.spoken(edit, context).map(\.word).filter { $0.end > range.lowerBound && $0.start < range.upperBound }
            .map { SpokenWord(text: $0.text, start: max(0, $0.start - range.lowerBound), end: $0.end - range.lowerBound) }
        let seconds = ((range.upperBound - range.lowerBound) * 60).rounded(.up) / 60
        let sentences = words.indices.filter { $0 == 0 || Subtitles.endsSentence(words[$0 - 1].text) }.map { words[$0].start }
        let points = scene.html == nil && scene.show.isEmpty ? scene.points : []
        return FilmSpeech(samples: [], words: words, starts: points.isEmpty ? sentences : Self.times(points, words, seconds: seconds, first: scene.title.isEmpty ? 0.5 : 1.4), seconds: seconds)
    }

    /// When each point is said: at its first word that is heard, in their order. The ones that aren't heard share the time
    /// between their neighbours. The first one is there by `first` (an empty picture explains nothing), none before the title
    /// has landed or together with another, and the last one still has a while to be read.
    static func times(_ points: [String], _ words: [SpokenWord], seconds: Double, first: Double = 1.4) -> [Double] {
        func stems(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "ʻ" }.map(String.init).filter { $0.count > 3 || $0.allSatisfy(\.isNumber) }.map { String($0.prefix(5)) }
        }
        let said = words.map { (stems: stems($0.text), start: $0.start) }, end = max(0.4, seconds * 0.72)
        var at = 0, known = [(index: -1, time: 0.0)]
        for (index, point) in points.enumerated() {
            let wanted = stems(point)
            guard let i = said.indices.dropFirst(at).first(where: { said[$0].stems.contains(where: wanted.contains) }) else { continue }
            at = i + 1
            known.append((index, min(end, said[i].start)))
        }
        known.append((points.count, max(end * 1.2, known[known.count - 1].time)))
        let times = points.indices.map { i in
            let a = known.last { $0.index <= i }!, b = known.first { $0.index >= i }!
            return a.index == b.index ? a.time : a.time + (b.time - a.time) * Double(i - a.index) / Double(b.index - a.index)
        }
        return times.enumerated().reduce(into: []) { out, one in
            out.append(out.last.map { max(one.element, $0 + 0.35) } ?? min(max(one.element, first / 2), first))
        }
    }
}

extension FilmScene {
    /// What comes in one after another.
    var points: [String] {
        switch kind {
        case .list, .steps: items
        case .compare: [left, right].compactMap { $0.map { ([$0.title] + $0.items).joined(separator: " ") } }
        default: []
        }
    }
}
