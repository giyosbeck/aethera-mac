// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/attention.ts and temperaments.ts. See THIRD_PARTY_NOTICES.md.
import Foundation

/// How it attends to the pointer. Interest rises with movement and falls with stillness; the eyes, head and body each
/// chase attention on a spring of their own, the eyes first.
struct VisiMind: Sendable {
    /// Where attention, the head, the body and the eyes are, −1…1 each way (right and up positive).
    var focus = VisiVec(), head = VisiVec(), body = VisiVec(), gaze = VisiVec()
    private(set) var headSpeed = VisiVec()
    private var gazeSpeed = VisiVec(), bodySpeed = VisiVec()
    private var seen: VisiVec?
    private var drift = VisiVec()
    private(set) var interest = 0.0
    private(set) var tilt = 0.0
    private(set) var openLeft = 1.0, openRight = 1.0

    static let bodyGain = 0.45
    private static let pace = 1.15

    /// A still: looking at `at`, eyes as given, nothing moving.
    static func still(_ at: VisiVec?, open: Double) -> VisiMind {
        var m = VisiMind()
        if let at {
            m.focus = at
            m.head = at
            m.body = VisiVec(x: at.x * bodyGain, y: at.y * bodyGain)
        }
        (m.openLeft, m.openRight) = (open, open)
        return m
    }

    /// `lids`: 1 open, 0 shut. `seen`: the pointer, −1…1 from the head; nil = nobody there, it looks at you.
    mutating func step(seen: VisiVec?, lids: Double, _ dt: Double) {
        guard dt > 0 else { return }
        let steps = max(1, Int((dt / (1.0 / 120)).rounded(.up)))
        for _ in 0..<steps { tick(seen, lids, dt / Double(steps)) }
    }

    private static func approach(_ from: Double, _ to: Double, _ dt: Double, _ rate: Double) -> Double {
        to + (from - to) * exp(-dt * rate)
    }

    private static func spring(_ v: inout VisiVec, _ s: inout VisiVec, to: VisiVec, hz: Double, damping: Double, _ dt: Double) {
        let w = 2 * .pi * hz * pace
        s.x += (w * w * (to.x - v.x) - 2 * damping * w * s.x) * dt
        s.y += (w * w * (to.y - v.y) - 2 * damping * w * s.y) * dt
        v.x += s.x * dt
        v.y += s.y * dt
    }

    private mutating func tick(_ now: VisiVec?, _ lids: Double, _ dt: Double) {
        func clamp(_ v: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, v)) }
        var moved = VisiVec()
        if let now, let seen { moved = VisiVec(x: (now.x - seen.x) / dt, y: (now.y - seen.y) / dt) }
        drift.x = Self.approach(drift.x, moved.x, dt, 18)
        drift.y = Self.approach(drift.y, moved.y, dt, 18)
        seen = now
        let speed = min((drift.x * drift.x + drift.y * drift.y).squareRoot(), 3)
        interest += (9 * speed * (1 - interest) - 0.9 * (interest - (now == nil ? 0 : 0.45))) * dt
        interest = clamp(interest, 0, 1)
        let held = clamp(interest / 0.3, 0, 1)
        let want = now.map { VisiVec(x: ($0.x + drift.x * 0.07) * held, y: ($0.y + drift.y * 0.07) * held) } ?? VisiVec()
        let rate = 22 * Self.pace * (0.2 + interest)
        focus.x = Self.approach(focus.x, clamp(want.x, -1.2, 1.2), dt, rate)
        focus.y = Self.approach(focus.y, clamp(want.y, -1.2, 1.2), dt, rate)
        Self.spring(&head, &headSpeed, to: focus, hz: 2.4, damping: 0.9, dt)
        Self.spring(&body, &bodySpeed, to: VisiVec(x: focus.x * Self.bodyGain, y: focus.y * Self.bodyGain), hz: 1.3, damping: 0.95, dt)
        let look = VisiVec(x: clamp((focus.x - head.x) * 2.2, -1, 1), y: clamp((focus.y - head.y) * 2.2, -1, 1))
        Self.spring(&gaze, &gazeSpeed, to: look, hz: 5, damping: 0.95, dt)
        tilt = Self.approach(tilt, 0.1 * interest * clamp(focus.x * 3, -1, 1), dt, 3 * Self.pace)
        openLeft = Self.approach(openLeft, lids, dt, lids < openLeft ? 30 : 12)
        openRight = Self.approach(openRight, lids, dt, lids < openRight ? 30 : 12)
    }
}

/// When it blinks: every 1.4–3.6 seconds, 0.11 s shut.
struct VisiBlinker: Sendable {
    static let gap = 1.4...3.6
    private static let length = 0.11
    private(set) var next: Double
    private var until = 0.0

    init(_ now: Double, _ random: inout VisiRandom) { next = Self.booked(now, &random) }

    private static func booked(_ now: Double, _ random: inout VisiRandom) -> Double {
        now + gap.lowerBound + random.next() * (gap.upperBound - gap.lowerBound)
    }

    mutating func blinkNow(_ now: Double) {
        until = now + Self.length
        next = max(next, now + Self.gap.lowerBound)
    }

    mutating func shut(_ now: Double, _ random: inout VisiRandom) -> Bool {
        if next - now > Self.gap.upperBound { next = Self.booked(now, &random) }
        if now >= next {
            until = now + Self.length
            next = Self.booked(now, &random)
        }
        return now < until
    }
}
