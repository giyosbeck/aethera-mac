import Foundation

extension DirectorAnswer {
    /// A picture over some phrases: a film's scene, and where it belongs.
    struct Draw: Decodable, Equatable, Sendable {
        var from: Int
        var to: Int
        var place: String?
        var scene: FilmScene

        private enum Key: String, CodingKey { case from, to, at, place }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            let first = try c.decodeIfPresent(Int.self, forKey: .from) ?? c.decode(Int.self, forKey: .at)
            (from, to) = (first, (try? c.decodeIfPresent(Int.self, forKey: .to)) ?? first)
            place = try? c.decodeIfPresent(String.self, forKey: .place)
            scene = try FilmScene(from: decoder)
        }
    }
}

extension Director {
    /// The part of the AI's instructions about drawings.
    static let drawingFields = """
    "draw": [{"from":phrase,"to":phrase,"place":"whole"|"beside","kind":"…","title":"…",…}] moving pictures the app draws over the \
    footage while the voice goes on. "whole" covers it, "beside" leaves the speaker the other half. A picture comes in with its first \
    phrase and goes after its last: 3 to 12 seconds, one thought, only words that are kept, never two over the same phrase. It explains \
    what is hard to picture from the words alone: a figure, a list, a comparison, how something works; not greetings or feelings.
    Its fields: "title": the words on it, always, at most 6, never the spoken sentence itself, *stars* around the one to three that carry it. \
    "kind": "statement" one thought, with "act", the moving picture that is exactly that thought: \(FilmAct.list); or with \
    "icon", one or two English words for the thing. "number": "number":"68","unit":"%". "list" or "steps": "items":["…"], two to five \
    of at most 4 words, in the order they are said. "compare": "left":{"title":"…","items":["…"]},"right":{…}. "chart": \
    "bars":[{"label":"…","value":12,"text":"12 %"}]. "quote": "text" is who said it. "show": only when none of these can show the \
    thought: in English, one object and what it does; it is then drawn specially, which takes longer.
    "drawLook": how the drawings look: \(looks).
    """

    /// Our own looks, which were made to stand beside footage.
    private static let looks = FilmStyle.all.filter { $0.group == .own }.map { "\"\($0.id)\"" }.joined(separator: "|")

    /// What the card wants drawn, in words.
    static func request(_ wanted: Recipe.Drawings?, _ edit: VideoEdit) -> String {
        if edit.sources.first?.scene != nil { return "Drawings: this video is drawn already, send no \"draw\".\n" }
        guard let wanted else { return "Drawings: none unless asked.\n" }
        return "Drawings: about \(wanted.count(edit.seconds)), \"\(wanted.place.rawValue)\", spread over the video, the speaker on screen between them. No other title at their phrases.\n"
    }

    static func drawings(_ a: DirectorAnswer, phrases: [Phrase], edit: VideoEdit, context: EditContext) -> [VideoDrawing] {
        guard edit.sources.first?.scene == nil else { return [] }
        let byID = Dictionary(phrases.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x }), style = a.drawLook.flatMap(FilmStyle.named)?.id
        return (a.draw ?? []).prefix(Recipe.Drawings.most).compactMap { d -> VideoDrawing? in
            guard let first = byID[d.from], let last = byID[max(d.from, d.to)], first.source == last.source else { return nil }
            var scene = d.scene
            scene.say = (context.speech[first.source]?.words[first.from...last.to] ?? []).map(\.text).joined(separator: " ")
            return VideoDrawing(scene: scene.tidy(language(first.source, context)), source: first.source, from: first.from, to: last.to,
                                place: d.place.flatMap(VideoInsert.Place.init) ?? .whole, style: style)
        }
        .sorted { ($0.source, $0.from) < ($1.source, $1.from) }
    }

    static func language(_ source: Int, _ context: EditContext) -> FilmLanguage {
        guard let map = context.speech[source] else { return .uzbek }
        return FilmLanguage(rawValue: map.language) ?? .of(map.words.prefix(40).map(\.text).joined(separator: " "))
    }
}
