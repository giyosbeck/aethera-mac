// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/accents.ts. See THIRD_PARTY_NOTICES.md; every kind's source is named there and in the original.
import Foundation

/// A small movement on top of whatever it is doing: a nod, a tilt, a glance.
enum VisiAccent: String, CaseIterable, Sendable {
    case upNod, hardNod, softNod, smallBeat, eyeLead, bodyLift, reverse, gap, hold, take, shake, tilt, lookAway, glance, leanIn
}

/// The numbers an accent moves; each rides a spring of its own and rests at 0.
enum VisiChannel: Int, CaseIterable, Sendable {
    case nod, lift, roll, turn, gazeX, gazeY, wide, squint, sag, lean, sway, pause, push

    /// What the number is at size 1.
    var full: Double {
        switch self {
        case .nod: 0.065
        case .lift: 0.01
        case .roll: 0.05
        case .turn: 0.3
        case .sag: 0.014
        case .lean, .sway: 0.012
        case .gazeX, .gazeY, .wide, .squint, .pause, .push: 1
        }
    }

    var sideways: Bool { self == .roll || self == .turn || self == .gazeX || self == .sway }
}

/// An accent as data: how many frames (24 a second) each part waits, the head's main stroke, its beat, and where each
/// number goes when.
struct VisiAccentShape: Sendable {
    struct Moment: Sendable {
        var at, to, hz, damping: Double
        init(_ at: Double, _ to: Double, _ hz: Double, _ damping: Double) { (self.at, self.to, self.hz, self.damping) = (at, to, hz, damping) }
    }
    struct Stroke: Sendable {
        var at: Double
        /// 1 down, −1 up, 0 sideways.
        var way: Double
    }

    var head, eyes, body: Double
    var stroke: Stroke?
    var beat: Double?
    var turns: Bool
    var weight: Double
    var rest: Int
    var blink: Double
    var moves: [VisiChannel: [Moment]]

    func lag(_ channel: VisiChannel) -> Double {
        switch channel {
        case .nod, .lift, .roll, .turn: head
        case .gazeX, .gazeY, .wide, .squint: eyes
        case .sag, .lean, .sway: body
        case .pause, .push: 0
        }
    }
}

/// What a call may set for one accent, on top of the feeling's own size and speed.
struct VisiAccentOptions: Equatable, Sendable {
    var size: Double?
    var speed: Double?
    /// 1 to the viewer's right, −1 to the left; nil: the other way from the last one.
    var side: Double?
}

/// The accents in flight, the voice that moves the head on every word, and the loose parts that trail after both.
struct VisiAccents: Sendable {
    private struct Due: Sendable { var time, to, hz, damping: Double }
    private struct Spring: Sendable {
        var value = 0.0, speed = 0.0, to = 0.0, hz = 2.2, damping = 1.0
        var due: [Due] = []

        mutating func step(_ dt: Double) {
            let w = 2 * .pi * hz
            speed = (speed + w * w * (to - value) * dt) / (1 + 2 * damping * w * dt)
            value += speed * dt
        }
    }
    private struct Follower: Sendable {
        var value = 0.0, speed = 0.0

        mutating func follow(_ to: Double, hz: Double, damping: Double, _ dt: Double) {
            let w = 2 * .pi * hz
            speed = (speed + w * w * (to - value) * dt) / (1 + 2 * damping * w * dt)
            value += speed * dt
        }

        mutating func rest(within near: Double) { if abs(value) < near, abs(speed) < 10 * near { (value, speed) = (0, 0) } }
    }
    /// The wave an accent sends across the figure on its beat.
    struct Ripple: Equatable, Sendable { var wait: Double, begun: Bool, up: Double, across: Double, speed: Double }
    /// What the trail does to the loose parts: the colours' slide, the spikes' height and their slide.
    struct Layers: Equatable, Sendable { var flowX = 0.0, flowY = 0.0, swirl = 0.0, fur = 1.0, slideX = 0.0, slideY = 0.0 }

    private static let settle = 2.2
    private static let fps = 24.0
    private static let breath = 0.5
    private static let near = 1e-4

    private var since = 0.0
    private var springs = [Spring](repeating: Spring(), count: VisiChannel.allCases.count)
    private var way: [VisiAccent: Double] = [:]
    private var side = -1.0
    private var waits: [VisiAccent: Int] = [:]
    private var trail = (x: Follower(), y: Follower())
    private var swell = Follower()
    private var pendingRipple: (from: Double, at: Double, up: Double, across: Double, speed: Double)?
    private var pendingBlink: Double?
    private var waiting: [(accent: VisiAccent, options: VisiAccentOptions, wait: Double)] = []

