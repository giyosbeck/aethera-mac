import Foundation

/// A kind of video one click away: a recipe the app carries out by itself, and a brief for the AI, which adds what needs
/// understanding (what to leave out, a title, chapters). Every card is something the renderer really does.
struct StyleCard: Identifiable, Sendable {
    enum Group: String, CaseIterable, Identifiable, Sendable {
        case own, talk, captions, long, podcast, lesson, product, life, film, news
        var id: Self { self }

        var title: String {
            switch self {
            case .own: String(localized: "With drawings")
            case .talk: String(localized: "Reels")
            case .captions: String(localized: "Captions")
            case .long: String(localized: "YouTube")
            case .podcast: String(localized: "Podcast")
            case .lesson: String(localized: "Lessons")
            case .product: String(localized: "Business")
            case .life: String(localized: "Life and travel")
            case .film: String(localized: "Film")
            case .news: String(localized: "News")
            }
        }
    }

    let id: String
    let group: Group
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let recipe: Recipe
    /// For the AI, in English: what makes this kind of video work.
    let brief: String

    init(_ id: String, _ group: Group, _ title: LocalizedStringResource, _ detail: LocalizedStringResource, _ recipe: Recipe, _ brief: String) {
        (self.id, self.group, self.title, self.detail, self.recipe, self.brief) = (id, group, title, detail, recipe, brief)
    }

    static func named(_ id: String) -> StyleCard? { id == words.id ? words : all.first { $0.id == id } }
}

/// What a card does to the footage, without any AI.
struct Recipe: Equatable, Sendable {
    /// nil: the footage's own shape.
    var ratio: VideoEdit.Ratio?
    /// nil: faces decide (a face fills a tall frame; a screen recording stays whole).
    var fit: VideoEdit.Fit?
    /// The longest silence left in; nil: nothing is cut.
    var pause: Double? = 0.5
    var fillers = true
    /// The owner's base speed.
    var speed = 1.1
    var captions: String?
    var words = VideoEdit.Captions.Words.all
    var look = "natural"
    var accent = VideoAccent.lapis
    var bar = false
    /// Titles the AI writes.
    var titles: Set<VideoEdit.Title.Kind> = []
    /// How long the result should be: from longer footage the AI picks the best part, or several.
    var length: ClosedRange<Double>?
    /// Seconds taken from the middle of every file: many short shots → one video.
    var each: Double?
    /// Pictures Aethera draws over the footage.
    var draws: Drawings?

    struct Drawings: Equatable, Sendable {
        /// About so many a minute.
        var often: Double
        var place = VideoInsert.Place.whole
        /// A `FilmStyle`'s id.
        var style: String

        /// However long the video and whatever the AI wants: each may cost a request.
        static let most = 24
        func count(_ seconds: Double) -> Int { min(Self.most, max(1, Int((seconds / 60 * often).rounded()))) }
    }

    var needsAI: Bool { !titles.isEmpty || length != nil || words == .key }

    /// `faces`: somebody was seen in the footage.
    func ops(for edit: VideoEdit, faces: Bool) -> [EditOp] {
        var ops: [EditOp] = []
        if let each {
            for clip in edit.clips where clip.end - clip.start > each {
                let middle = (clip.start + clip.end) / 2
                ops.append(.trimClip(clip.id, start: middle - each / 2, end: middle + each / 2))
            }
        }
        if let pause { ops.append(.cutPauses(longerThan: pause)) }
        if fillers, pause != nil { ops.append(.cutFillers) }
        if speed != 1 { ops.append(.speed(speed, clip: nil)) }
        let wide = edit.sources.contains { $0.width > $0.height }
        let shape = ratio ?? edit.ratio
        ops.append(.frame(shape, fit ?? (shape != .wide && wide && !faces ? .card : .fill)))
        ops.append(.look(look))
        ops.append(.accent(accent))
        if let captions { ops.append(.captions(style: captions, words: words)) }
        if bar { ops.append(.progressBar(true)) }
        return ops
    }
}
