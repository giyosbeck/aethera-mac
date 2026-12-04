// Adapted from Gobbl (https://github.com/jashjacob/gobbl), MIT License, Copyright (c) 2026 Xeve —
// Gobbl/Pet/GobView.swift (GobSchedule: redraw every frame, only at blink boundaries, or never). See THIRD_PARTY_NOTICES.md.
import SwiftUI

/// When Aethera's character redraws. The notch panel is redrawn for every entry, so idle must be sparse and asleep
/// must be empty: frames for a while (a mood change, a hop, or for as long as it listens/thinks/records), then only
/// each blink's close and reopen until it falls asleep, then nothing.
struct AvatarSchedule: TimelineSchedule, Equatable {
    /// Seconds between frames while it moves.
    var interval: TimeInterval
    /// Frames from the start until this moment (`.distantFuture` = for as long as the mood lasts).
    var framesUntil: Date
    /// After the frames: blink boundaries until this moment, then one last entry there (it falls asleep) and no
    /// more. nil = no blinks — the pose holds still.
    var blinksUntil: Date?
    var blinkPeriod: TimeInterval = Tokens.Avatar.blinkPeriod
    /// Frames for this long after the blinks end — it sinks into sleep — then none.
    var tail: TimeInterval = 0

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        // Low-frequency mode (screen dimmed, window hidden): one frame a second at most.
        let step = mode == .lowFrequency ? max(1, interval) : interval
        let framesEnd = framesUntil, blinksEnd = blinksUntil, period = blinkPeriod, length = Tokens.Avatar.blinkLength
        let tailEnd = blinksUntil.map { $0 == .distantFuture ? $0 : $0.addingTimeInterval(tail) }
        var last: Date?
        var blink = 0  // next blink boundary: even = the lids close, odd = they reopen
        var firstCycle: Double?
        var parked = false
        let next: () -> Date? = {
            guard let previous = last else { last = start; return start }
            // 1. Frames, the last one exactly at their end so the held pose is the settled one.
            if previous < framesEnd {
                let after = previous.addingTimeInterval(step)
                if after < framesEnd { last = after; return after }
                if framesEnd != .distantFuture { last = framesEnd; return framesEnd }
                return nil
            }
            // 3. After the blinks: the falling-asleep frames, the last exactly at their end; then none.
            if let blinksEnd, let tailEnd, previous >= blinksEnd {
                guard previous < tailEnd else { return nil }
                let after = previous.addingTimeInterval(step)
                last = min(after, tailEnd)
                return last
            }
            // 2. Blinks: each blink's close and reopen, then one entry when they end (it falls asleep).
            guard let blinksEnd, previous < blinksEnd else { return nil }
            let cycle: Double
            if let firstCycle { cycle = firstCycle } else {
                // Started mid-blink: its reopening comes first, or the eyes would stay shut a whole period.
                let base = floor(previous.timeIntervalSinceReferenceDate / period)
                let midBlink = previous.timeIntervalSinceReferenceDate < base * period + length
                cycle = midBlink ? base : base + 1
                if midBlink { blink = 1 }
                firstCycle = cycle
            }
            let t = (cycle + Double(blink / 2)) * period + (blink % 2 == 1 ? length : 0)
            blink += 1
            let boundary = Date(timeIntervalSinceReferenceDate: t)
            if boundary < blinksEnd { last = boundary; return boundary }
            if blinksEnd == .distantFuture { return nil }
            last = blinksEnd
            return blinksEnd
        }
        // A sequence that runs out after waiting for future dates makes SwiftUI ask again and again (~4 % of a core,
        // measured 2026-11-17, with nothing redrawn). So it never runs out: its last entry is a date that never comes.
        return AnySequence(AnyIterator<Date> {
            if let date = next() { return date }
            guard !parked else { return nil }
            parked = true
            return .distantFuture
        })
    }

    /// The schedule for a mood that started at `since`. `sleepsAt` (idle only) ends the blinks.
    static func plan(_ mood: AvatarMood, since: Date, changed: Bool, sleepsAt: Date? = nil) -> AvatarSchedule {
        let A = Tokens.Avatar.self
        let settle = changed ? since.addingTimeInterval(A.transition) : since
        func until(_ seconds: TimeInterval) -> Date { max(settle, since.addingTimeInterval(seconds)) }
        switch mood {
        case .listening, .thinking:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: .distantFuture, blinksUntil: nil)
        case .recording:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: settle, blinksUntil: .distantFuture,
                                  blinkPeriod: A.blinkPeriodBusy)
        case .speaking:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: until(A.speakingFor), blinksUntil: .distantFuture,
                                  blinkPeriod: A.blinkPeriodBusy)
        case .happy:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: until(A.happyFor), blinksUntil: .distantFuture)
        case .error:
            // "> <" eyes don't blink: after the shake it holds still.
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: until(A.errorFor), blinksUntil: nil)
        case .idle:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: settle, blinksUntil: sleepsAt ?? .distantFuture,
                                  tail: A.transition)
        case .sleeping:
            return AvatarSchedule(interval: 1 / A.fps, framesUntil: settle, blinksUntil: nil)
        }
    }
}
