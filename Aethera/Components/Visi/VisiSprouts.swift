// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/sprouts.ts. See THIRD_PARTY_NOTICES.md.
import Foundation

/// What grows out of the head — startled spikes, an angry row of flames, deflated drops: one pool of strokes every
/// feeling shares, each riding to its new place on its own loose spring.
struct VisiSprouts: Sendable {
    static let count = 13
    /// The size of head the feelings' lengths were set on.
    private static let headSize = 0.155

    private struct Blob: Sendable {
        var place = 0.0, placeSpeed = 0.0, aim = 0.0, aimSpeed = 0.0, length = 0.0, lengthSpeed = 0.0, root = 0.0, tip = 0.0
    }
    private struct Wanted { var place, aim, length, root, tip: Double }
    /// The oval the roots sit on.
    private struct Oval {
        var top, x, y, middle, inset: Double

        init(_ f: VisiFigure, wide: Double, tall: Double) {
            top = f.pivot + (f.half - f.pivot) * tall
            let bottom = f.pivot - (f.half + f.pivot) * tall
            inset = VisiFigure.inset * f.half
            x = VisiFigure.ovalWide * f.wide * wide
            y = 0.5 * (top - bottom) - inset
            middle = 0.5 * (top + bottom)
        }

        func root(_ f: VisiFigure, _ place: Double) -> VisiVec {
            let pull = f.pull(at: place)
            return VisiVec(x: sin(place) * x * pull, y: middle + cos(place) * y * pull)
        }
    }

    private var blobs = [Blob](repeating: Blob(), count: count)

