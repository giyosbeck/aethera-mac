import Foundation

/// The only way an edit changes: a button, a style card and the AI all produce these, so whatever the AI can do can also
/// be done by hand, seen in the log and taken back.
enum EditOp: Equatable, Sendable {
    /// Silences longer than this many seconds go, with the air around speech left in.
    case cutPauses(longerThan: Double)
    /// "Um", "eee" and the like.
    case cutFillers
    /// Words `from...to` of a source (indices of its `SpeechMap`), said twice or not worth keeping.
    case cutWords(source: Int, from: Int, to: Int)
    /// Only these stretches of words stay, in this order: a Reel out of a long talk.
    case keepWords([WordRange])
    /// Words cut out earlier come back, at their place.
    case restoreWords(source: Int, from: Int, to: Int)
    /// A stretch of the timeline.
    case cutTime(from: Double, to: Double)
    case split(at: Double)
    case removeClip(UUID)
    case moveClip(UUID, to: Int)
    /// New source seconds for one piece.
    case trimClip(UUID, start: Double, end: Double)
    /// nil: every piece.
    case speed(Double, clip: UUID?)
    case clipVolume(Double, clip: UUID?)
    case frame(VideoEdit.Ratio, VideoEdit.Fit?)
    case fit(VideoEdit.Fit)
    /// The name of a `CaptionStyle`; nil: no captions.
    case captions(style: String?, words: VideoEdit.Captions.Words?)
    /// The words worth showing when captions show key words only.
    case keyWords(source: Int, [Int])
    case title(VideoEdit.Title)
    case removeTitle(UUID)
    case look(String)
    case accent(VideoAccent)
    case music(URL?, volume: Double)
    case progressBar(Bool)
    /// A scene drawn anew takes the place of a piece.
    case scene(VideoEdit.Source, clip: UUID)
    /// A drawing comes over the footage, in place of the one that was there.
    case insert(VideoEdit.Source, VideoInsert)
    case removeInsert(UUID)

    struct WordRange: Codable, Equatable, Sendable {
        var source: Int
        var from: Int
        var to: Int
    }
}

/// What an operation needs besides the edit: what was said in every source.
struct EditContext: Sendable {
    var speech: [Int: SpeechMap] = [:]
}

extension VideoEdit {
    static let speeds = 0.25...4.0

