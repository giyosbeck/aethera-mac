// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/parts/heads.ts, bodies.ts, curve.ts and figure.ts. See THIRD_PARTY_NOTICES.md.
import Foundation

/// The seven characters: a head on a body. Any of them can turn into any other (`VisiFigure.mixed`).
enum VisiCharacter: String, CaseIterable, Sendable, Identifiable {
    case sprout, lantern, warden, visitor, flame, keeper, sentinel

    var id: String { rawValue }
    var next: VisiCharacter {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var head: VisiHead {
        switch self {
        case .keeper: .small
        case .visitor: .capsule
        case .sprout: .big
        case .sentinel: .block
        case .lantern: .pebble
        case .flame: .drop
        case .warden: .dome
        }
    }

    var body: VisiBody {
        switch self {
        case .keeper: .mountain
        case .visitor, .sprout: .slight
        case .sentinel, .warden: .square
        case .lantern: .column
        case .flame: .taper
        }
    }

    /// How far above the chin the top of the body sits.
    var sink: Double {
        switch self {
        case .keeper: 0.045
        case .sprout: 0.035
        case .sentinel: 0.01
        case .visitor, .lantern, .flame, .warden: 0.03
        }
    }
}

/// A head's eyes: the right one's centre, its half sizes, the degrees its outer corner is lowered by, 0 an oval … 1 a pill,
/// and the share of a feeling's tilt it takes. The left eye mirrors it.
struct VisiEyes: Equatable, Sendable {
    var x, y, halfWide, halfTall, tilt, pill, swing: Double
}

/// A head drawn as a stretched circle: `mid` is the height of its widest point (−1 chin … 1 crown); `low` and `high` set
/// the curve below and above it — 2 is round, more is squarer, nearer 1 is pointed.
struct VisiHead: Equatable, Sendable {
    static let samples = 512
    /// Depth of every head as a share of its width.
    static let depth = 1.1

    var half, wide, mid, low, high, pivot: Double
    var eyes: VisiEyes

    private init(half: Double, wide: Double, mid: Double, low: Double, high: Double, pivot: Double,
                 eyes: (fx: Double, fy: Double, w: Double, h: Double, swing: Double)) {
        (self.half, self.wide, self.mid, self.low, self.high) = (half, wide, mid, low, high)
        self.pivot = pivot * half
        self.eyes = VisiEyes(x: eyes.fx * wide, y: eyes.fy * half, halfWide: eyes.w / 2, halfTall: eyes.h / 2, tilt: 0,
                             pill: 1, swing: eyes.swing)
    }

    static let small = VisiHead(half: 0.105, wide: 0.115, mid: -0.1, low: 2.1, high: 2, pivot: -0.24, eyes: (0.58, -0.15, 0.022, 0.022, 0))
    static let capsule = VisiHead(half: 0.19, wide: 0.105, mid: 0, low: 3.2, high: 3.2, pivot: -0.42, eyes: (0.5, 0.15, 0.052, 0.1, 0))
    static let big = VisiHead(half: 0.17, wide: 0.16, mid: -0.15, low: 2.3, high: 2.1, pivot: -0.41, eyes: (0.42, -0.05, 0.058, 0.062, 0))
    static let block = VisiHead(half: 0.12, wide: 0.125, mid: 0.6, low: 2.6, high: 2.95, pivot: -0.3, eyes: (0.49, 0.15, 0.052, 0.036, 0.5))
    static let pebble = VisiHead(half: 0.115, wide: 0.16, mid: -0.1, low: 1.9, high: 1.8, pivot: -0.26, eyes: (0.41, 0.05, 0.03, 0.052, 0))
    static let drop = VisiHead(half: 0.17, wide: 0.12, mid: -0.35, low: 2.2, high: 1.55, pivot: -0.42, eyes: (0.4, 0.05, 0.03, 0.052, 0))
    static let dome = VisiHead(half: 0.13, wide: 0.135, mid: -0.7, low: 5, high: 2, pivot: -0.35, eyes: (0.45, -0.15, 0.08, 0.08, 0))

    /// Half-widths at even heights from chin to crown; `fuller` squares the jaw.
    func widths(fuller: Double = 0) -> [Float] {
        (0..<Self.samples).map { i in
            let y = -1 + 2 * Double(i) / Double(Self.samples - 1)
            let below = y < mid
            let u = min(1, below ? (mid - y) / (mid + 1) : (y - mid) / (1 - mid))
            let n = below ? low + fuller : high
            return Float(wide * pow(max(0, 1 - pow(u, n)), 1 / n))
        }
    }
}

/// A body from a few points: depth below its top, then half-width there. The first is the neck.
struct VisiBody: Equatable, Sendable {
    static let span = 0.7

