// Adapted from Blob Atelier (https://github.com/victoriawu-77/blob-atelier), MIT License, Copyright (c) 2026 Victoria Wu —
// src/engine.js (mood behaviours: listening leans in with bigger eyes, thinking looks up, talking pulses in syllables,
// happy hops with squash and stretch, error shakes with "> <" eyes), and from dsh-notch-pet
// (https://github.com/hyzmm/dsh-notch-pet), MIT License, Copyright (c) 2026 WengXiang — native/Sources/PetView.swift
// (blink timing, tilt, smile). Re-implemented, not translated. See THIRD_PARTY_NOTICES.md.
import Foundation

/// Everything the painter needs to draw one frame of Aethera's character — plain numbers, so a mood change can blend
/// two poses and tests can check every mood stays inside its box.
struct AvatarPose: Equatable, Sendable {
    // Body (fractions of the character's height; degrees for tilt).
    var scaleX = 1.0, scaleY = 1.0
    var offsetX = 0.0, offsetY = 0.0
    var tilt = 0.0
    /// The rounded apex leans left (−1) or right (+1).
    var lean = 0.0
    // Face.
    /// 1 = eyes open, 0 = shut (blinks and drowsy lids).
    var eyeOpen = 1.0
    var eyeScale = 1.0
    /// Where it looks, −1…1.
    var lookX = 0.0, lookY = 0.0
    /// 0…1 blends to "^ ^" (happy), "> <" (error) or "‿ ‿" (asleep).
    var happyEyes = 0.0, errorEyes = 0.0, sleepEyes = 0.0
    var mouthOpen = 0.0
    /// −1 frown … 0 a flat line … 1 a smile.
    var smile = 0.1
    var cheeks = 0.5
    // Light.
    var glow = 0.28
    /// 0…1 tints body and glow towards the danger colour.
    var danger = 0.0
    /// Red "recording" light on its shoulder (0 = none); thought dots while it thinks; "z" while it sleeps.
    var recordDot = 0.0
    var thoughts = 0.0
    var thoughtPhase = 0.0
    var zzz = 0.0

    func mixed(with o: AvatarPose, _ k: Double) -> AvatarPose {
        func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
        return AvatarPose(scaleX: m(scaleX, o.scaleX), scaleY: m(scaleY, o.scaleY), offsetX: m(offsetX, o.offsetX),
                          offsetY: m(offsetY, o.offsetY), tilt: m(tilt, o.tilt), lean: m(lean, o.lean),
                          eyeOpen: m(eyeOpen, o.eyeOpen), eyeScale: m(eyeScale, o.eyeScale), lookX: m(lookX, o.lookX),
                          lookY: m(lookY, o.lookY), happyEyes: m(happyEyes, o.happyEyes),
                          errorEyes: m(errorEyes, o.errorEyes), sleepEyes: m(sleepEyes, o.sleepEyes),
                          mouthOpen: m(mouthOpen, o.mouthOpen), smile: m(smile, o.smile), cheeks: m(cheeks, o.cheeks),
                          glow: m(glow, o.glow), danger: m(danger, o.danger), recordDot: m(recordDot, o.recordDot),
                          thoughts: m(thoughts, o.thoughts), thoughtPhase: k < 0.5 ? thoughtPhase : o.thoughtPhase,
                          zzz: m(zzz, o.zzz))
    }

    // MARK: - Moods