    /// The edit after one operation. Out-of-range values are clamped and unknown names or pieces change nothing, so a
    /// wrong answer of the AI can never break an edit.
    func applying(_ op: EditOp, _ context: EditContext = .init()) -> VideoEdit {
        var e = self
        switch op {
        case .cutPauses(let pause): e.clips = cutting(silences(longerThan: max(0.3, pause), context))
        case .cutFillers: e.clips = cutting(fillers(context))
        case .cutWords(let source, let from, let to):
            guard let range = words(source, from, to, context) else { return self }
            e.clips = cutting([source: [range]])
        case .keepWords(let ranges):
            let kept = ranges.compactMap { r in words(r.source, r.from, r.to, context).map { (r.source, $0) } }
            guard !kept.isEmpty else { return self }
            e.clips = kept.flatMap { keeping($0.0, $0.1) }
        case .restoreWords(let source, let from, let to):
            guard let range = words(source, from, to, context) else { return self }
            e.clips = restoring(source, range)
        case .cutTime(let from, let to): e.clips = cuttingTime(from, to)
        case .split(let at): e.clips = splitting(at)
        case .removeClip(let id): e.clips.removeAll { $0.id == id }
        case .moveClip(let id, let to):
            guard let i = clips.firstIndex(where: { $0.id == id }) else { return self }
            let clip = e.clips.remove(at: i)
            e.clips.insert(clip, at: min(max(0, to), e.clips.count))
        case .trimClip(let id, let start, let end): e.clips = trimming(id, start, end)
        case .speed(let s, let id):
            e.clips = changing(id) { $0.speed = min(max(s, Self.speeds.lowerBound), Self.speeds.upperBound) }
        case .clipVolume(let v, let id): e.clips = changing(id) { $0.volume = min(max(v, 0), 1) }
        case .frame(let ratio, let fit):
            e.ratio = ratio
            e.fit = fit ?? self.fit
        case .fit(let fit): e.fit = fit
        case .captions(let style, let words): e.captions = captioned(style, words)
        case .keyWords(let source, let indices):
            guard let count = context.speech[source]?.words.count else { return self }
            var c = captions ?? Captions(style: CaptionStyle.all[0].name)
            c.words = .key
            c.key.formUnion(indices.filter { $0 >= 0 && $0 < count }.map { "\(source):\($0)" })
            e.captions = c
        case .title(let title):
            guard !title.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return self }
            var t = title
            t.seconds = min(max(t.seconds, 0.8), 20)
            e.titles = titles.filter { $0.id != t.id } + [t]
        case .removeTitle(let id): e.titles.removeAll { $0.id == id }
        case .look(let name):
            guard VideoLook.all.contains(where: { $0.name == name }) else { return self }
            e.look = name
        case .accent(let accent): e.accent = accent
        case .music(let url, let volume): e.music = url.map { Music(url: $0, volume: min(max(volume, 0), 1)) }
        case .progressBar(let on): e.progressBar = on
        case .scene(let source, let clip): e = replacing(clip, with: source)
        case .insert(let source, let insert): e = laying(insert, source)
        case .removeInsert(let id): e.inserts = inserts?.filter { $0.id != id }
        }
        // An edit never becomes nothing: the last piece stays (undo is one press away, an empty player is a dead end).
        return e.clips.isEmpty ? self : e
    }

    func applying(_ ops: [EditOp], _ context: EditContext = .init()) -> VideoEdit {
        ops.reduce(self) { $0.applying($1, context) }
    }

    /// The old drawing stays among the sources: undo shows it again.
    private func replacing(_ clip: UUID, with new: Source) -> VideoEdit {
        guard let i = clips.firstIndex(where: { $0.id == clip }), source(new.id) == nil else { return self }
        var e = self
        let old = clips[i]
        e.sources.append(new)
        e.clips[i] = Clip(source: new.id, start: 0, end: new.seconds, speed: old.speed, volume: old.volume)
        e.titles = titles.map { title in
            guard case .source(old.source, let time) = title.anchor, time >= old.start, time < old.end else { return title }
            var t = title
            t.anchor = .source(new.id, min(time - old.start, new.seconds * 0.8))
            return t
        }
        return e
    }

    private func laying(_ insert: VideoInsert, _ drawn: Source) -> VideoEdit {
        guard source(drawn.id) == nil, insert.source == drawn.id, source(insert.over) != nil, insert.until > insert.from else { return self }
        var e = self
        e.sources.append(drawn)
        e.inserts = (inserts ?? []).filter { old in
            let common = min(old.until, insert.until) - max(old.from, insert.from)
            return old.over != insert.over || common < min(old.until - old.from, insert.until - insert.from) / 2
        } + [insert]
        return e
    }

    // MARK: Cutting

    /// The pieces with stretches of their sources taken out.
    private func cutting(_ holes: [Int: [ClosedRange<Double>]]) -> [Clip] {
        clips.flatMap { clip -> [Clip] in
            let inside = (holes[clip.source] ?? []).filter { $0.upperBound > clip.start && $0.lowerBound < clip.end }
                .sorted { $0.lowerBound < $1.lowerBound }
            guard !inside.isEmpty else { return [clip] }
            var parts: [Clip] = [], at = clip.start
            for hole in inside {
                if hole.lowerBound - at >= Self.shortest { parts.append(clip.part(at, hole.lowerBound)) }
                at = max(at, hole.upperBound)
            }
            if clip.end - at >= Self.shortest { parts.append(clip.part(at, clip.end)) }
            return parts
        }
    }

    private func silences(longerThan pause: Double, _ context: EditContext) -> [Int: [ClosedRange<Double>]] {
        Dictionary(uniqueKeysWithValues: sources.compactMap { s in
            context.speech[s.id].map { (s.id, $0.pauses(longerThan: pause, seconds: s.seconds)) }
        })
    }

    private func fillers(_ context: EditContext) -> [Int: [ClosedRange<Double>]] {
        Dictionary(uniqueKeysWithValues: sources.compactMap { s in
            context.speech[s.id].map { map in
                (s.id, map.words.indices.filter { SpeechMap.fillers.contains(SpeechMap.bare(map.words[$0].text)) }
                    .compactMap { map.range(ofWords: $0, $0, seconds: s.seconds) })
            }
        })
    }

    private func words(_ source: Int, _ from: Int, _ to: Int, _ context: EditContext) -> ClosedRange<Double>? {
        guard let s = self.source(source), let map = context.speech[source] else { return nil }
        return map.range(ofWords: max(0, from), min(to, map.words.count - 1), seconds: s.seconds)
    }

    /// What there is of a stretch, in the source's order, with its cuts and speed; a stretch that was cut out comes whole.
    private func keeping(_ source: Int, _ range: ClosedRange<Double>) -> [Clip] {
        let there = clips.filter { $0.source == source }
        let parts = there.sorted { $0.start < $1.start }.compactMap { clip -> Clip? in
            let part = clip.part(max(clip.start, range.lowerBound), min(clip.end, range.upperBound))
            return part.end > part.start && part.length >= Self.shortest ? part : nil
        }
        return parts.isEmpty ? [Clip(source: source, start: range.lowerBound, end: range.upperBound, speed: there.first?.speed ?? 1)] : parts
    }

    /// The part of the stretch that isn't there goes before the first piece that comes later in the same source.
    private func restoring(_ source: Int, _ range: ClosedRange<Double>) -> [Clip] {
        let there = clips.filter { $0.source == source && $0.end > range.lowerBound && $0.start < range.upperBound }
        var missing: [(Double, Double)] = [], at = range.lowerBound
        for clip in there.sorted(by: { $0.start < $1.start }) {
            if clip.start - at >= Self.shortest { missing.append((at, clip.start)) }
            at = max(at, clip.end)
        }
        if range.upperBound - at >= Self.shortest { missing.append((at, range.upperBound)) }
        return missing.reduce(clips) { list, gap in
            let like = list.last { $0.source == source } ?? list[list.count - 1]
            var new = like.part(gap.0, gap.1)
            new.source = source
            let place = list.firstIndex { $0.source == source && $0.start >= gap.1 - 0.001 }
                ?? list.lastIndex { $0.source == source }.map { $0 + 1 } ?? list.count
            return Array(list[..<place]) + [new] + Array(list[place...])
        }
    }

    private func cuttingTime(_ from: Double, _ to: Double) -> [Clip] {
        guard to - from >= Self.shortest else { return clips }
        return placed.flatMap { p -> [Clip] in
            let a = max(from, p.at) - p.at, b = min(to, p.at + p.clip.length) - p.at
            guard b > a else { return [p.clip] }
            let cut = [p.clip.part(p.clip.start, p.clip.start + a * p.clip.speed),
                       p.clip.part(p.clip.start + b * p.clip.speed, p.clip.end)]
            return cut.filter { $0.length >= Self.shortest }
        }
    }

    private func splitting(_ time: Double) -> [Clip] {
        guard let under = under(time) else { return clips }
        let clip = clips[under.index]
        let parts = [clip.part(clip.start, under.source), clip.part(under.source, clip.end)]
        guard parts.allSatisfy({ $0.length >= Self.shortest }) else { return clips }
        return Array(clips[..<under.index]) + parts + Array(clips[(under.index + 1)...])
    }

    private func trimming(_ id: UUID, _ start: Double, _ end: Double) -> [Clip] {
        clips.map { clip in
            guard clip.id == id, let source = source(clip.source) else { return clip }
            let a = min(max(0, start), source.seconds), b = min(max(0, end), source.seconds)
            guard b - a >= Self.shortest * clip.speed else { return clip }
            var c = clip
            (c.start, c.end) = (a, b)
            return c
        }
    }

    private func changing(_ id: UUID?, _ change: (inout Clip) -> Void) -> [Clip] {
        clips.map { clip in
            guard id == nil || clip.id == id else { return clip }
            var c = clip
            change(&c)
            return c
        }
    }

    private func captioned(_ style: String?, _ words: Captions.Words?) -> Captions? {
        guard let style else { return nil }
        guard CaptionStyle.all.contains(where: { $0.name == style }) else { return captions }
        var c = captions ?? Captions(style: style)
        c.style = style
        c.words = words ?? c.words
        // Drawn scenes leave the band above the phone's own buttons free for them.
        if captions == nil, ratio != .wide, sources.first?.scene != nil { c.height = 0.24 }
        return c
    }
}

