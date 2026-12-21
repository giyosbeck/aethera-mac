// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/melt.ts and follow-through.ts. See THIRD_PARTY_NOTICES.md.
import Foundation

/// The melt into a ball and back — how far it has gone, how the ball spins down and jiggles — and the waves that raise the
/// fine spikes as they cross the figure or the ball.
struct VisiMelt: Sendable {
    /// The way a wave runs and where its front is along it, in ball radii. `fast`: an accent sent or hurried it.
    struct Wave: Equatable, Sendable {
        var x, y, z, front: Double
        var fast: Double?
    }
    /// The feeling's waves as the shader draws them.
    struct Shape { var length, rag, gap: Double }

    static let radius = 0.125
    static let spikeGap = 0.045
    private static let start = -1.25

    private(set) var amount = 0.0
    private var speed = 0.0
    private var spin = 0.0, spinSpeed = 0.0, spun = false
    private(set) var turned = 0.0
    private(set) var wobble = 0.0
    private var wobbleSpeed = 0.0
    private(set) var newest = way(0.4, front: start), leaving = way(0.4, front: 99)
    private var heading = 0.4
    private var lead = start

    private static func way(_ heading: Double, up: Double = 0, front: Double, fast: Double? = nil) -> Wave {
        let lean = 0.35 * sin(heading * 1.7)
        let flat = (1 - lean * lean).squareRoot()
        let bias = abs(up)
        let sign = up > 0 ? 1.0 : up < 0 ? -1.0 : 0.0
        let x = cos(heading) * flat * (1 - bias) + 0.18 * sin(heading) * bias
        let y = sin(heading) * flat * (1 - bias) + sign * bias
        let z = lean * (1 - bias) + 0.1 * bias
        let length = (x * x + y * y + z * z).squareRoot()
        let size = length == 0 ? 1 : length
        return Wave(x: x / size, y: y / size, z: z / size, front: front, fast: fast)
    }

    static func shape(_ f: VisiFeeling, waveLength: Double, spikeSize: Double) -> Shape {
        Shape(length: f[.furLength] * waveLength / 0.6, rag: f[.furRag], gap: spikeGap * spikeSize * f[.furFine])
    }

    private static func reach(_ s: Shape) -> Double { s.rag * (0.11 + 1.2 * s.gap) }

    /// A wave that lifts no spike anywhere: not on yet, or its last raised spike has dropped.
    private static func clear(_ w: Wave, _ s: Shape) -> Bool {
        let r = reach(s) + 0.02
        return w.front <= -1 - r || w.front >= 1 + 1.1 * s.length + r
    }

    /// The wave that stays when one can be replaced without a spike dropping at once; nil when neither can.
    private func kept(_ s: Shape) -> Wave? {
        Self.clear(leaving, s) ? newest : Self.clear(newest, s) ? leaving : nil
    }

    private mutating func rolling(pace: Double, _ s: Shape, up: Double, often: Double, _ dt: Double) {
        newest.front += dt * pace * (newest.fast ?? 1)
        leaving.front += dt * pace * (leaving.fast ?? 1)
        lead += dt * pace
        let setOff = max(0.2, 0.55 * s.length + 0.02) + (1 - often) * 1.8
        let stays: Wave?
        if newest.fast == nil, leaving.fast == nil { stays = newest.front >= setOff ? newest : nil }
        else { stays = lead >= setOff ? kept(s) : nil }
        guard let stays else { return }
        heading += 2.4
        lead = Self.start
        if amount >= 1 { wobbleSpeed -= 2.2 }  // each wave gives the finished ball a small knock
        (newest, leaving) = (Self.way(heading, up: up, front: Self.start), stays)
    }

    /// Sends the wave of an accent in flight across the figure on its beat, hurrying one that is in its way.
    mutating func ripple(_ accents: inout VisiAccents, _ feeling: VisiFeeling, _ s: Shape, _ dt: Double) {
        guard let due = accents.ripple else { return }
        let fast = 4 * due.speed.squareRoot() / max(feeling[.furPace], 0.2)
        if rippled(due, fast: fast, s, dt) || due.wait < -0.12 { accents.rippleDone() }
    }

    private mutating func rippled(_ r: VisiAccents.Ripple, fast: Double, _ s: Shape, _ dt: Double) -> Bool {
        if let stays = kept(s) {
            if r.wait > 0 { return false }
            let front = min(-1.05, -1 - Self.reach(s) - 0.02)
            let sent = r.across != 0 ? Self.way(r.across > 0 ? 0 : .pi, front: front, fast: fast)
                : Self.way(heading, up: r.up, front: front, fast: fast)
            (newest, leaving) = (sent, stays)
            return true
        }
        guard r.begun else { return false }
        let older = newest.front < leaving.front
        var w = older ? leaving : newest
        let left = 1 + 1.1 * s.length + Self.reach(s) + 0.02 - w.front
        if left > 8 * (r.wait + 0.1) { return false }
        w.front += min(r.wait > 0 ? left * min(1, dt / r.wait) : left, 8 * dt)
        w.fast = w.fast ?? 1
        if older { leaving = w } else { newest = w }
        return false
    }

    /// Moves everything on. `stir`: how fast it is turning to the pointer. `pause`: the share of its motion an accent stops.
    mutating func step(toBall: Bool, still: Bool, interest: Double, stir: Double, feeling f: VisiFeeling, pause: Double, _ s: Shape, _ dt: Double) {
        let target = toBall ? 1.0 : 0.0
        if still {
            (amount, spin, wobble, spun) = (target, 0, 0, toBall)
        } else {
            if !toBall, spun {  // a settled ball turns back through one turn (of two) while it opens
                (spun, spin, spinSpeed) = (false, 0.5, 0)
            }
            let steps = max(1, Int((dt / (1.0 / 120)).rounded(.up)))
            let step = dt / Double(steps)
            for _ in 0..<steps {
                let wanted = max(-0.78, min(0.78, (target - amount) * 6))
                speed += (wanted - speed) * min(1, step * 7)
                amount += speed * step
                let turning = max(-0.6, min(0.6, ((spun ? 0 : target) - spin) * 5))
                spinSpeed += (turning - spinSpeed) * min(1, step * 7)
                spin += spinSpeed * step
                if !toBall, spin < 0 { (spin, spinSpeed) = (0, 0) }
                // The jiggle chases how fast the shape is changing, runs past rest and rings down like a blob of water.
                let w = 2 * Double.pi * 2.3
                wobbleSpeed += (w * w * (0.55 * speed - 0.07 * min(stir, 4) - wobble) - 2 * 0.17 * w * wobbleSpeed) * step
                wobble += wobbleSpeed * step
            }
            if abs(amount - target) < 0.0015, abs(speed) < 0.01 { (amount, speed) = (target, 0) }
            if toBall, !spun, spin > 0.9985 { (spun, spin, spinSpeed) = (true, 0, 0) }
        }
        amount = min(max(amount, 0), 1)
        let t = min(max((amount - 0.45) / 0.45, 0), 1)
        turned = spin * t * t * (3 - 2 * t)
        if still {
            (newest, leaving, lead) = (Self.way(0.4, front: 0.15), Self.way(0.4, front: 99), 0.15)
        } else {
            rolling(pace: f[.furPace] * (1 - pause) * (1 + 0.6 * interest), s, up: f[.furUp], often: f[.furOften], dt)
        }
    }
}
