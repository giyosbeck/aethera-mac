import CoreGraphics
import Foundation

/// A word as it was said, in the source's own seconds.
struct SpokenWord: Codable, Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// A whole edit as a value (docs/VIDEO-STUDIO.md): the live player and the saved file are both made from it, hand and AI
/// change it only through `EditOp`, and undo is an earlier value. Nothing in it is baked into media.
struct VideoEdit: Codable, Equatable, Sendable {
    /// A file the edit is cut from.
    struct Source: Codable, Equatable, Sendable, Identifiable {
        let id: Int
        var url: URL
        var seconds: Double
        var width: Double
        var height: Double
        var hasSound = true
        /// Drawn by Aethera itself: what is said and shown in it, so it can be drawn again.
        var scene: FilmScene?
        /// The language it was heard in: the words of the edit are counted in that transcript, whatever the setting is later.
        var heard: String?
    }

    /// One piece of a source on the timeline; pieces follow each other without gaps.
    struct Clip: Codable, Equatable, Sendable, Identifiable {
        var id = UUID()
        var source: Int
        /// Seconds of the source.
        var start: Double
        var end: Double
        var speed = 1.0
        var volume = 1.0

        /// Seconds on the timeline, whole sound samples: the picture, the voice and the captions then agree to the sample
        /// after any number of cuts.
        var length: Double { (max(0, end - start) / speed * VideoEdit.samples).rounded() / VideoEdit.samples }
    }

    enum Ratio: String, Codable, CaseIterable, Sendable, Identifiable {
        case wide = "16:9", tall = "9:16", feed = "4:5", square = "1:1"
        var id: Self { self }

        /// What is saved: the owner's 2K for wide video, 1080 across for the phone.
        var pixels: CGSize {
            switch self {
            case .wide: CGSize(width: 2560, height: 1440)
            case .tall: CGSize(width: 1080, height: 1920)
            case .feed: CGSize(width: 1080, height: 1350)
            case .square: CGSize(width: 1080, height: 1080)
            }
        }

        var framesPerSecond: Int32 { self == .wide ? 60 : 30 }
        var short: Double { min(pixels.width, pixels.height) }
    }

    /// How a source of another shape sits in the frame.
    enum Fit: String, Codable, CaseIterable, Sendable, Identifiable {
        /// Fills the frame, the sides are cut (around the face, when one is seen).
        case fill
        /// Whole picture on a blurred copy of itself.
        case blur
        /// Whole picture in the upper part, room for words under it.
        case card
        var id: Self { self }
    }

    struct Captions: Codable, Equatable, Sendable {
        enum Words: String, Codable, Sendable { case all, key }
        /// A `CaptionStyle`'s name.
        var style: String
        var words = Words.all
        /// Words worth showing alone when `words` is `.key`: "source:index".
        var key: Set<String> = []
        /// Height of the text's middle, 0 (bottom) … 1 (top); nil: the style's own.
        var height: Double?
    }

    struct Title: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable, CaseIterable, Sendable { case hook, chapter, name, number, end }
        /// Where it starts: words keep their title when something before them is cut.
        enum Anchor: Codable, Equatable, Sendable {
            case opening
            case source(Int, Double)
            case ending
        }

        var id = UUID()
        var text: String
        var detail: String?
        var kind = Kind.chapter
        var anchor = Anchor.opening
        var seconds = 3.0
    }

    struct FocusPoint: Codable, Equatable, Sendable {
        /// Seconds of the source.
        var time: Double
        /// 0 (left) … 1 (right).
        var x: Double
    }

    struct Music: Codable, Equatable, Sendable {
        var url: URL
        /// 0…1 while nobody speaks; under the voice it goes down by itself.
        var volume = 0.5
    }

    var sources: [Source]
    var clips: [Clip]
    var ratio = Ratio.wide
    var fit = Fit.fill
    /// Where the faces were seen per source: a tall frame cut from a wide picture is put around them, piece by piece.
    var focus: [Int: [FocusPoint]] = [:]
    var captions: Captions?
    var titles: [Title] = []
    /// Drawings over the footage; nil in edits made before there were any.
    var inserts: [VideoInsert]?
    /// A `VideoLook`'s name.
    var look = VideoLook.natural.name
    var music: Music?
    var progressBar = false
    var accent = VideoAccent.lapis

    init(sources: [Source]) {
        self.sources = sources
        clips = sources.map { Clip(source: $0.id, start: 0, end: $0.seconds) }
        if let first = sources.first, first.height > first.width { ratio = .tall }
    }
}

/// The colour of an edit's plates, highlighted words and progress bar.
enum VideoAccent: String, Codable, CaseIterable, Sendable, Identifiable {
    case lapis, amber, mint, coral, paper
    var id: Self { self }

    var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .lapis: (0.38, 0.55, 1.0)
        case .amber: (1.0, 0.78, 0.18)
        case .mint: (0.35, 0.92, 0.62)
        case .coral: (1.0, 0.47, 0.40)
        case .paper: (0.97, 0.95, 0.90)
        }
    }

    /// Black letters are read on it better than white ones.
    var isLight: Bool { self != .lapis }
}

// MARK: - Time

extension VideoEdit {
    /// The shortest piece worth keeping: two frames.
    static let shortest = 1.0 / 15
    /// Sound samples a second.
    static let samples = 48_000.0

    var seconds: Double { clips.reduce(0) { $0 + $1.length } }

    func source(_ id: Int) -> Source? { sources.first { $0.id == id } }

    /// Every piece with its start on the timeline.
    var placed: [(clip: Clip, at: Double)] {
        var at = 0.0
        return clips.map { clip in
            defer { at += clip.length }
            return (clip, at)
        }
    }

    /// The piece under a moment of the timeline, and that moment in its source.
    func under(_ time: Double) -> (index: Int, source: Double)? {
        for (i, p) in placed.enumerated() where time >= p.at && time < p.at + p.clip.length {
            return (i, p.clip.start + (time - p.at) * p.clip.speed)
        }
        return nil
    }

    /// Where a moment of a source is on the timeline; nil: it was cut out.
    func timeline(of time: Double, in source: Int) -> Double? {
        for p in placed where p.clip.source == source && time >= p.clip.start && time < p.clip.end {
            return p.at + (time - p.clip.start) / p.clip.speed
        }
        return nil
    }

    /// Middle of the crop for a piece: the usual place of the face in it, or the nearest time one was seen.
    func focus(of clip: Clip) -> Double {
        guard let points = focus[clip.source], !points.isEmpty else { return 0.5 }
        let inside = points.filter { $0.time >= clip.start && $0.time <= clip.end }.map(\.x).sorted()
        if !inside.isEmpty { return inside[inside.count / 2] }
        let middle = (clip.start + clip.end) / 2
        return points.min { abs($0.time - middle) < abs($1.time - middle) }?.x ?? 0.5
    }

    /// When a title is on screen; nil: the words it belongs to are gone.
    func range(of title: Title) -> ClosedRange<Double>? {
        let start: Double? = switch title.anchor {
        case .opening: 0
        case .ending: max(0, seconds - title.seconds)
        case .source(let id, let time): timeline(of: time, in: id)
        }
        guard let start, seconds > 0 else { return nil }
        return start...min(seconds, start + title.seconds)
    }
}