    private var level: Double? = 0
    private var amount = 0.0
    private var voiceClock = 0.0
    private var quiet = breath
    private var voiceSide = -1.0
    private var quick = Follower(), head = Follower(), phrase = Follower(), lean = Follower()

    private subscript(_ c: VisiChannel) -> Double { springs[c.rawValue].value }

    // MARK: Asking

    /// How large and fast an accent is under a feeling: high arousal makes it larger and quicker, sadness larger and slower.
    static func feel(_ p: VisiPad) -> (size: Double, speed: Double) {
        let high = max(0, p.arousal), low = max(0, -p.arousal)
        let sad = low * max(0, -p.pleasure)
        return (1 + 0.8 * high + 0.4 * sad, (1 + high) / (1 + 0.4 * low))
    }

    private static func played(_ p: VisiPad, _ speed: Double?) -> Double { feel(p).speed * min(4, max(0.25, speed ?? 1)) }

    /// One at random by weight, never one that fired too lately.
    func pick(_ random: inout VisiRandom) -> VisiAccent {
        let free = VisiAccent.allCases.filter { waits[$0, default: 0] == 0 }
        var roll = random.next() * free.reduce(0) { $0 + VisiData.accents[$1]!.weight }
        for a in free {
            roll -= VisiData.accents[a]!.weight
            if roll < 0 { return a }
        }
        return free[free.count - 1]
    }

    /// Asks for an accent. `lead`: seconds until its main stroke — the wind-up plays in that time; none starts the stroke
    /// at once.
    mutating func ask(_ accent: VisiAccent, _ point: VisiPad, lead: Double?, options: VisiAccentOptions, _ random: inout VisiRandom) {
        let shape = VisiData.accents[accent]!
        let prepare = shape.stroke.map { $0.at / Self.played(point, options.speed) / Self.fps } ?? 0
        guard let lead, lead > 0 else { return fire(accent, point, skip: nil, options: options, &random) }
        let whole = shape.head / Self.fps + prepare
        if lead >= whole { return waiting.append((accent, options, lead - whole)) }
        fire(accent, point, skip: min(prepare, whole - lead), options: options, &random)
    }

    mutating func due(_ point: VisiPad, _ dt: Double, _ random: inout VisiRandom) {
        var i = 0
        while i < waiting.count {
            waiting[i].wait -= dt
            if waiting[i].wait > 0 { i += 1; continue }
            let next = waiting.remove(at: i)
            fire(next.accent, point, skip: -next.wait, options: next.options, &random)
        }
    }

    mutating func dropWaiting() { waiting = [] }

    /// `skip`: seconds of the start left out; nil leaves out exactly the preparation.
    private mutating func fire(_ name: VisiAccent, _ point: VisiPad, skip: Double?, options: VisiAccentOptions, _ random: inout VisiRandom) {
        let asked = max(0, options.size ?? 1)
        guard asked > 0 else { return }
        let accent = VisiData.accents[name]!
        let size = Self.feel(point).size * asked * (1 + 0.12 * (2 * random.next() - 1))
        let length = (1 + 0.1 * (2 * random.next() - 1)) / Self.played(point, options.speed)
        let left = skip ?? (accent.stroke?.at ?? 0) * length / Self.fps
        var side = 1.0
        if accent.moves.keys.contains(where: \.sideways) {
            side = options.side ?? -self.side
            self.side = side
        }
        var way = 1.0
        if accent.turns {
            way = -(self.way[name] ?? -1)
            self.way[name] = way
        }
        since = 0
        func after(_ lag: Double, _ frames: Double) -> Double { lag / Self.fps + max(0, frames * length / Self.fps - left) }
        let beat = accent.beat.map { after(accent.head, $0) }
        pendingRipple = nil
        if let beat, let stroke = accent.stroke {
            pendingRipple = (after(accent.head, stroke.at), beat, -stroke.way * way, stroke.way == 0 ? side : 0, 1 / length)
        }
        pendingBlink = nil
        if let beat, accent.blink > 0, random.next() < accent.blink { pendingBlink = beat + 6 * length / Self.fps }
        let toRest = Due(time: 0, to: 0, hz: Self.settle, damping: 1)
        for channel in VisiChannel.allCases {
            var due = [toRest]
            switch channel {
            case .squint:
                // The eyes widen for a stroke up and narrow for one down; kinds with wide eyes of their own leave them alone.
                let reach = accent.stroke.map { s in abs(accent.moves[.nod]?.first { $0.at == s.at }?.to ?? 0) } ?? 0
                if let stroke = accent.stroke, beat != nil, stroke.way != 0, accent.moves[.wide] == nil, reach != 0 {
                    due = [Due(time: max(0, after(accent.head, stroke.at) - 0.06), to: -stroke.way * way * reach * 0.5 * size,
                               hz: 5 / length, damping: 1.25),
                           Due(time: after(accent.head, (accent.beat ?? 0) + 2), to: 0, hz: 3 / length, damping: 1)]
                }
            case .push:
                due = beat.map { [Due(time: $0, to: size, hz: 7, damping: 1),
                                  Due(time: $0 + 3 * length / Self.fps, to: 0, hz: 1.8, damping: 1)] }
                    ?? [Due(time: 0, to: 0, hz: 1.8, damping: 1)]
            default:
                guard let moments = accent.moves[channel] else { break }
                let scale = channel.full * (channel == .pause ? 1 : size * (channel.sideways ? side : way))
                due = moments.enumerated().filter { i, _ in
                    i == moments.count - 1 || moments[i + 1].at * length / Self.fps > left
                }.map { _, m in
                    Due(time: after(accent.lag(channel), m.at), to: m.to * scale, hz: min(20, m.hz / length), damping: m.damping)
                }
            }
            springs[channel.rawValue].due = due
        }
        for other in VisiAccent.allCases { waits[other] = max(0, waits[other, default: 0] - 1) }
        waits[name] = accent.rest
    }

