import Foundation
import SwiftUI
import Testing
@testable import Aethera

/// Aethera's character (owner 2026-11-17: "a living character in the notch"). Its moods must say what Aethera is
/// really doing, and it must cost nothing at rest — the notch is on screen all day.
@Suite("Avatar moods")
struct AvatarMoodTests {
    typealias I = AvatarMood.Input

    @Test("Each working state shows its own mood: it listens, it thinks while loading/transcribing/routing, it answers")
    func working() {
        #expect(AvatarMood.resolve(I(state: .listening)) == .listening)
        #expect(AvatarMood.resolve(I(state: .preparing)) == .thinking)
        #expect(AvatarMood.resolve(I(state: .transcribing)) == .thinking)
        #expect(AvatarMood.resolve(I(state: .thinking)) == .thinking)
        #expect(AvatarMood.resolve(I(state: .result("Timer set."))) == .speaking)
    }

    @Test("Something went wrong — an error, or a problem card — always looks like a problem, never like success")
    func problems() {
        #expect(AvatarMood.resolve(I(state: .error("No microphone"))) == .error)
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .problem)) == .error)
        #expect(AvatarMood.resolve(I(state: .listening, card: .problem)) == .error)
    }

    @Test("A finished action or note is happy; a spoken answer or a question keeps it speaking; a question card while the mic is on keeps it listening")
    func cards() {
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .result)) == .happy)
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .note)) == .happy)
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .copy)) == .happy)
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .answer)) == .speaking)
        #expect(AvatarMood.resolve(I(state: .result("x"), card: .confirm)) == .speaking)
        #expect(AvatarMood.resolve(I(state: .listening, card: .confirm)) == .listening)
    }

    /// The owner must always see a call is being recorded (NotesActivity) — nothing in the closed notch may hide it.
    @Test("In the closed notch a recording beats everything; its own background work is thinking; its own news is happy")
    func idle() {
        #expect(AvatarMood.resolve(I()) == .idle)
        #expect(AvatarMood.resolve(I(peekMark: true, notesRecording: true, researching: true)) == .recording)
        #expect(AvatarMood.resolve(I(notesWriting: true)) == .thinking)
        #expect(AvatarMood.resolve(I(peekMark: true, researching: true)) == .thinking)
        #expect(AvatarMood.resolve(I(peekMark: true)) == .happy)
    }

    @Test("Idle falls asleep only once its quiet time is up; no other mood ever sleeps")
    func sleeping() {
        let now = Date()
        #expect(AvatarMood.settled(.idle, sleepsAt: now.addingTimeInterval(1), now: now) == .idle)
        #expect(AvatarMood.settled(.idle, sleepsAt: now, now: now) == .sleeping)
        #expect(AvatarMood.settled(.idle, sleepsAt: nil, now: now) == .idle)  // the open home view never sleeps
        for mood in AvatarMood.allCases where mood != .idle {
            #expect(AvatarMood.settled(mood, sleepsAt: now.addingTimeInterval(-60), now: now) == mood)
        }
    }

    @MainActor @Test("The notch model feeds the rule: a recording, a research, Aethera's own peek")
    func fromModel() {
        let m = NotchModel()
        #expect(m.avatarMood == .idle)
        m.research = .init(topic: "t", step: "s", progress: 0.1, started: .now)
        #expect(m.avatarMood == .thinking)
        m.notes = .init(recording: true, title: "t", step: "s", progress: 0, started: .now)
        #expect(m.avatarMood == .recording)
        m.state = .thinking
        #expect(m.avatarMood == .thinking)
    }
}

