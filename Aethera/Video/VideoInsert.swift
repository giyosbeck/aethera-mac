import CoreGraphics
import Foundation

/// A picture Aethera draws over the footage while the voice goes on. It belongs to the words it explains: when they are cut
/// it goes with them, when they are said faster it is gone sooner.
struct VideoInsert: Codable, Equatable, Sendable, Identifiable {
    enum Place: String, Codable, CaseIterable, Sendable {
        /// In place of the footage.
        case whole
        /// A square over the speaker (beside them in a wide video).
        case beside
    }

    var id = UUID()
    /// The drawn scene, one of the edit's sources.
    var source: Int
    /// The footage it lies over, and the seconds of it.
    var over: Int
    var from: Double
    var until: Double
    var place = Place.whole
    /// A `FilmStyle`'s id.
    var style: String

    /// Gone before it is understood.
    static let shortest = 1.2
}

extension VideoInsert.Place {
    /// The part of the frame a drawing takes; a nearly square frame has no room for two.
    func area(in frame: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: frame)
        guard self == .beside else { return whole }
        if frame.height > frame.width * 1.3 { return CGRect(x: 0, y: frame.height - frame.width, width: frame.width, height: frame.width) }
        if frame.width > frame.height * 1.3 { return CGRect(x: frame.width - frame.height, y: 0, width: frame.height, height: frame.height) }
        return whole
    }
}

/// A drawing on the timeline.
struct ShownInsert: Equatable, Sendable {
    let insert: VideoInsert
    let range: ClosedRange<Double>
    /// It slides in and out; right after another drawing it is simply there.
    var enters = true
    var leaves = true

    /// 0: not there yet, 1: in its place.
    func presence(at time: Double) -> Double {
        func eased(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 3) }
        return min(enters ? eased((time - range.lowerBound) / 0.4) : 1, leaves ? eased((range.upperBound - time) / 0.3) : 1)
    }
}

extension VideoEdit {
    /// Where a stretch of a source is on the timeline: from the first moment of it still in the video to the last in a row.
    func stretch(of source: Int, _ from: Double, _ until: Double) -> ClosedRange<Double>? {
        var found: ClosedRange<Double>?, last = from
        for p in placed {
            let a = max(p.clip.start, from), b = min(p.clip.end, until)
            if p.clip.source == source, b - a > 0.02, a >= last - 0.001 {
                let start = p.at + (a - p.clip.start) / p.clip.speed, end = p.at + (b - p.clip.start) / p.clip.speed
                (found, last) = ((found?.lowerBound ?? start)...end, b)
            } else if found != nil {
                break
            }
        }
        return found
    }

    /// The opening line and the last words have the screen to themselves.
    private var free: ClosedRange<Double> {
        func ranges(_ kind: Title.Kind) -> [ClosedRange<Double>] { titles.filter { $0.kind == kind }.compactMap(range) }
        let from = ranges(.hook).map(\.upperBound).max() ?? 0, until = ranges(.end).map(\.lowerBound).min() ?? seconds
        return from...max(from, until)
    }

    /// When a drawing could be on screen; nil: its words are gone.
    func room(for insert: VideoInsert) -> ClosedRange<Double>? {
        guard let words = stretch(of: insert.over, insert.from, insert.until) else { return nil }
        let start = max(words.lowerBound, free.lowerBound), end = min(words.upperBound, free.upperBound)
        return end - start >= VideoInsert.shortest ? start...end : nil
    }

    /// The drawings one after another: each ends where its own film does, or where the next one begins.
    var shownInserts: [ShownInsert] {
        let all = (inserts ?? []).compactMap { i in room(for: i).map { (insert: i, range: $0) } }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        let shown = all.enumerated().compactMap { n, one -> ShownInsert? in
            let next = n + 1 < all.count ? all[n + 1].range.lowerBound : .infinity
            let end = min(one.range.upperBound, one.range.lowerBound + (source(one.insert.source)?.seconds ?? 0), next)
            return end - one.range.lowerBound >= VideoInsert.shortest ? ShownInsert(insert: one.insert, range: one.range.lowerBound...end) : nil
        }
        func joined(_ a: ShownInsert?, _ b: ShownInsert?) -> Bool {
            guard let a, let b else { return false }
            return a.insert.place == b.insert.place && b.range.lowerBound - a.range.upperBound < 0.15
        }
        return shown.enumerated().map { n, one in
            var one = one
            one.enters = !joined(n > 0 ? shown[n - 1] : nil, one)
            one.leaves = !joined(one, n + 1 < shown.count ? shown[n + 1] : nil)
            return one
        }
    }
}
