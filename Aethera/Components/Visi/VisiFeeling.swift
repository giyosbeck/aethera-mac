// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/feelings.ts, pad.ts and activities.ts. See THIRD_PARTY_NOTICES.md. AetheraTests/VisiParityTests.swift
// compares every number with the original's.
import Foundation

struct VisiVec: Equatable, Sendable {
    var x = 0.0
    var y = 0.0
}

/// A mood as a point in pleasure, arousal and dominance, each −1…1.
struct VisiPad: Equatable, Sendable {
    var pleasure: Double
    var arousal: Double
    var dominance: Double

    init(_ pleasure: Double, _ arousal: Double, _ dominance: Double) {
        self.pleasure = min(1, max(-1, pleasure))
        self.arousal = min(1, max(-1, arousal))
        self.dominance = min(1, max(-1, dominance))
    }

    init(_ name: VisiFeeling.Name) { self = VisiData.points[name]! }

    func distance(to o: VisiPad) -> Double {
        let p = pleasure - o.pleasure, a = arousal - o.arousal, d = dominance - o.dominance
        return (p * p + a * a + d * d).squareRoot()
    }

    /// The point a share `t` of the way to another.
    func mixed(_ o: VisiPad, _ t: Double) -> VisiPad {
        VisiPad(pleasure + (o.pleasure - pleasure) * t, arousal + (o.arousal - arousal) * t,
                dominance + (o.dominance - dominance) * t)
    }
}

/// What it is doing, apart from how it feels. Each lays a layer on the feeling (`VisiData.layers`); `working` gathers it
/// into the ball.
enum VisiActivity: String, CaseIterable, Sendable { case idle, listening, thinking, speaking, working }

/// A look: the gradient on the head and body, the shape of the eyes, the head and the shoulders, and how it moves.
struct VisiFeeling: Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case calm, warm, curious, unsure, delighted, startled, angry, deflated, docile, disdainful, neutral
    }

    /// Head colours crown to chin, and one colour for each patch of the body: red, green, blue in a row.
    var ramp: [Double]
    var body: [Double]
    var numbers: [Double]

    subscript(_ key: Key) -> Double {
        get { numbers[key.rawValue] }
        set { numbers[key.rawValue] = newValue }
    }
}

// MARK: - Between feelings

extension VisiFeeling {
    /// What grows out of the head has no shape halfway between a row of spikes and three drops: these come whole from
    /// the feeling whose sprouts show most.
    private static let sproutKind: [Key] = [.sproutAt, .sproutSpread, .sproutTall, .sproutFat, .sproutBud, .sproutBeat,
                                            .sproutDroop, .sproutCount, .sproutUp, .sproutJolt]

    /// The feeling shown at a point: every number and colour of the named ones, weighted by nearness.
    static func at(_ point: VisiPad) -> VisiFeeling {
        let names = Name.allCases
        let on = names.first { point.distance(to: VisiPad($0)) < 1e-4 }
        var shares = names.map { name in
            on.map { $0 == name ? 1.0 : 0.0 } ?? 1 / pow(point.distance(to: VisiPad(name)), 4)
        }
        let total = shares.reduce(0, +)
        shares = shares.map { $0 / total }
        let looks = names.map { VisiData.feelings[$0]! }
        func blend(_ part: KeyPath<VisiFeeling, [Double]>) -> [Double] {
            looks[0][keyPath: part].indices.map { i in
                var sum = 0.0
                for k in looks.indices { sum += shares[k] * looks[k][keyPath: part][i] }
                return sum
            }
        }
        var out = VisiFeeling(ramp: blend(\.ramp), body: blend(\.body), numbers: blend(\.numbers))
        var most = 0.0
        var from: VisiFeeling?
        for k in looks.indices where shares[k] * looks[k][.sprout] > most {
            most = shares[k] * looks[k][.sprout]
            from = looks[k]
        }
        if let from { for key in sproutKind { out[key] = from[key] } }
        return out
    }

    /// The activity's layer, at its current strength, on the feeling.
    func layered(_ layer: [Double]) -> VisiFeeling {
        var out = self
        for (key, value) in zip(VisiData.layerKeys, layer) {
            switch key {
            case .hue: out[.hue] += value * out[.hueTake]
            case .eyeTilt, .gazeX, .gazeY, .nod, .roll, .lean, .lift, .sag, .swirl: out[key] += value
            default: out[key] *= value
            }
        }
        return out
    }