private extension VideoEdit.Clip {
    /// The same piece between other source seconds, as a piece of its own.
    func part(_ from: Double, _ to: Double) -> Self {
        var c = self
        c.id = UUID()
        (c.start, c.end) = (from, to)
        return c
    }
}

/// Undo and redo for the hand and the AI alike: earlier values with a line saying what was done.
struct EditHistory: Equatable, Sendable {
    struct Step: Equatable, Sendable, Identifiable {
        let id = UUID()
        let edit: VideoEdit
        let line: String
        var byAI = false
    }

    private(set) var steps: [Step]
    private(set) var at = 0
    static let limit = 200

    init(_ edit: VideoEdit, line: String = "") { steps = [Step(edit: edit, line: line)] }

    var edit: VideoEdit { steps[at].edit }
    var canUndo: Bool { at > 0 }
    var canRedo: Bool { at < steps.count - 1 }

    /// A step that changed nothing isn't one.
    mutating func add(_ edit: VideoEdit, line: String, byAI: Bool = false) {
        guard edit != self.edit else { return }
        steps = Array(steps[...at]) + [Step(edit: edit, line: line, byAI: byAI)]
        if steps.count > Self.limit { steps.removeFirst(steps.count - Self.limit) }
        at = steps.count - 1
    }

    /// Something found out about the footage, true for every step.
    mutating func learn(_ change: (inout VideoEdit) -> Void) {
        steps = steps.map { step in
            var edit = step.edit
            change(&edit)
            return Step(edit: edit, line: step.line, byAI: step.byAI)
        }
    }

    mutating func undo() { if canUndo { at -= 1 } }
    mutating func redo() { if canRedo { at += 1 } }
    /// Back (or forward) to a line of the log.
    mutating func go(to id: UUID) { if let i = steps.firstIndex(where: { $0.id == id }) { at = i } }
}
