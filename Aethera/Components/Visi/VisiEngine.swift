// Ported from visi (https://github.com/joshkim456/visi, commit a33c738), MIT License, Copyright (c) 2026 joshkim456 —
// src/core/render.ts, state.ts, data.ts and framing.ts. See THIRD_PARTY_NOTICES.md. What is Aethera's own is marked so.
import CoreGraphics
import Foundation

/// The generator behind the blinks and the small differences between accents. Seeded, it always gives the same ones.
struct VisiRandom: Sendable {
    private var seed: UInt32

    init(seed: UInt32 = .random(in: .min ... .max)) { self.seed = seed }

    mutating func next() -> Double {
        seed &+= 0x6d2b79f5
        var t = (seed ^ (seed >> 15)) &* (1 | seed)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296
    }
}

/// How the figure sits in its picture.
enum VisiFraming: Equatable, Sendable {
    case bust
    /// The head alone, filling the picture.
    case face
    /// Aethera's own: `tall` figure units from the picture's top to its bottom, `above` of them over the head's middle.
    case portrait(tall: Double, above: Double, inset: Double = 0)
}

/// The character: what it does and feels, and everything on it that moves. Ask it for something, then `step` it on;
/// `cells` is the picture at that moment as the shader reads it.
struct VisiEngine: Sendable {
    enum Form: Sendable { case figure, ball }

    /// Seconds of working before it gathers into the ball: quick work never shows it.
    static let workWait = 0.6
    private static let flow = 0.2, waveLength = 0.6, spikeSize = 1.3, spins = 2.0, chin = 0.45, glow = 0.7, soft = 0.5
    private static let spikiness = 0.3, sproutsFull = 0.3, palingFull = 0.1, ballRadius = VisiMelt.radius * 0.7
    /// Aethera's own: the units a portrait shows of the ball, the share of the picture its sides fade over, and the units
    /// left free above the head.
    private static let ballTall = 0.36, fade: Float = 0.16, headroom = 0.022
    private static let swing = 24.0, wander = 0.1, morphTime = 0.5
    private static let gazeReach = VisiVec(x: 0.108, y: 0.048), headReach = VisiVec(x: 0.03, y: 0.022)
    /// Centres and radii of the body's colour patches: share of its half-width, units below its top, units.
    private static let patches: [(x: Double, depth: Double, radius: Double)] = [
        (0, 0.03, 0.05), (-0.25, 0.03, 0.035), (0.25, 0.03, 0.035), (0, 0.11, 0.085), (-0.62, 0.21, 0.12),
        (0.77, 0.22, 0.11), (0.3, 0.25, 0.085), (-0.53, 0.33, 0.13), (0.3, 0.35, 0.12), (0, 0.47, 0.16),
    ]

    // What was asked of it.
    private(set) var character: VisiCharacter
    private(set) var activity = VisiActivity.idle
    private(set) var form = Form.figure
    private(set) var feeling: VisiPad?
    private(set) var resting: VisiPad
    private var over = VisiEasing.over
    /// Seconds until: the feeling ends, the ball forms; and since a settling feeling arrived.
    private var holds: Double?, gathers: Double?, settling: Double?
    private var voice: Double?
    private var asked: [(accent: VisiAccent?, options: VisiAccentOptions, lead: Double?)] = []

    // Aethera's own: eyes shut for good, and swaying to music (0…1).
    var asleep = false
    var groove = 0.0
    private var grooving = 0.0

    // The figure as drawn, and the change of character under way.
    private(set) var figure: VisiFigure
    private var from: VisiFigure, to: VisiFigure
    private var morph = 1.0
    /// Goes up whenever `figure`'s outline changed.
    private(set) var outline = 1
    private var ranges: (head: Double, body: Double)