    var points: [[Double]]
    var neck: Double
    var shoulders = 1.0

    private init(_ points: [[Double]], neck: Double? = nil, shoulders: Double = 1) {
        self.points = points
        self.neck = neck ?? points[0][1]
        self.shoulders = shoulders
    }

    static let mountain = VisiBody([[0, 0.058], [0.025, 0.066], [0.07, 0.24], [0.14, 0.335], [0.3, 0.385], [0.7, 0.4]], shoulders: 0.9)
    static let column = VisiBody([[0, 0.06], [0.03, 0.13], [0.08, 0.165], [0.2, 0.175], [0.7, 0.18]], neck: 0.045)
    static let square = VisiBody([[0, 0.05], [0.03, 0.05], [0.05, 0.085], [0.085, 0.29], [0.125, 0.338], [0.3, 0.35], [0.7, 0.35]], neck: 0.047)
    static let slight = VisiBody([[0, 0.04], [0.04, 0.1], [0.12, 0.15], [0.6, 0.19]])
    static let taper = VisiBody([[0, 0.035], [0.05, 0.045], [0.1, 0.11], [0.2, 0.14], [0.45, 0.17], [0.7, 0.2]])

    /// Half-widths at even heights from the base to the top.
    func widths() -> [Double] {
        let n = VisiHead.samples
        let drawn = (0..<n).map { Self.curve(points, at: Self.span * (1 - Double($0) / Double(n - 1))) }
        let top = drawn[n - 1], widest = drawn.max()!
        return drawn.map { width in
            // The neck takes its own width, the shoulders keep theirs, and what lies between moves by its share.
            let moved = width + (neck - top) * (1 - min(1, max(0, (width - top) / (widest - top))))
            return neck + (moved - neck) * shoulders
        }
    }

    /// A uniform cubic B-spline guided by the points: it bends gradually, passes near them and never overshoots.
    private static func curve(_ points: [[Double]], at: Double) -> Double {
        let n = points.count
        let before = [2 * points[0][0] - points[1][0], points[1][1]]
        let after = [2 * points[n - 1][0] - points[n - 2][0], 2 * points[n - 1][1] - points[n - 2][1]]
        let guides = [before] + points + [after]
        func stretch(_ i: Int, _ axis: Int, _ t: Double) -> Double {
            let t2 = t * t, t3 = t2 * t
            let a = guides[i][axis], b = guides[i + 1][axis], c = guides[i + 2][axis], d = guides[i + 3][axis]
            let first = (1 - 3 * t + 3 * t2 - t3) * a, second = (4 - 6 * t2 + 3 * t3) * b
            let third = (1 + 3 * t + 3 * t2 - 3 * t3) * c
            return (first + second + third + t3 * d) / 6
        }
        if at <= stretch(0, 0, 0) { return stretch(0, 1, 0) }
        if at >= stretch(n - 2, 0, 1) { return stretch(n - 2, 1, 1) }
        var i = 0
        while i < n - 2, at > stretch(i + 1, 0, 0) { i += 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<32 {
            let mid = (low + high) / 2
            if stretch(i, 0, mid) < at { low = mid } else { high = mid }
        }
        return stretch(i, 1, (low + high) / 2)
    }
}

/// One head on one body as the numbers the shader and the engine read; two can be blended number by number.
struct VisiFigure: Equatable, Sendable {
    /// How far above the window's middle a bust's head sits, in units.
    static let headLift = 0.15
    static let ovalWide = 0.775
    static let inset = 0.19
    private static let places = 180

    var wide, half, pivot, depth: Double
    var eyes: VisiEyes
    /// The body in the head's frame.
    var top, base, neck, widest: Double
    /// Half-widths: the head chin to crown, the head with its fullest jaw, the body base to top.
    var head, full, body: [Float]
    /// How far the head turns to either side, in degrees: wide-set eyes turn less, or the far one is lost over the edge.
    var turn: Double
    /// How far towards the middle a sprout's root is drawn in at each place round the head (a pointed crown is narrow).
    var pulls: [Float]

    init(_ character: VisiCharacter) {
        let h = character.head, b = character.body, bodyWidths = b.widths()
        wide = h.wide
        half = h.half
        pivot = h.pivot
        depth = VisiHead.depth
        eyes = h.eyes
        // The body's top stays below the point the head turns about, where the neck ends.
        top = min(-h.half + character.sink, h.pivot)
        base = top - VisiBody.span
        neck = b.neck
        widest = bodyWidths.max()!
        head = h.widths()
        full = h.widths(fuller: 1.1)
        body = bodyWidths.map(Float.init)
        turn = 38
        pulls = []
        pulls = pullsAround()
        let round = asin(min(1, h.eyes.x / headWidth(at: h.eyes.y))) * 180 / .pi
        turn = min(38, 63 - round)
    }