    /// The pose of `mood`, `t` seconds after it began, at absolute time `clock` (blinks follow the clock so the
    /// schedule knows when they happen), with the microphone's `level` (0…1, listening only).
    static func of(_ mood: AvatarMood, t: TimeInterval, clock: TimeInterval, level: Float = 0) -> AvatarPose {
        let A = Tokens.Avatar.self
        var p = AvatarPose()
        let tau = 2 * Double.pi
        switch mood {
        case .sleeping:
            p.sleepEyes = 1; p.eyeOpen = 0; p.scaleY = 0.95; p.scaleX = 1.03; p.offsetY = 0.015
            p.glow = 0.1; p.smile = 0; p.cheeks = 0.3; p.zzz = 1
            return p
        case .idle:
            p.eyeOpen = blink(clock, period: A.blinkPeriod)
        case .listening:
            let l = Double(min(max(level, 0), 1))
            p.eyeScale = 1.14; p.tilt = 5; p.lookY = -0.15
            p.scaleX = 1 + 0.07 * l; p.scaleY = 1 + 0.09 * l
            p.glow = 0.38 + 0.5 * l
            p.eyeOpen = blink(clock, period: A.blinkPeriodBusy)
        case .thinking:
            let c = clock
            p.lookX = 0.55 + 0.15 * cos(c * 1.3); p.lookY = -0.7 + 0.12 * sin(c * 1.3)
            p.tilt = -4 + 3 * sin(c * 0.9); p.lean = 0.5 * sin(c * 0.9)
            p.eyeOpen = 0.8 * blink(clock, period: A.blinkPeriodBusy)
            p.smile = 0; p.glow = 0.34 + 0.08 * sin(c * 2.2)
            p.thoughts = 1; p.thoughtPhase = c
        case .speaking:
            let pulse = t < A.speakingFor ? syllable(clock) : 0
            p.mouthOpen = pulse; p.scaleY = 1 + 0.05 * pulse; p.scaleX = 1 - 0.02 * pulse
            p.glow = 0.34 + 0.34 * pulse; p.lookY = -0.1; p.smile = 0.2
            p.eyeOpen = (1 - 0.12 * pulse) * blink(clock, period: A.blinkPeriodBusy)
        case .happy:
            let per = 0.92, air = 0.44
            if t < 2 * per {
                let hp = t.truncatingRemainder(dividingBy: per)
                if hp < air {
                    let u = hp / air
                    p.offsetY = -0.1 * 4 * u * (1 - u)
                    p.scaleY = 1.05; p.scaleX = 0.96
                } else {
                    let squash = 0.08 * exp(-7 * (hp - air) / (per - air))
                    p.scaleY = 1 - squash; p.scaleX = 1 + 0.8 * squash
                }
            }
            // "^ ^" for the hops, then back to open eyes with a smile that stays.
            let fade = min(max((A.happyFor - t) / 0.4, 0), 1)
            p.happyEyes = fade
            p.smile = 0.6 + 0.4 * fade; p.cheeks = 0.6 + 0.4 * fade; p.glow = 0.3 + 0.15 * fade
            p.lookY = -0.15
            p.eyeOpen = fade > 0 ? 1 : blink(clock, period: A.blinkPeriod)
        case .error:
            let shake = t < A.errorFor ? exp(-5 * t) * sin(t * tau * 4) : 0
            p.offsetX = 0.07 * shake
            p.errorEyes = 1; p.danger = 0.7; p.tilt = -3; p.lookY = 0.15; p.smile = -0.6; p.cheeks = 0.2
            p.glow = 0.3
        case .recording:
            // A call can run for an hour: a steady red light and attentive eyes that only blink (each frame of a
            // moving mood costs ~5 % of a core while it runs, measured 2026-11-17).
            p.recordDot = 1
            p.lookY = 0.3; p.eyeOpen = 0.85 * blink(clock, period: A.blinkPeriodBusy); p.smile = 0.05
            p.glow = 0.26
        }
        return p
    }

    /// 1 with the eyes open, nearly shut during the blink at the start of each period. Shifted by a hair, so the
    /// schedule's own entries (exactly on the close and the reopen) land clearly on their side of each edge.
    static func blink(_ clock: TimeInterval, period: TimeInterval) -> Double {
        let phase = (clock + 0.005).truncatingRemainder(dividingBy: period)
        return phase >= 0 && phase < Tokens.Avatar.blinkLength ? 0.08 : 1
    }

    /// Speech without a voice level: phrases (~2.3 s talking, ~0.8 s pause) of ~3 syllables a second — slow enough
    /// to read at 12 frames a second.
    static func syllable(_ c: TimeInterval) -> Double {
        let on = c.truncatingRemainder(dividingBy: 3.1) < 2.3 ? 1.0 : 0
        let syl = max(0, sin(c * 2 * .pi * 3.1 + 2 * sin(c * 3.1)))
        let amp = 0.55 + 0.45 * sin(c * 2.7 + 1) * sin(c * 1.3)
        return on * syl * syl * (0.6 + 0.4 * amp)
    }

    /// A damped spring's step response (Tokens.Avatar.springResponse / springDamping, like Tokens.Motion.open):
    /// 0 at the start, overshoots a little, 1 once settled.
    static func spring(_ t: TimeInterval) -> Double {
        guard t > 0 else { return 0 }
        guard t < Tokens.Avatar.transition else { return 1 }
        let w = 2 * Double.pi / Tokens.Avatar.springResponse, z = Tokens.Avatar.springDamping
        let wd = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
    }
}