    // MARK: Moving

    /// How loud the voice is now (nil: a voice with no words, for speech nobody measured) and how far it moves the figure.
    mutating func voicing(_ level: Double?, amount: Double) {
        self.level = level.map { min(1, max(0, $0)) }
        self.amount = max(0, amount)
    }

    /// Everything goes back to rest from where it is.
    mutating func calm() {
        pendingRipple = nil
        pendingBlink = nil
        level = 0
        for i in springs.indices where !springs[i].due.isEmpty || springs[i].to != 0 {
            springs[i].due = []
            springs[i].to = 0
            springs[i].hz = Self.settle
            springs[i].damping = 1
        }
    }

    /// At rest at once, for a still.
    mutating func rest() {
        calm()
        for i in springs.indices { (springs[i].value, springs[i].speed) = (0, 0) }
        trail = (Follower(), Follower())
        swell = Follower()
        (quick, head, phrase, lean) = (Follower(), Follower(), Follower(), Follower())
        quiet = Self.breath
    }

    /// A voice with no words: a bump for each syllable, in phrases with a breath between.
    static func babble(_ clock: Double) -> Double {
        let phrases = [2.3, 1.4, 3.1], breaths = [0.6, 0.55, 0.8]
        var into = clock.truncatingRemainder(dividingBy: phrases.reduce(0, +) + breaths.reduce(0, +))
        var turn = 0
        while into >= phrases[turn] + breaths[turn] {
            into -= phrases[turn] + breaths[turn]
            turn += 1
        }
        if into >= phrases[turn] { return 0 }
        let bump = 0.5 - 0.5 * cos(2 * .pi * 4.6 * into)
        return (0.75 + 0.25 * sin(1.7 * clock)) * (0.4 + 0.6 * bump)
    }

    private var voiceHead: (nod: Double, lift: Double, roll: Double) {
        (0.012 * head.value, 0.004 * phrase.value - 0.0015 * head.value, 0.02 * lean.value)
    }

    /// How far the head and body have gone, down and across; a full-size move is about 1.
    private var travel: (down: Double, across: Double) {
        let v = voiceHead
        let down = 0.5 * (self[.nod] + v.nod) / VisiChannel.nod.full - 0.5 * (self[.lift] + v.lift) / VisiChannel.lift.full
            + 0.25 * self[.sag] / VisiChannel.sag.full
        let across = 0.5 * (self[.roll] + v.roll) / VisiChannel.roll.full + 0.5 * self[.turn] / VisiChannel.turn.full
            + 0.5 * self[.sway] / VisiChannel.sway.full
        return (down, across)
    }