    private var point: VisiPad
    private var wanted: VisiFeeling, base: VisiFeeling
    private var feelingEase = VisiEasing(), layerEase = VisiEasing(keys: VisiData.layerKeys)
    private var layer: [Double]
    private var pop = 0.0, popSpeed = 0.0
    private var flowed = SIMD3<Double>()

    private var random: VisiRandom
    private var accents = VisiAccents()
    private(set) var mind = VisiMind()
    private var blinker: VisiBlinker
    private var melt = VisiMelt()
    private var sprouts = VisiSprouts()
    private(set) var clock = 0.0

    private var drawn = [SIMD4<Float>](repeating: .zero, count: VisiShader.cells)
    private var portrait: (reach: Double, extra: Double) = (1, 0)
    /// Aethera's own: how far the head and what grows out of it reach above its middle, in units.
    private var crown = 0.0

    init(_ character: VisiCharacter, resting: VisiPad = VisiPad(.neutral), random: VisiRandom = VisiRandom()) {
        self.character = character
        self.resting = resting
        self.random = random
        figure = VisiFigure(character)
        (from, to) = (figure, figure)
        let outline = figure.outline()
        ranges = (outline.headRange, outline.bodyRange)
        point = resting
        wanted = VisiFeeling.at(resting)
        base = wanted
        layer = VisiData.layers[.idle]!
        blinker = VisiBlinker(0, &self.random)
    }
}

// MARK: - Asking

extension VisiEngine {
    mutating func act(_ next: VisiActivity) {
        guard next != activity else { return }
        gathers = nil
        if next == .working {
            if form != .ball { gathers = Self.workWait }
        } else if activity == .working { form = .figure }
        activity = next
        voice = nil
        asked = []
        accents.dropWaiting()
        accents.calm()
    }

    /// Plays a feeling over the resting one; nil goes back. `hold`: seconds until it goes back by itself. `settles`: a
    /// bounce, a tremble or darting eyes die down while the feeling stays.
    mutating func feel(_ next: VisiPad?, hold: Double? = nil, over: Double = VisiEasing.over, settles: Bool = false) {
        feeling = next
        holds = next == nil ? nil : hold
        self.over = min(2, max(0.2, over))
        settling = settles && next != nil ? -self.over : nil
    }

    mutating func rest(in mood: VisiPad) {
        guard mood != resting else { return }
        resting = mood
        if feeling == nil { (over, settling) = (VisiEasing.over, nil) }
    }

    /// While speaking any accent, or one of its own choice; while listening the ones a listener makes.
    mutating func accent(_ accent: VisiAccent?, _ options: VisiAccentOptions = .init(), lead: Double? = nil) {
        let listening: [VisiAccent] = [.softNod, .tilt, .shake, .glance]
        guard form == .figure, activity == .speaking || (activity == .listening && accent.map(listening.contains) == true) else { return }
        var options = options
        options.size = options.size.map { min(3, $0) }
        asked.append((accent, options, lead.map { min(2, $0) }))
    }

    /// How loud the voice is, 0…1; nil: it moves to a rhythm of its own.
    mutating func hear(_ level: Double?) { voice = level }

    mutating func form(_ next: Form) {
        gathers = nil
        form = next
    }

    mutating func turn(into next: VisiCharacter) {
        guard next != character else { return }
        character = next
        from = figure
        to = VisiFigure(next)
        morph = 0
    }

    /// Aethera's own: shuts its eyes for a moment, now.
    mutating func blink() { blinker.blinkNow(clock) }
}

// MARK: - Moving

extension VisiEngine {
    /// The numbers of one step that the picture is made from.
    private struct Pose {
        var feel: VisiFeeling, drawn: VisiFeeling, layers: VisiAccents.Layers
        var bounce, tremble, dart, stretch, headX: Double
    }