@Suite("Avatar redraw schedule")
struct AvatarScheduleTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000.3)

    private func entries(_ s: AvatarSchedule, within seconds: TimeInterval, cap: Int = 5000) -> [Date] {
        var out: [Date] = []
        for d in s.entries(from: start, mode: .normal) {
            if d > start.addingTimeInterval(seconds) || out.count >= cap { break }
            out.append(d)
        }
        return out
    }

    /// The closed notch is on screen all day: each entry redraws the notch panel.
    @Test("Idle redraws only at blinks — a close and a reopen every few seconds, nothing in between")
    func idleIsSparse() {
        let s = AvatarSchedule.plan(.idle, since: start, changed: false)
        let dates = entries(s, within: 60)
        let blinks = 60 / Tokens.Avatar.blinkPeriod
        #expect(dates.count <= Int(2 * blinks.rounded(.up)) + 1)
        #expect(dates.count >= 2 * Int(blinks) - 1)  // it still blinks — alive, not frozen
        let gaps = zip(dates, dates.dropFirst()).map { $1.timeIntervalSince($0) }
        #expect(gaps.allSatisfy { $0 >= Tokens.Avatar.blinkLength - 0.001 })
    }

    @Test("Each idle entry lands on a blink edge the painter agrees with: shut after a close, open after a reopen")
    func blinksMatchThePainter() {
        let s = AvatarSchedule.plan(.idle, since: start, changed: false)
        let dates = Array(entries(s, within: 20).dropFirst())
        for (i, d) in dates.enumerated() {
            let eyes = AvatarPose.of(.idle, t: 5, clock: d.timeIntervalSinceReferenceDate).eyeOpen
            #expect(eyes == (i % 2 == 0 ? 0.08 : 1))
        }
    }

    @Test("Asleep there are no redraws at all after it has settled")
    func sleepingIsSilent() {
        let s = AvatarSchedule.plan(.sleeping, since: start, changed: false)
        #expect(entries(s, within: 600) == [start])
        let changed = AvatarSchedule.plan(.sleeping, since: start, changed: true)
        let dates = entries(changed, within: 600)
        #expect(dates.last == start.addingTimeInterval(Tokens.Avatar.transition))
        #expect(dates.count <= Int(Tokens.Avatar.transition * Tokens.Avatar.fps) + 2)
    }

    @Test("Idle with a bedtime: blinks, then the frames of falling asleep, then nothing ever again")
    func fallsAsleep() {
        let sleepsAt = start.addingTimeInterval(30)
        let s = AvatarSchedule.plan(.idle, since: start, changed: false, sleepsAt: sleepsAt)
        let dates = entries(s, within: 3600)
        let end = sleepsAt.addingTimeInterval(Tokens.Avatar.transition)
        #expect(dates.last == end)
        #expect(dates.contains(sleepsAt))
        #expect(dates.filter { $0 > sleepsAt }.count <= Int(Tokens.Avatar.transition * Tokens.Avatar.fps) + 1)
    }

    @Test("It moves continuously only while it listens or thinks, at 12 fps; a call being recorded (it can last an hour) only blinks")
    func continuousMoods() {
        for mood in [AvatarMood.listening, .thinking] {
            let n = entries(AvatarSchedule.plan(mood, since: start, changed: false), within: 10).count
            #expect(abs(n - Int(10 * Tokens.Avatar.fps)) <= 2)
        }
        let rec = entries(AvatarSchedule.plan(.recording, since: start, changed: false), within: 60).count
        #expect(rec <= 2 * Int((60 / Tokens.Avatar.blinkPeriodBusy).rounded(.up)) + 1)
        #expect(AvatarMood.allCases.filter(\.movesContinuously) == [.listening, .thinking])
    }

    /// Measured 2026-11-17: a schedule that ran out after waiting for future dates made SwiftUI re-ask for entries
    /// nonstop — ~4 % of a core while asleep, with nothing redrawn. Parked on a never-coming date it costs ~0.01 %.
    @Test("A finished schedule never runs out: its last entry is a date that never comes")
    func parks() {
        let plans = [AvatarSchedule.plan(.sleeping, since: start, changed: true),
                     AvatarSchedule.plan(.error, since: start, changed: false),
                     AvatarSchedule.plan(.idle, since: start, changed: false, sleepsAt: start.addingTimeInterval(10))]
        for plan in plans {
            let all = Array(plan.entries(from: start, mode: .normal))
            #expect(all.last == .distantFuture)
            #expect(all.dropLast().allSatisfy { $0 < start.addingTimeInterval(60) })
        }
    }

    /// A card can stay up for minutes: its mood must not animate for that long.
    @Test("Happy, error and speaking move briefly, then hold still or only blink")
    func shortMoods() {
        let error = entries(AvatarSchedule.plan(.error, since: start, changed: false), within: 600)
        #expect(error.last == start.addingTimeInterval(Tokens.Avatar.errorFor))
        for (mood, moving) in [(AvatarMood.happy, Tokens.Avatar.happyFor), (.speaking, Tokens.Avatar.speakingFor)] {
            let dates = entries(AvatarSchedule.plan(mood, since: start, changed: false), within: 120)
            let later = dates.filter { $0 > start.addingTimeInterval(moving) }
            let period = mood == .speaking ? Tokens.Avatar.blinkPeriodBusy : Tokens.Avatar.blinkPeriod
            #expect(later.count <= Int(2 * ((120 - moving) / period).rounded(.up)) + 1)
        }
    }

    @Test("A dimmed or hidden screen draws a moving mood at most once a second")
    func lowFrequency() {
        let s = AvatarSchedule.plan(.thinking, since: start, changed: false)
        let dates = Array(s.entries(from: start, mode: .lowFrequency).prefix(11))
        #expect(dates.last == start.addingTimeInterval(10))
    }
}