    mutating func step(_ dt: Double) {
        guard dt > 0 else { return }
        let steps = Int((dt * 240).rounded(.up))
        let step = dt / Double(steps)
        for _ in 0..<steps {
            since += step
            for i in springs.indices {
                while let next = springs[i].due.first, next.time <= since {
                    springs[i].due.removeFirst()
                    (springs[i].to, springs[i].hz, springs[i].damping) = (next.to, next.hz, next.damping)
                }
                springs[i].step(step)
            }
            voiceClock += step
            let loud = level ?? Self.babble(voiceClock)
            if loud > 0 {
                if quiet >= Self.breath { voiceSide = -voiceSide }  // a new phrase tips the head the other way
                quiet = 0
            } else { quiet += step }
            let talking = quiet < Self.breath ? amount : 0
            quick.follow(loud * amount, hz: 6, damping: 1, step)
            head.follow(loud * amount, hz: 2.2, damping: 0.6, step)
            phrase.follow(talking, hz: 0.9, damping: 1, step)
            lean.follow(talking * voiceSide, hz: 0.9, damping: 1, step)
            let (down, across) = travel
            trail.x.follow(across, hz: 2, damping: 0.5, step)
            trail.y.follow(down, hz: 2, damping: 0.5, step)
            swell.follow((down * down + across * across).squareRoot(), hz: 2, damping: 0.5, step)
        }
        // A spring only ever approaches rest: close enough is put exactly there.
        for c in VisiChannel.allCases {
            let near = Self.near * c.full, s = springs[c.rawValue]
            if s.due.isEmpty, s.to == 0, abs(s.value) < near, abs(s.speed) < 10 * near {
                (springs[c.rawValue].value, springs[c.rawValue].speed) = (0, 0)
            }
        }
        if level == 0, quiet >= Self.breath {
            quick.rest(within: Self.near)
            head.rest(within: Self.near)
            phrase.rest(within: Self.near)
            lean.rest(within: Self.near)
        }
        let (down, across) = travel
        guard down == 0, across == 0 else { return }
        if max(abs(trail.x.value), abs(trail.y.value)) < Self.near, max(abs(trail.x.speed), abs(trail.y.speed)) < 10 * Self.near {
            trail = (Follower(), Follower())
        }
        swell.rest(within: Self.near)
    }

    // MARK: Reading

    var ripple: Ripple? {
        pendingRipple.map { Ripple(wait: $0.at - since, begun: since >= $0.from, up: $0.up, across: $0.across, speed: $0.speed) }
    }
    mutating func rippleDone() { pendingRipple = nil }

    /// True once, when the blink that follows an accent is due.
    mutating func takeBlink() -> Bool {
        guard let at = pendingBlink, since >= at else { return false }
        pendingBlink = nil
        return true
    }

    /// The share of its own motion the figure has stopped.
    var pause: Double { min(1, max(0, self[.pause])) }
    /// How many times its speed is added to the colours' flow.
    var push: Double { 3 * max(0, self[.push]) + 0.7 * max(0, quick.value) }
    var sway: Double { self[.sway] }

    /// The head's turn with the accent's on top of its own, no further than a fifth of a turn past a full one.
    func turn(own: Double) -> Double {
        let free = max(1, abs(own))
        return Self.held(own + Self.held(self[.turn], 0.6, 1), free, free + 0.2)
    }

    var layers: Layers {
        let x = trail.x.value, y = trail.y.value
        let far = (x * x + y * y).squareRoot()
        func kept(_ each: Double, _ free: Double, _ most: Double) -> Double { far > 0 ? Self.held(each * far, free, most) / far : each }
        let colour = kept(0.12, 0.25, 0.5), front = kept(0.08, 0.2, 0.35)
        let grown = 0.2 * swell.value
        let fur = (1 + (grown < 0 ? Self.held(grown, 0.25, 0.5) : Self.held(grown, 0.5, 1))) * (1 + 0.14 * max(0, quick.value))
        let flowY = -colour * y
        return Layers(flowX: colour * x, flowY: flowY, swirl: 0.6 * flowY, fur: fur, slideX: front * x, slideY: -front * y)
    }

    /// Keeps a number under `most`: up to `free` as it is, past that eased in.
    static func held(_ value: Double, _ free: Double, _ most: Double) -> Double {
        let size = abs(value)
        guard size > free else { return value }
        return (value < 0 ? -1 : 1) * (free + (most - free) * tanh((size - free) / (most - free)))
    }

    /// The feeling with everything the accents and the voice add.
    func on(_ feeling: VisiFeeling) -> VisiFeeling {
        var out = feeling
        let wide = Self.held(self[.wide], 1, 1.6), squint = Self.held(self[.squint], 1, 1.5), v = voiceHead
        out[.nod] += self[.nod] + v.nod
        out[.lift] += self[.lift] + v.lift
        out[.roll] += self[.roll] + v.roll
        out[.gazeX] += Self.held(self[.gazeX], 1.2, 2)
        out[.gazeY] += Self.held(self[.gazeY], 1.2, 2)
        out[.eyeSize] *= (1 + 0.2 * wide) * (1 + 0.06 * squint)
        out[.eyeTall] *= (1 + 0.08 * wide) * (1 + 0.12 * squint)
        out[.lidTop] += 0.5 * wide
        out[.lidBottom] += 0.5 * wide
        out[.sag] += self[.sag] - 0.004 * phrase.value
        out[.lean] += self[.lean] + 0.006 * phrase.value
        return out
    }
}