    /// Moves everything on by `dt` seconds. `seen`: where the pointer is from the head, −1…1 each way, up and right
    /// positive; nil = nobody, it faces you. `still`: at once arrived and unmoving, for Reduce Motion and pictures.
    mutating func step(_ dt: Double, seen: VisiVec? = nil, still: Bool = false) {
        count(dt)
        stepAccents(dt, still: still)
        let moving = dt * (1 - accents.pause)
        if !still { clock += moving }
        stepFigure(dt, still: still)
        if still {
            mind = .still(seen, open: asleep ? 0 : 1)
        } else {
            if accents.takeBlink() { blinker.blinkNow(clock) }
            let shut = blinker.shut(clock, &random) || asleep
            mind.step(seen: seen, lids: shut ? 0 : 1, dt)
            grooving += (groove - grooving) * (1 - exp(-dt * 3))
        }
        let pose = stepFeeling(dt, moving: moving, still: still)
        draw(pose, dt, still: still)
    }

    private mutating func count(_ dt: Double) {
        if let left = gathers {
            gathers = left - dt
            if left <= dt { (gathers, form) = (nil, .ball) }
        }
        if let left = holds {
            holds = left - dt
            if left <= dt { feel(nil) }
        }
        settling = settling.map { $0 + dt }
    }

    private mutating func stepAccents(_ dt: Double, still: Bool) {
        defer { asked = [] }
        guard !still else {
            accents.rest()
            accents.dropWaiting()
            return
        }
        let whole = form == .figure && melt.amount < 0.02
        if !whole {
            accents.calm()
            accents.dropWaiting()
        } else if activity == .speaking || activity == .listening {
            accents.due(point, dt, &random)
            for call in asked {
                let kind = call.accent ?? accents.pick(&random)
                accents.ask(kind, point, lead: call.lead, options: call.options, &random)
            }
        }
        accents.voicing(activity == .speaking && whole ? voice : 0, amount: VisiAccents.feel(point).size)
        accents.step(dt)
    }

    private mutating func stepFigure(_ dt: Double, still: Bool) {
        guard morph < 1 else { return }
        morph = still ? 1 : min(1, morph + dt / Self.morphTime)
        figure = morph >= 1 ? to : from.mixed(to, morph * morph * (3 - 2 * morph))
        let table = figure.outline()
        ranges = (table.headRange, table.bodyRange)
        outline += 1
    }

    /// The wanted feeling with its endless movement dying down, when it was asked to.
    private var goal: VisiFeeling {
        guard let settling, settling > 0 else { return wanted }
        let t = min(1, settling / 2), left = 1 - 0.92 * t * t * (3 - 2 * t)
        var out = wanted
        for key in [VisiFeeling.Key.bounce, .tremble, .dart] { out[key] *= left }
        return out
    }

    private mutating func stepFeeling(_ dt: Double, moving: Double, still: Bool) -> Pose {
        let next = feeling ?? resting
        if next != point {
            let far = next.distance(to: point)
            point = next
            wanted = VisiFeeling.at(next)
            if !still { popSpeed += 9 * wanted[.pop] * min(1, far / 0.5) * min(1, 0.35 / over) }
        }
        let layered = VisiData.layers[activity]!
        if still {
            (base, layer, pop, popSpeed) = (goal, layered, 0, 0)
            feelingEase.reset()
            layerEase.reset()
        } else {
            feelingEase.feeling(&base, to: goal, dt: dt, over: over)
            layerEase.numbers(&layer, to: layered, dt: dt, over: VisiEasing.over)
            let w = 2 * Double.pi * 3.1
            let steps = max(1, Int((dt * 120).rounded(.up)))
            for _ in 0..<steps {
                popSpeed += (-w * w * pop - 2 * 0.3 * w * popSpeed) * (dt / Double(steps))
                pop += popSpeed * (dt / Double(steps))
            }
        }
        let feel = base.layered(layer)
        if !still {
            let pace = moving * feel[.flowPace] * Self.flow * (1 + accents.push)
            flowed += pace * SIMD3(feel[.flowX], feel[.flowY], 0.4 + feel[.swirl])
        }
        let bounce = feel[.bounce] * abs(sin(clock * 5.2))
        return Pose(feel: feel, drawn: grooved(accents.on(feel)), layers: accents.layers, bounce: bounce,
                    tremble: feel[.tremble] * sin(clock * 41) * (0.6 + 0.4 * sin(clock * 7.3)),
                    dart: feel[.dart] * tanh(5 * sin(clock * 2.3)) * (0.75 + 0.25 * sin(clock * 0.9)),
                    stretch: exp(0.16 * pop + 0.05 * bounce), headX: accents.turn(own: mind.head.x))
    }