    /// Turns a colour round the wheel.
    static func turned(_ r: Double, _ g: Double, _ b: Double, degrees: Double) -> (Double, Double, Double) {
        let y = 0.299 * r + 0.587 * g + 0.114 * b
        let i = 0.596 * r - 0.274 * g - 0.322 * b
        let q = 0.211 * r - 0.523 * g + 0.312 * b
        let a = degrees * .pi / 180
        let i2 = cos(a) * i - sin(a) * q
        let q2 = sin(a) * i + cos(a) * q
        func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
        return (clamp(y + 0.956 * i2 + 0.621 * q2), clamp(y - 0.272 * i2 - 0.647 * q2), clamp(y - 1.106 * i2 + 1.703 * q2))
    }

    /// The colours at this moment: a held feeling's gradient is never still, each colour swings round the wheel at its
    /// own beat. `turn`: degrees every colour is turned by as well.
    static func drifting(_ colours: [Double], clock: Double, swing: Double, turn: Double) -> [Double] {
        var out = colours
        for i in stride(from: 0, to: colours.count, by: 3) {
            let n = Double(i / 3)
            let angle = turn + swing * (sin(clock * 0.47 + n * 1.3) + 0.6 * sin(clock * 0.83 + n * 2.9))
            (out[i], out[i + 1], out[i + 2]) = turned(colours[i], colours[i + 1], colours[i + 2], degrees: angle)
        }
        return out
    }
}

// MARK: - Easing

/// A change of feeling, eased: every number speeds up and slows into its place, the eyes first, the head and shoulders
/// after them and a little past their new shape, the colours last. A change in the middle of another starts from where
/// every number is, at the speed it has.
struct VisiEasing: Sendable {
    /// Seconds a change takes when nothing else is said.
    static let over = 0.7
    private static let settle = 4.74
    private static let eyes: Set<VisiFeeling.Key> = [.eyeWide, .eyeTall, .eyeTilt, .eyeSize, .uneven, .lidTop, .lidTopLean,
                                                    .lidBottom, .lidBottomLean, .gazeX, .gazeY]
    private static let shapes: Set<VisiFeeling.Key> = [.headWide, .headTall, .shoulders, .chin, .sag, .lift, .nod, .roll, .lean]

    private(set) var speeds: [Double]
    private var rampSpeeds = [Double](repeating: 0, count: 18)
    private var bodySpeeds = [Double](repeating: 0, count: 30)
    private let keys: [VisiFeeling.Key]

    init(keys: [VisiFeeling.Key] = VisiFeeling.Key.allCases) {
        self.keys = keys
        speeds = [Double](repeating: 0, count: keys.count)
    }

    mutating func reset() {
        speeds = speeds.map { _ in 0 }
        rampSpeeds = rampSpeeds.map { _ in 0 }
        bodySpeeds = bodySpeeds.map { _ in 0 }
    }

    mutating func numbers(_ now: inout [Double], to: [Double], dt: Double, over: Double) {
        guard dt > 0 else { return }
        let base = Self.settle / max(0.05, over)
        let steps = max(1, Int((dt * 240).rounded(.up)))
        for (i, key) in keys.enumerated() where now[i] != to[i] || speeds[i] != 0 {
            let eye = Self.eyes.contains(key), shape = Self.shapes.contains(key)
            let w = base * (eye ? 1.5 : shape ? 1.15 : 1)
            Self.sprung(&now[i], &speeds[i], to: to[i], w: w, damping: shape ? 0.7 : 1, dt: dt, steps: steps)
        }
    }

    mutating func feeling(_ now: inout VisiFeeling, to: VisiFeeling, dt: Double, over: Double) {
        guard dt > 0 else { return }
        numbers(&now.numbers, to: to.numbers, dt: dt, over: over)
        let w = Self.settle / max(0.05, over) * 0.8
        let steps = max(1, Int((dt * 240).rounded(.up)))
        for i in now.ramp.indices { Self.sprung(&now.ramp[i], &rampSpeeds[i], to: to.ramp[i], w: w, damping: 1, dt: dt, steps: steps) }
        for i in now.body.indices { Self.sprung(&now.body[i], &bodySpeeds[i], to: to.body[i], w: w, damping: 1, dt: dt, steps: steps) }
    }

    /// The damping is taken at the end of each step: taken at the start, a fast spring shakes.
    private static func sprung(_ value: inout Double, _ speed: inout Double, to: Double, w: Double, damping: Double,
                               dt: Double, steps: Int) {
        let step = dt / Double(steps)
        for _ in 0..<steps {
            speed = (speed + w * w * (to - value) * step) / (1 + 2 * damping * w * step)
            value += speed * step
        }
    }
}