    func mixed(_ o: VisiFigure, _ t: Double) -> VisiFigure {
        func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        func row(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { Float(m(Double($0), Double($1))) } }
        var out = self
        out.wide = m(wide, o.wide); out.half = m(half, o.half); out.pivot = m(pivot, o.pivot); out.depth = m(depth, o.depth)
        out.eyes = VisiEyes(x: m(eyes.x, o.eyes.x), y: m(eyes.y, o.eyes.y), halfWide: m(eyes.halfWide, o.eyes.halfWide),
                            halfTall: m(eyes.halfTall, o.eyes.halfTall), tilt: m(eyes.tilt, o.eyes.tilt),
                            pill: m(eyes.pill, o.eyes.pill), swing: m(eyes.swing, o.eyes.swing))
        out.top = m(top, o.top); out.base = m(base, o.base); out.neck = m(neck, o.neck); out.widest = m(widest, o.widest)
        out.head = row(head, o.head); out.full = row(full, o.full); out.body = row(body, o.body)
        out.turn = m(turn, o.turn)
        out.pulls = row(pulls, o.pulls)
        return out
    }

    private static func read(_ list: [Float], _ share: Double) -> Double {
        let at = min(1, max(0, share)) * Double(list.count - 1)
        let low = min(list.count - 2, Int(at))
        let a = Double(list[low]), b = Double(list[low + 1])
        return a + (b - a) * (at - Double(low))
    }

    func headWidth(at y: Double) -> Double { Self.read(head, (y + half) / (2 * half)) }

    private func pullsAround() -> [Float] {
        let ovalX = Self.ovalWide * wide, ovalY = half - Self.inset * half
        return (0...Self.places).map { k in
            let place = Double.pi * Double(k) / Double(Self.places)
            let x = sin(place) * ovalX, y = cos(place) * ovalY
            var inside = 0.0, outside = 4.0
            for _ in 0..<24 {
                let share = 0.5 * (inside + outside)
                if abs(y * share) <= half, x * share <= Self.read(head, (y * share + half) / (2 * half)) { inside = share } else { outside = share }
            }
            return Float(min(1, 0.88 * inside))
        }
    }

    /// How far a root at `place` (radians from the crown) is drawn in; 1 = not at all.
    func pull(at place: Double) -> Double {
        Self.read(pulls, abs(place - 2 * .pi * (place / (2 * .pi)).rounded()) / .pi)
    }

    /// The height of the outline above a point `x` off the middle line, on the upper half.
    func crown(at x: Double) -> Double {
        let n = head.count
        func height(_ i: Double) -> Double { -half + 2 * half * i / Double(n - 1) }
        for i in stride(from: n - 1, to: 0, by: -1) {
            let below = Double(head[i - 1]), here = Double(head[i])
            if below >= x {
                let span = below - here
                let t = span > 1e-6 ? (below - x) / span : 0
                return height(Double(i - 1) + min(1, max(0, t)))
            }
            if below < here { return height(Double(i)) }
        }
        return -half
    }

    /// The largest the eyes may be drawn, as a share of their resting size, slid `gaze` sideways: on the face and apart.
    func eyeRoom(gaze: Double) -> Double {
        let face = [eyes.y - eyes.halfTall, eyes.y, eyes.y + eyes.halfTall].map(headWidth).min()!
        return max(0.3, min((face - 0.008 - eyes.x - gaze) / eyes.halfWide, (eyes.x - 0.004) / eyes.halfWide))
    }

    /// The outline as the shader reads it: three rows of 16-bit shares — the head's half-widths squared, the same with
    /// its fullest jaw, the body's — and what a stored 1 stands for in the head rows and the body row.
    func outline() -> (values: [UInt16], headRange: Double, bodyRange: Double) {
        var headRange = 1e-6, bodyRange = 1e-6
        for i in head.indices {
            let h = Double(head[i]), f = Double(full[i])
            headRange = max(headRange, h * h, f * f)
            bodyRange = max(bodyRange, Double(body[i]))
        }
        func pack(_ v: Double) -> UInt16 { UInt16((min(max(v, 0), 1) * 65535).rounded()) }
        let rows = head.map { pack(Double($0) * Double($0) / headRange) } + full.map { pack(Double($0) * Double($0) / headRange) }
            + body.map { pack(Double($0) / bodyRange) }
        return (rows, headRange, bodyRange)
    }
}