    /// Aethera's own: the head nods on every beat and leans on every other, at a pace most songs can live with.
    private func grooved(_ feeling: VisiFeeling) -> VisiFeeling {
        guard grooving > 1e-3 else { return feeling }
        let beat = clock * 2 * .pi * 0.9
        var out = feeling
        out[.nod] += 0.07 * grooving * (0.5 - 0.5 * cos(2 * beat))
        out[.roll] += 0.11 * grooving * sin(beat)
        out[.lift] += 0.008 * grooving * cos(2 * beat)
        out[.sag] += 0.006 * grooving * sin(2 * beat)
        return out
    }
}

// MARK: - The picture

extension VisiEngine {
    /// Its lids are on the way down or up.
    var blinking: Bool { !asleep && min(mind.openLeft, mind.openRight) < 0.97 }

    /// The picture as the shader reads it (`VisiShader.source` names the cells). `size` in points.
    func cells(size: CGSize, scale: Double, framing: VisiFraming) -> [SIMD4<Float>] {
        var out = drawn
        out[0].x = Float((size.width * scale).rounded())
        out[0].y = Float((size.height * scale).rounded())
        var unit = min(size.height * 0.92, size.width * 1.15), lift = VisiFigure.headLift
        switch framing {
        case .bust: break
        case .face: (unit, lift) = (min(size.width, size.height) / (2 * (portrait.reach + 0.6 * portrait.extra)), -0.4 * portrait.extra)
        case let .portrait(tall, above, inset):
            // The ball is much smaller than the figure: the camera comes closer to it, and it floats in the middle.
            // And it steps back for a head that grows past the top (joy, a fright's spikes, a tall look).
            let near = Self.smooth(0.48, 0.9, melt.amount), back = max(0, crown + Self.headroom - above)
            let shown = tall + back + (Self.ballTall - tall - back) * near
            (unit, lift) = (size.height / shown, ((tall + back) / 2 - above - back) * (1 - near))
            (out[19].w, out[20].w) = (Self.fade, Float(inset))
            // Its fine spikes are pale dots seen end on: closer together than pixels, they turn into stripes.
            let apart = Double(drawn[18].x * drawn[15].x) * unit * scale
            out[5].z *= Float(Self.smooth(1.8, 3, apart))
        }
        out[6].x = Float(unit * scale)
        out[6].y = Float(lift)
        out[6].z = framing == .face ? 1 : 0
        return out
    }

    private mutating func set(_ cell: Int, _ x: Double, _ y: Double = 0, _ z: Double = 0, _ w: Double = 0) {
        drawn[cell] = SIMD4(Float(x), Float(y), Float(z), Float(w))
    }

    private static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

    private static func smooth(_ from: Double, _ to: Double, _ v: Double) -> Double {
        let t = clamp01((v - from) / (to - from))
        return t * t * (3 - 2 * t)
    }

    private mutating func draw(_ pose: Pose, _ dt: Double, still: Bool) {
        let feel = pose.feel, on = pose.drawn
        let range = figure.turn * .pi / 180
        let turn = (pose.headX * range, mind.head.y * range * 0.6 - on[.nod], mind.tilt + on[.roll])
        let headWide = feel[.headWide] / pose.stretch.squareRoot(), headTall = feel[.headTall] * pose.stretch
        drawFigure(pose, turn: turn, headWide: headWide, headTall: headTall)
        drawColours(pose)
        drawWaves(pose, turn: turn, headWide: headWide, headTall: headTall, dt, still: still)
        frame(feel)
    }

