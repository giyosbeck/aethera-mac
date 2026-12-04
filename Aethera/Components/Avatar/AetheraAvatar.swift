import SwiftUI

/// Aethera's character — a small lapis glass being shaped like a softened "A" — in the notch. It reacts to its mood
/// (AvatarMood.resolve) and to the microphone while it listens, and costs nothing at rest: idle it redraws only when
/// it blinks, asleep never (AvatarSchedule). A mood change blends the two poses with a spring.
struct AetheraAvatar: View {
    var mood: AvatarMood
    /// Latest microphone level 0…1 (listening only).
    var level: Float = 0
    var height: CGFloat = Tokens.Avatar.inline
    /// Idle only: it falls asleep at this moment (the closed notch passes "quiet since + sleepAfter").
    var sleepsAt: Date?

    @Environment(\.avatarClock) private var frozen
    @State private var since = Date()
    @State private var previous: AvatarMood?

    var body: some View {
        Group {
            if let frozen {
                face(at: frozen.now, since: frozen.moodStart ?? since, from: frozen.from ?? previous)
            } else {
                TimelineView(AvatarSchedule.plan(mood, since: since, changed: previous != nil, sleepsAt: sleepsAt)) {
                    face(at: $0.date, since: since, from: previous)
                }
            }
        }
        .frame(width: height, height: height)
        .onChange(of: mood) { old, _ in
            previous = old
            since = .now
        }
        .accessibilityLabel("Aethera")
    }

    private func face(at now: Date, since: Date, from: AvatarMood?) -> some View {
        let pose = Self.pose(mood: mood, from: from, since: since, sleepsAt: sleepsAt, now: now, level: level)
        return Canvas { context, size in
            AvatarPainter.draw(pose, in: context, side: min(size.width, size.height))
        }
    }

    /// The pose shown at `now`: the mood's own pose, blended in with a spring from the one before it — or, once the
    /// idle character's quiet time is up, sinking from idle into sleep.
    static func pose(mood: AvatarMood, from: AvatarMood?, since: Date, sleepsAt: Date?, now: Date,
                     level: Float) -> AvatarPose {
        let clock = now.timeIntervalSinceReferenceDate
        let shown = AvatarMood.settled(mood, sleepsAt: sleepsAt, now: now)
        if shown != mood, let sleepsAt {  // fell asleep
            let k = AvatarPose.spring(now.timeIntervalSince(sleepsAt))
            return AvatarPose.of(.idle, t: now.timeIntervalSince(since), clock: clock)
                .mixed(with: AvatarPose.of(.sleeping, t: 0, clock: clock), k)
        }
        let t = now.timeIntervalSince(since)
        let target = AvatarPose.of(mood, t: t, clock: clock, level: level)
        guard let from, from != mood, t < Tokens.Avatar.transition else { return target }
        return AvatarPose.of(from, t: t, clock: clock, level: level).mixed(with: target, AvatarPose.spring(t))
    }
}

/// Snapshots and frame strips draw the character at a fixed moment (ImageRenderer never ticks a schedule).
struct AvatarClock: Equatable {
    var now: Date
    /// When the current mood began, and the mood before it (to render a transition).
    var moodStart: Date?
    var from: AvatarMood?
}

extension EnvironmentValues {
    @Entry var avatarClock: AvatarClock?
    /// How long the closed notch stays quiet before the character sleeps (the idle-cost self-test shortens it).
    @Entry var avatarSleepAfter: TimeInterval = Tokens.Avatar.sleepAfter
}