    private static func smooth(_ from: Double, _ to: Double, _ v: Double) -> Double {
        let t = min(1, max(0, (v - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }
    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    private static func fract(_ v: Double) -> Double { v - v.rounded(.down) }
    private static func hash(_ a: Double, _ b: Double) -> Double { fract(sin(a * 127.1 + b * 311.7) * 43758.5453) }
    /// JavaScript rounds a half up; Swift's default goes away from zero.
    private static func wrapped(_ angle: Double) -> Double { angle - 2 * .pi * (angle / (2 * .pi) + 0.5).rounded(.down) }
    private static func size(_ f: VisiFigure) -> Double { (f.wide * f.half).squareRoot() / headSize }

    /// The place round the head whose root is `x` off the middle line, on the upper half.
    private static func place(above x: Double, _ f: VisiFigure, _ oval: Oval) -> Double {
        let plain = asin(max(-0.99, min(0.99, x / oval.x)))
        if f.pull(at: plain) >= 1 { return plain }
        var low = 0.0, high = Double.pi / 2
        for _ in 0..<20 {
            let middle = 0.5 * (low + high)
            if oval.root(f, middle).x < abs(x) { low = middle } else { high = middle }
        }
        return (x > 0 ? 1 : x < 0 ? -1 : 0) * 0.5 * (low + high)
    }

    /// Angry's row: spikes straight up across the top of the head, tips on one level line, flickering.
    private static func row(_ to: VisiFeeling, _ clock: Double, _ f: VisiFigure, wide: Double, tall: Double, out: Double) -> [Wanted] {
        let count = max(1, to[.sproutCount].rounded())
        let oval = Oval(f, wide: wide, tall: tall), size = size(f), half = f.wide * wide
        let reach = min(to[.sproutSpread] * half, 0.97 * oval.root(f, .pi / 2).x * count / max(count - 1, 1))
        let pitch = 2 * reach / count, beat = clock * to[.sproutBeat]
        return (0..<Int(count)).map { k in
            let n = Double(k) - 0.5 * (count - 1)
            let x = n * pitch
            let place = place(above: x, f, oval)
            let rootY = oval.root(f, place).y
            let skin = f.pivot + (f.crown(at: abs(x) / wide) - f.pivot) * tall
            let flare = 0.5 + 0.5 * sin(beat * 0.6 - abs(n) * 0.9)
            let flick = 0.5 * flare * flare * flare + 0.3 * sin(beat * 1.3 + n * 2.4) + 0.2 * sin(beat * 2.9 + n * 5.1)
            let high = to[.sproutTall] * size * (1 + flick)
            let tipY = skin + min(max(oval.top + high - skin, 0), 3 * high) * out
            let length = max(tipY - rootY, 0)
            let root = min(to[.sproutFat] * size, 0.48 * pitch) * min(length / max(tipY - skin, 0.004), 4)
            return Wanted(place: place, aim: -place + 0.1 * sin(beat * 0.5 + n * 1.7), length: length, root: root, tip: 0)
        }
    }

    /// A fan round one point on the head, quivering evenly or jerking at odd moments.
    private static func fan(_ to: VisiFeeling, _ clock: Double, _ f: VisiFigure, out: Double) -> [Wanted] {
        let count = max(1, min(Double(Self.count), to[.sproutCount].rounded()))
        let beat = clock * to[.sproutBeat], size = size(f), slim = pow(out, 0.75), jolt = to[.sproutJolt], droop = to[.sproutDroop]
        return (0..<Int(count)).map { k in
            let n = Double(k) - 0.5 * (count - 1)
            let tick = beat * 0.33 + n * 0.37 + 0.6 * sin(beat * 0.11 + n)
            let step = tick.rounded(.down)
            let jerk = mix(hash(step, n + 9), hash(step + 1, n + 9), smooth(0, 0.18, fract(tick)))
            let quiver = mix(sin(beat + n * 2.1), 2 * jerk - 1, jolt)
            let lean = mix(0.12 * sin(beat * 0.5 + n * 1.9), 0.5 * (hash((tick + 0.4).rounded(.down), n + 31) - 0.5), jolt)
            let place = to[.sproutAt] + n * to[.sproutSpread]
            let way = to[.sproutAt] + n * to[.sproutSpread] * 1.25 + lean
            let heading = atan2(sin(way) + 0.9 * droop, cos(way) - 0.7 * droop)
            let shown = to[.sproutTall] * size * out * (0.85 + 0.25 * sin(n * 4.1 + 1)) * (1 + mix(0.1, 0.55, jolt) * quiver)
            return Wanted(place: wrapped(place), aim: wrapped(heading - place), length: shown + VisiFigure.inset * f.half,
                          root: to[.sproutFat] * size * slim, tip: to[.sproutBud] * size * slim)
        }
    }

    /// What each stroke should be, shared out round the head in order so none has to cross another; a shape under the
    /// chin is reached down both sides.
    private static func wanted(_ to: VisiFeeling, _ clock: Double, _ f: VisiFigure, wide: Double, tall: Double, out: Double) -> [Wanted] {
        let shapes = (to[.sproutUp] >= 0.5 ? row(to, clock, f, wide: wide, tall: tall, out: out) : fan(to, clock, f, out: out))
            .enumerated().sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element)
        let under = shapes.filter { abs($0.place) > .pi - 0.05 }
        func at(_ place: Double) -> [Wanted] { under.map { Wanted(place: place, aim: $0.aim, length: $0.length, root: $0.root, tip: $0.tip) } }
        let round = at(-.pi) + shapes.filter { abs($0.place) <= .pi - 0.05 } + at(.pi)
        return (0..<count).map { i in round[min(round.count - 1, Int((Double(i) + 0.5) / Double(count) * Double(round.count)))] }
    }

    private static func sprung(_ v: inout Double, _ s: inout Double, _ to: Double, _ hz: Double, _ damping: Double, _ dt: Double) {
        let w = 2 * .pi * hz
        s += (w * w * (to - v) - 2 * damping * w * s) * dt
        v += s * dt
    }

    mutating func step(to: VisiFeeling, clock: Double, _ f: VisiFigure, wide: Double, tall: Double, grow: Double, still: Bool, _ dt: Double) {
        let amount = Self.smooth(0.2, 0.8, to[.sprout]) * min(1, max(0, grow))
        let out = amount > 0.01
        if !out, !still, blobs.allSatisfy({ $0.length == 0 && $0.lengthSpeed == 0 }) {
            rest(dt)
            return
        }
        let wanted = out ? Self.wanted(to, clock, f, wide: wide, tall: tall, out: amount) : nil
        let steps = still ? 1 : max(1, Int((dt * 120).rounded(.up)))
        let step = dt / Double(steps)
        for i in blobs.indices {
            var b = blobs[i]
            let want = wanted?[i] ?? Wanted(place: b.place, aim: b.aim, length: 0, root: b.root, tip: b.tip)
            if still || (b.length < 0.004 && b.lengthSpeed <= 0 && out) {
                (b.place, b.aim, b.root, b.tip, b.placeSpeed, b.aimSpeed) = (want.place, want.aim, want.root, want.tip, 0, 0)
                if still {
                    (b.length, b.lengthSpeed) = (want.length, 0)
                    blobs[i] = b
                    continue
                }
            }
            let own = 1 + 0.22 * sin(Double(i) * 2.4 + 1)
            for _ in 0..<steps {
                Self.sprung(&b.place, &b.placeSpeed, want.place, 1.25 * own, 0.42, step)
                Self.sprung(&b.aim, &b.aimSpeed, want.aim, 3.4 * own, 0.35, step)
                Self.sprung(&b.length, &b.lengthSpeed, want.length, 3.8 * own, 0.32, step)
                if b.length < 0 { (b.length, b.lengthSpeed) = (0, 0) }
            }
            let keep = exp(-dt * 9)
            b.root = want.root + (b.root - want.root) * keep
            b.tip = want.tip + (b.tip - want.tip) * keep
            blobs[i] = b
        }
    }

    /// Nothing is out and nothing is wanted (almost always): only a root still running round the head slows down.
    private mutating func rest(_ dt: Double) {
        let steps = max(1, Int((dt * 120).rounded(.up))), step = dt / Double(steps)
        for i in blobs.indices where blobs[i].placeSpeed != 0 || blobs[i].aimSpeed != 0 {
            let own = 1 + 0.22 * sin(Double(i) * 2.4 + 1)
            let (place, aim) = (blobs[i].place, blobs[i].aim)
            var b = blobs[i]
            for _ in 0..<steps {
                Self.sprung(&b.place, &b.placeSpeed, place, 1.25 * own, 0.42, step)
                Self.sprung(&b.aim, &b.aimSpeed, aim, 3.4 * own, 0.35, step)
            }
            blobs[i] = b
        }
    }

    /// Each stroke on screen: root and tip, and its half-width at each. `running`: how fast they run, or −1 with none out.
    func drawn(_ f: VisiFigure, turn: (Double, Double, Double), wide: Double, tall: Double, shrink: Double)
        -> (ends: [SIMD4<Double>], fat: [SIMD2<Double>], running: Double) {
        let oval = Oval(f, wide: wide, tall: tall)
        let cy = cos(turn.0), sy = -sin(turn.0), cp = cos(turn.1), sp = -sin(turn.1), cr = cos(turn.2), sr = sin(turn.2)
        let xx = cr * cy, xy = -cr * sy * sp - sr * cp, yx = sr * cy, yy = -sr * sy * sp + cr * cp
        func screen(_ x: Double, _ y: Double) -> SIMD2<Double> {
            SIMD2(x * xx + (y - f.pivot) * yx, x * xy + (y - f.pivot) * yy + f.pivot)
        }
        var ends: [SIMD4<Double>] = [], fat: [SIMD2<Double>] = []
        var running = 0.0, longest = 0.0
        for b in blobs {
            let length = b.length * shrink
            let root = oval.root(f, b.place)
            let way = b.place + b.aim - max(-1.1, min(1.1, 0.13 * b.placeSpeed))
            ends.append(SIMD4(lowHalf: screen(root.x, root.y), highHalf: screen(root.x + sin(way) * length, root.y + cos(way) * length)))
            let speed = min(1, abs(b.placeSpeed) / 4)
            let there = min(1, length / oval.inset)
            fat.append(SIMD2(b.root * there, (b.tip + 0.012 * speed * min(1, max(0, length - oval.inset) / 0.03)) * there))
            running = max(running, speed)
            longest = max(longest, length)
        }
        return (ends, fat, longest > 0.002 ? running : -1)
    }
}