    private mutating func drawFigure(_ pose: Pose, turn: (Double, Double, Double), headWide: Double, headTall: Double) {
        let feel = pose.feel, on = pose.drawn, eyes = figure.eyes
        let gazeX = (mind.gaze.x + on[.gazeX] + pose.dart) * Self.gazeReach.x * figure.wide
        let gazeY = (mind.gaze.y + on[.gazeY] + 0.3 * pose.dart) * Self.gazeReach.y * figure.half
        let widest = on[.eyeSize] * on[.eyeWide] * (1 + max(on[.uneven], 0))
        set(0, 0, 0, ranges.head, ranges.body)
        set(1, figure.wide, figure.half, figure.pivot, figure.depth)
        set(2, 0, eyes.pill, Self.clamp01((Self.chin + feel[.chin] - 0.45) / 0.55), on[.sag] - 0.012 * pose.bounce)
        set(3, eyes.x, eyes.y, eyes.halfWide, eyes.halfTall)
        set(4, figure.top, figure.base, figure.neck, figure.widest)
        set(6, 0, 0, 0, on[.eyeSize] * min(1, figure.eyeRoom(gaze: abs(gazeX)) / max(widest, 1e-3)))
        set(7, turn.0, turn.1, turn.2, mind.body.x * 0.035 + accents.sway)
        set(8, mind.openLeft, mind.openRight, gazeX, gazeY)
        set(9, on[.eyeWide], on[.eyeTall], (eyes.swing * on[.eyeTilt] - eyes.tilt) * .pi / 180, on[.uneven])
        set(10, on[.lidTop], on[.lidTopLean], on[.lidBottom], on[.lidBottomLean])
        set(11, 0.022 * 0.4 * feel[.fur] * Self.spikiness * pose.layers.fur, Self.glow * feel[.glow], Self.soft, sin(clock * 1.3))
        set(12, 1 + 0.06 * 0.35 * mind.interest + on[.lean], headTall, headWide, feel[.shoulders])
        set(13, pose.headX * Self.headReach.x + 0.0035 * pose.tremble,
            mind.head.y * Self.headReach.y + on[.lift] + 0.016 * pose.bounce + 0.02 * pop, clock, feel[.furRag])
    }

    private mutating func drawColours(_ pose: Pose) {
        let feel = pose.feel
        let flow = flowed + SIMD3(pose.layers.flowX, pose.layers.flowY, pose.layers.swirl)
        set(19, flow.x, flow.y, flow.z)
        let length = (feel[.flowX] * feel[.flowX] + feel[.flowY] * feel[.flowY]).squareRoot()
        let flowSize = length == 0 ? 1 : length
        set(20, feel[.flowX] / flowSize, feel[.flowY] / flowSize, feel[.swirl])
        let ramp = VisiFeeling.drifting(feel.ramp, clock: clock, swing: Self.swing, turn: feel[.hue])
        for i in 0..<6 { set(21 + i, ramp[i * 3], ramp[i * 3 + 1], ramp[i * 3 + 2]) }
        let body = VisiFeeling.drifting(feel.body, clock: clock + 40, swing: Self.swing, turn: feel[.hue])
        let size = min(1.2, figure.widest / 0.34).squareRoot()
        for (i, patch) in Self.patches.enumerated() {
            let n = Double(i)
            set(27 + i, patch.x * figure.widest + Self.wander * sin(flow.x * 1.3 + flow.z * 0.8 + n * 2.1),
                figure.top - patch.depth + Self.wander * sin(flow.y * 1.3 + flow.z * 0.8 + n * 1.7 + 1.57), patch.radius * size)
            set(37 + i, body[i * 3], body[i * 3 + 1], body[i * 3 + 2])
        }
    }