@Suite("Avatar poses")
struct AvatarPoseTests {
    private func samples(_ mood: AvatarMood) -> [AvatarPose] {
        stride(from: 0.0, to: 4.0, by: 1 / 24).flatMap { t in
            [Float(0), 0.5, 1].map { AvatarPose.of(mood, t: t, clock: 800_000_000 + t, level: $0) }
        }
    }

    /// The closed notch is ~32 pt tall and the character ~22 pt: a hop, a stretch or a shake that left its frame
    /// would be clipped by the notch.
    @Test("Every mood stays inside its frame — hops, squash, shake and tilt included")
    func staysInside() {
        for mood in AvatarMood.allCases {
            for p in samples(mood) {
                let top = 0.94 - 0.7 * p.scaleY + p.offsetY
                let bottom = 0.94 + p.offsetY
                let halfWidth = 0.4 * p.scaleX + abs(p.offsetX) + 0.7 * sin(abs(p.tilt) * .pi / 180)
                #expect(top >= 0.05, "\(mood) top \(top)")
                #expect(bottom <= 1, "\(mood) bottom \(bottom)")
                #expect(halfWidth <= 0.5, "\(mood) width \(halfWidth)")
            }
        }
    }

    /// Owner rule (NotesActivity): he must always see that a call is being recorded.
    @Test("Recording always carries the red light, at full strength; no other mood shows it")
    func recordingLight() {
        #expect(samples(.recording).allSatisfy { $0.recordDot == 1 })
        for mood in AvatarMood.allCases where mood != .recording {
            #expect(samples(mood).allSatisfy { $0.recordDot == 0 })
        }
    }

    @Test("Listening grows with the voice; asleep and idle do not move between blinks")
    func reactions() {
        let quiet = AvatarPose.of(.listening, t: 1, clock: 800_000_001, level: 0)
        let loud = AvatarPose.of(.listening, t: 1, clock: 800_000_001, level: 1)
        #expect(loud.scaleY > quiet.scaleY && loud.glow > quiet.glow)
        let a = AvatarPose.of(.idle, t: 1, clock: 800_000_001.0), b = AvatarPose.of(.idle, t: 3, clock: 800_000_001.5)
        #expect(a == b)  // nothing to redraw between blinks
        #expect(AvatarPose.of(.sleeping, t: 1, clock: 1) == AvatarPose.of(.sleeping, t: 99, clock: 5))
    }

    @Test("Speech without a voice level moves the mouth in phrases with pauses, then stops after a while")
    func speaking() {
        let mouth = stride(from: 0.0, to: 3.1, by: 1 / 12).map {
            AvatarPose.of(.speaking, t: $0, clock: 800_000_000.0 + $0).mouthOpen
        }
        #expect((mouth.max() ?? 0) > 0.3)
        #expect(mouth.filter { $0 < 0.05 }.count >= 3)  // closes between syllables and in the pause
        #expect(AvatarPose.of(.speaking, t: Tokens.Avatar.speakingFor + 1, clock: 800_000_009.3).mouthOpen == 0)
    }

    @Test("A mood change starts from the old pose (no jump) and settles on the new one with a soft spring")
    func transitions() {
        #expect(AvatarPose.spring(0) == 0)
        #expect(AvatarPose.spring(Tokens.Avatar.transition) == 1)
        let peak = stride(from: 0.0, to: Tokens.Avatar.transition, by: 0.01).map(AvatarPose.spring).max() ?? 0
        #expect(peak > 1 && peak < 1.1)  // a little overshoot, like Tokens.Motion.open
        let start = Date(timeIntervalSinceReferenceDate: 800_000_001)
        let first = AetheraAvatar.pose(mood: .happy, from: .thinking, since: start, sleepsAt: nil, now: start, level: 0)
        #expect(first == AvatarPose.of(.thinking, t: 0, clock: start.timeIntervalSinceReferenceDate))
        let later = start.addingTimeInterval(Tokens.Avatar.transition + 0.05)
        let settled = AetheraAvatar.pose(mood: .happy, from: .thinking, since: start, sleepsAt: nil, now: later, level: 0)
        #expect(settled == AvatarPose.of(.happy, t: later.timeIntervalSince(start),
                                         clock: later.timeIntervalSinceReferenceDate))
    }

    @Test("Error shows \"> <\" eyes and the danger tint; happy shows \"^ ^\" during its hops")
    func faces() {
        let e = AvatarPose.of(.error, t: 0.3, clock: 1)
        #expect(e.errorEyes == 1 && e.danger > 0.3 && e.smile < 0)
        let h = AvatarPose.of(.happy, t: 0.2, clock: 1)
        #expect(h.happyEyes == 1 && h.offsetY < 0)
        #expect(AvatarPose.of(.happy, t: Tokens.Avatar.happyFor + 0.1, clock: 1).happyEyes == 0)
    }
}
