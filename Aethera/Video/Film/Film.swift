import Foundation
import NaturalLanguage

/// A video made from nothing (docs/VIDEO-STUDIO.md, "Create"): what is said and what is drawn, scene by scene. Every
/// scene becomes a clip of its own, and the clips an ordinary `VideoEdit`, so everything the editor can do works on it.
struct Film: Codable, Equatable, Sendable {
    var title: String
    /// A `FilmStyle`'s id.
    var style: String
    var language: FilmLanguage
    var shape: VideoEdit.Ratio
    var voiced = true
    /// The AI draws every scene itself; otherwise the ready-made layouts are used.
    var drawnByAI = false
    /// The script as it was written; a scene changed later is in the edit's own sources.
    var scenes: [FilmScene]
}

/// The languages Aethera has a voice for.
enum FilmLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case uzbek = "uz", russian = "ru", english = "en"
    var id: Self { self }

    var spoken: SpokenLanguage {
        switch self {
        case .uzbek: .uzbek
        case .russian: .russian
        case .english: .english
        }
    }

    /// For the AI.
    var english: String {
        switch self {
        case .uzbek: "Uzbek (Latin letters, oʻ and gʻ with the letter ʻ)"
        case .russian: "Russian"
        case .english: "English"
        }
    }

    /// The language a text is written in: Russian letters, clear English, otherwise Uzbek (macOS can't name it: it says
    /// Turkish, Finnish…).
    static func of(_ text: String) -> FilmLanguage {
        if SpokenLanguage.detect(text) == .russian { return .russian }
        if UzbekText.sentences(text).contains(where: \.uzbek) { return .uzbek }
        let guess = NLLanguageRecognizer()
        guess.processString(text)
        return (guess.languageHypotheses(withMaximum: 5)[.english] ?? 0) > 0.5 ? .english : .uzbek
    }
}

/// One scene: a sentence or a few of the voice, and one picture that explains them.
struct FilmScene: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case title, statement, number, list, steps, compare, quote, chart, end }

    struct Side: Codable, Equatable, Sendable {
        var title = ""
        var items: [String] = []
    }

    struct Bar: Codable, Equatable, Sendable {
        var label = ""
        var value = 0.0
        /// As it is written over the bar; empty: the value itself.
        var text: String?
    }

    /// What the voice reads.
    var spoken: String { say.isEmpty ? name : say }
    /// Its title without the marks, or what it shows.
    var name: String {
        let shown = title.isEmpty ? [left, right].compactMap { $0?.title }.joined(separator: " – ") : title
        return (shown.isEmpty ? Self.short(say) : shown).replacingOccurrences(of: "*", with: "")
    }

    var id = UUID()
    var kind = Kind.statement
    /// The words on screen; *stars* mark the ones that carry it.
    var title = ""
    var text: String?
    var items: [String] = []
    var number: String?
    var unit: String?
    var left: Side?
    var right: Side?
    var bars: [Bar] = []
    /// A Lucide icon's name, or an ordinary English word for the thing.
    var icon: String?
    /// One of our living pictures (`FilmAct`), instead of the icon.
    var act: String?
    /// The name of a part of a longer film; the scenes after it belong to it.
    var chapter: String?
    /// What the voice says.
    var say = ""
    /// What to draw, in words, for the AI that draws.
    var show = ""
    /// The scene's own drawing (HTML inside `#stage`); nil: the ready-made layout of its kind.
    var html: String?

    init(kind: Kind = .statement, title: String = "", say: String = "") {
        (self.kind, self.title, self.say) = (kind, title, say)
    }

    private enum Key: String, CodingKey {
        case id, kind, title, text, items, number, unit, left, right, bars, icon, act, chapter, say, show, html
    }

    /// Field by field: the AI writes scenes, and one malformed field doesn't cost the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func get<T: Decodable>(_ key: Key, _ type: T.Type = T.self) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        func words(_ key: Key) -> String? { get(key, String.self) ?? get(key, Double.self).map { $0.formatted(.number.grouping(.never)) } }
        id = get(.id) ?? UUID()
        kind = get(.kind, String.self).flatMap(Kind.init) ?? .statement
        (title, text, items) = (words(.title) ?? "", words(.text), get(.items) ?? [])
        (number, unit) = (words(.number), words(.unit))
        (left, right, bars) = (get(.left), get(.right), get(.bars) ?? [])
        (icon, act, chapter, say, show, html) = (get(.icon), get(.act), get(.chapter), get(.say) ?? "", get(.show) ?? "", get(.html))
    }

    /// A kind whose own fields are missing would be an empty picture: it is shown as a plain statement.
    var drawn: FilmScene {
        let whole: Bool = switch kind {
        case .number: !(number ?? "").isEmpty
        case .list, .steps: !items.isEmpty
        case .compare: left != nil && right != nil
        case .chart: bars.count > 1
        default: true
        }
        var out = self
        if !whole { out.kind = .statement }
        if out.title.isEmpty, out.kind == .statement, out.act == nil { out.title = Self.short(say) }
        return out
    }

    /// The beginning of a sentence, for a title nobody wrote.
    static func short(_ text: String, words most: Int = 9) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        let first = words.prefix(most).joined(separator: " ")
        return words.count > most ? first.trimmingCharacters(in: .punctuationCharacters) + "…" : first
    }
}

/// What the person asked for on the Create side: a topic or a whole text, a style, a length.
struct FilmOrder: Equatable, Sendable {
    enum Length: String, CaseIterable, Identifiable, Sendable {
        case half, one, three, five
        var id: Self { self }

        var seconds: Int {
            switch self {
            case .half: 30
            case .one: 60
            case .three: 180
            case .five: 300
            }
        }
    }

    var topic = ""
    /// `FilmStyle` ids, in the order they were picked: one film in each.
    var styles: [String] = []
    var length = Length.one
    var shape = VideoEdit.Ratio.tall
    /// nil: the language of the text.
    var language: FilmLanguage?
    var voiced = true
    var captions = true
    /// The AI draws every scene itself; off: ready-made layouts, quicker and cheaper.
    var drawnByAI = true
    var music: URL?

    var words: String { topic.trimmingCharacters(in: .whitespacesAndNewlines) }
    var ready: Bool { !words.isEmpty }

    /// How often the AI is asked, roughly: the script once for all looks, then a drawing for every scene of each.
    var requests: Int { 1 + (drawnByAI ? max(1, styles.count) * FilmWriter.scenes(length.seconds) : 0) }

    /// One film to make.
    struct Task: Sendable {
        /// Films of one order share their script.
        let order: UUID
        let topic: String
        let style: FilmStyle
        let seconds: Int
        let shape: VideoEdit.Ratio
        let language: FilmLanguage
        let voiced: Bool
        let captions: Bool
        let drawnByAI: Bool
        let music: URL?
    }

    var tasks: [Task] {
        guard ready else { return [] }
        let chosen = styles.compactMap(FilmStyle.named), order = UUID()
        return (chosen.isEmpty ? [FilmStyle.usual].compactMap(\.self) : chosen).map {
            Task(order: order, topic: words, style: $0, seconds: length.seconds, shape: shape, language: language ?? .of(words), voiced: voiced,
                 captions: voiced && captions, drawnByAI: drawnByAI, music: music)
        }
    }
}