    private mutating func drawWaves(_ pose: Pose, turn: (Double, Double, Double), headWide: Double, headTall: Double,
                                    _ dt: Double, still: Bool) {
        let feel = pose.feel, radius = Self.ballRadius, eyes = figure.eyes
        let stir = (mind.headSpeed.x * mind.headSpeed.x + mind.headSpeed.y * mind.headSpeed.y).squareRoot()
        let shape = VisiMelt.shape(feel, waveLength: Self.waveLength, spikeSize: Self.spikeSize)
        melt.step(toBall: form == .ball, still: still, interest: mind.interest, stir: stir, feeling: feel, pause: accents.pause, shape, dt)
        if !still { melt.ripple(&accents, feel, shape, dt) }
        let paling = min(1, Self.spikiness / Self.palingFull)
        let ballEye = min(1, 0.64 * radius / (eyes.x + eyes.halfWide), 0.64 * radius / (0.2 * radius + eyes.halfTall))
        set(5, ballEye, min(0.2 * radius, max(-0.2 * radius, eyes.y * ballEye)) / ballEye, paling, paling)
        sprouts.step(to: wanted, clock: clock, figure, wide: headWide, tall: headTall, grow: Self.spikiness / Self.sproutsFull, still: still, dt)
        let drawnIn = Self.clamp01(melt.amount / 0.3)
        let out = sprouts.drawn(figure, turn: turn, wide: headWide, tall: headTall, shrink: 1 - drawnIn * drawnIn * (3 - 2 * drawnIn))
        set(14, out.running < 0 ? 0 : 1, 0.003 + 0.02 * max(out.running, 0), melt.amount, melt.turned * Self.spins * 2 * .pi)
        set(15, radius, melt.wobble, 0.2)
        for (cell, wave) in [(16, melt.newest), (17, melt.leaving)] {
            set(cell, wave.x, wave.y, wave.z, wave.front + pose.layers.slideX * wave.x + pose.layers.slideY * wave.y)
        }
        let tall = radius * 0.2 * Self.spikiness * (0.8 + 0.2 * mind.interest) * (0.6 + 0.4 * min(feel[.fur], 1.5))
        set(18, VisiMelt.spikeGap * Self.spikeSize * feel[.furFine], tall, shape.length)
        for i in 0..<VisiSprouts.count {
            set(47 + i, out.ends[i].x, out.ends[i].y, out.ends[i].z, out.ends[i].w)
            set(60 + i, out.fat[i].x, out.fat[i].y)
        }
    }

    /// What `.face` needs: the scale stays fixed through turns, and only changes as the head rounds into the ball or
    /// something tall grows out of it.
    private mutating func frame(_ feel: VisiFeeling) {
        let half = max(figure.wide, figure.half), reach = half / 0.73
        let length = feel[.sproutTall] * (figure.wide * figure.half).squareRoot() / 0.155
        let tallest = figure.half * feel[.headTall] + 2 * length + (0.2 + 0.12 * feel[.sproutUp]) * half
        let out = Self.smooth(0.2, 0.8, feel[.sprout]) * min(1, Self.spikiness / Self.sproutsFull) * (1 - Self.smooth(0, 0.3, melt.amount))
        portrait = (reach + (Self.ballRadius / 0.66 - reach) * Self.smooth(0.48, 0.9, melt.amount), max(0, tallest - reach) * out)
        // Drops hang under the chin: they need no room above.
        let up = cos(feel[.sproutAt]) > 0 ? out * length : 0
        // At the top of a bounce, and leaning in.
        let tall = feel[.headTall] * exp(0.05 * feel[.bounce]) * (1 + max(0, feel[.lean]))
        crown = figure.pivot + (figure.half - figure.pivot) * tall + feel[.lift] + 0.016 * feel[.bounce] + 0.35 * max(0, feel[.lean]) + up
    }
}
