import Foundation

/// How spoken words look on the video, as data: a new style is a new line here, never new drawing code.
struct CaptionStyle: Equatable, Sendable, Identifiable {
    enum Motion: Sendable {
        /// The line stands still.
        case none
        /// The word being said takes the accent colour.
        case follow
        /// …and gets a plate of its own.
        case plate
        /// Words appear one by one and stay until the line ends.
        case build
    }

    enum Plate: Sendable { case none, glass, dark, light, accent }
    enum Face: Sendable { case sans, rounded, serif, mono, condensed }

    let name: String
    var face = Face.sans
    /// Weight 0…1 (0.4 regular, 0.7 bold, 1 black).
    var weight = 0.7
    /// Share of the frame's short side.
    var size = 0.062
    var words = 6
    var capitals = false
    var motion = Motion.none
    var plate = Plate.none
    var outline = 0.0
    var shadow = true
    /// The line pops in, a little larger for a moment.
    var pops = false
    /// Height of the middle of the text, 0 bottom … 1 top, in a tall frame and in a wide one.
    var tall = 0.33
    var wide = 0.12
    /// Black letters (on light plates).
    var ink = false

    var id: String { name }

    static let all: [CaptionStyle] = [
        CaptionStyle(name: "glass", weight: 0.7, size: 0.052, words: 4, plate: .glass, pops: true),
        CaptionStyle(name: "classic", weight: 0.55, size: 0.046, words: 8, plate: .dark, shadow: false, tall: 0.24, wide: 0.09),
        CaptionStyle(name: "bold", weight: 0.95, size: 0.088, words: 3, capitals: true, motion: .follow, outline: 0.1, pops: true),
        CaptionStyle(name: "marker", weight: 0.85, size: 0.07, words: 4, motion: .plate, outline: 0.06),
        CaptionStyle(name: "one", weight: 1, size: 0.12, words: 1, capitals: true, outline: 0.08, pops: true, tall: 0.34, wide: 0.24),
        CaptionStyle(name: "build", face: .rounded, weight: 0.8, size: 0.068, words: 6, motion: .build),
        CaptionStyle(name: "paper", face: .serif, weight: 0.55, size: 0.056, words: 5, plate: .light, shadow: false, ink: true),
        CaptionStyle(name: "news", face: .condensed, weight: 0.85, size: 0.06, words: 6, capitals: true, plate: .accent, shadow: false,
                     tall: 0.26, wide: 0.12),
        CaptionStyle(name: "terminal", face: .mono, weight: 0.6, size: 0.046, words: 5, motion: .build, plate: .dark, shadow: false),
        CaptionStyle(name: "quiet", weight: 0.45, size: 0.042, words: 7, tall: 0.24, wide: 0.08),
        CaptionStyle(name: "story", face: .serif, weight: 0.75, size: 0.074, words: 5, motion: .build, outline: 0.05),
        CaptionStyle(name: "tag", face: .rounded, weight: 0.8, size: 0.07, words: 2, plate: .accent, shadow: false, pops: true, tall: 0.31),
    ]

    /// White letters with little around them, or on clear glass, can't be read on a light drawing: they turn dark where the
    /// drawing fills the frame, and get a dark plate where half of the line stands on the footage.
    func on(light: Bool, alone: Bool = true) -> CaptionStyle {
        guard light, !ink, plate == .glass || plate == .none && outline < 0.06 else { return self }
        var style = self
        (style.shadow, style.outline) = (false, 0)
        if plate == .none, alone { style.ink = true } else { style.plate = .dark }
        return style
    }

    static func named(_ name: String) -> CaptionStyle { all.first { $0.name == name } ?? all[0] }
}

/// A line of captions on the timeline.
struct CaptionCue: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        let text: String
        let start: Double
        let end: Double
    }

    let start: Double
    let end: Double
    let words: [Word]
}

enum CaptionLayout {
    /// Silence this long ends a line.
    static let gap = 0.6
    /// A line stays this long when the next one leaves room, so it can be read.
    static let shortest = 0.7

    /// The words still in the edit, at their timeline seconds. A word is in when its middle is: a cut never leaves half.
    static func spoken(_ edit: VideoEdit, _ context: EditContext) -> [(key: String, word: CaptionCue.Word)] {
        edit.placed.flatMap { p -> [(key: String, word: CaptionCue.Word)] in
            guard let map = context.speech[p.clip.source] else { return [] }
            return map.words.enumerated().compactMap { i, w in
                let middle = (w.start + w.end) / 2
                guard middle >= p.clip.start, middle < p.clip.end else { return nil }
                let at = { (t: Double) in p.at + (min(max(t, p.clip.start), p.clip.end) - p.clip.start) / p.clip.speed }
                return ("\(p.clip.source):\(i)", .init(text: w.text, start: at(w.start), end: at(w.end)))
            }
        }
    }

    static func cues(_ edit: VideoEdit, _ context: EditContext) -> [CaptionCue] {
        guard let captions = edit.captions else { return [] }
        let style = CaptionStyle.named(captions.style)
        let said = spoken(edit, context)
        let shown = captions.words == .key ? said.filter { captions.key.contains($0.key) } : said
        var lines: [[CaptionCue.Word]] = []
        for (_, word) in shown {
            if let last = lines.last?.last, lines[lines.count - 1].count < style.words, word.start - last.end < gap,
               captions.words == .key || !Subtitles.endsSentence(last.text) {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        let hold = captions.words == .key ? 1.4 : shortest
        return lines.enumerated().map { i, line in
            let next = i + 1 < lines.count ? lines[i + 1][0].start : edit.seconds
            let end = min(max(line[line.count - 1].end + 0.1, line[0].start + hold), max(next, line[line.count - 1].start + 0.05))
            return CaptionCue(start: line[0].start, end: end, words: line)
        }
    }
}
