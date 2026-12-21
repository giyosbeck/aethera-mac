import CoreGraphics
import Foundation

/// One live thing that wants the closed notch's ear: a timer, music or video. Each feature declares its activity here — what it draws and when it is worth a place — and
/// `NotchArbiter` decides, for all of them at once, what the ear shows (iPhone's Live Activities, own code).
///
/// A new feature plugs in by declaring an activity and listing it in `NotchModel.activities`; the views draw any
/// activity from its value, so they change only for a new kind of value.
struct LiveActivity: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case timer, media }

    /// What the ear shows beside Aethera's character.
    enum Value: Equatable, Sendable {
        case countdown(to: Date)
        /// The artwork of what plays (a note until it arrives); the character moves to it.
        case playing
        /// Media paused: the artwork, dimmed under a pause sign.
        case paused
    }

    var kind: Kind
    var id: String { kind.rawValue }
    /// Higher takes the ear; the others wait (the home view still shows them all).
    var priority: Int
    var value: Value
    /// How far the ear reaches right of the camera.
    var ear: CGFloat

    // When it is worth a place — declared here, applied by NotchArbiter against the context.

    /// Stays while an app fills the screen (a timer); otherwise it steps aside over a movie.
    var staysInFullScreen = true
    /// Steps aside while this app is in front: music in its own player — you are looking at it already.
    var hiddenWhileFrontmost: String?
    /// Leaves the ear at this moment (media paused a while ago, a timer that ran out).
    var until: Date?
    /// Moves until this moment, then holds still; nil = moves for as long as it is shown.
    var movesUntil: Date?
}

extension LiveActivity {
    /// Priorities, highest first — the order the ear has always used: a timer, media.
    enum Rank {
        static let timer = 80
        static let media = 10
    }

    static func timer(ending end: Date) -> LiveActivity {
        LiveActivity(kind: .timer, priority: Rank.timer, value: .countdown(to: end),
                     ear: Tokens.Size.liveEar, until: end)
    }

    /// Music or video from any app. `changedAt`: its last play, pause or new track.
    /// - Smart: it steps aside while its own app is in front or an app fills the screen; the character
    ///   moves to it for a few seconds after a change, then holds still (an hour of music no longer redraws the notch 12 times a second);
    ///   paused, it stays a few minutes (hover to resume), then leaves.
    /// - Not smart (Settings → Smart notch off): as before — shown whenever it plays, always moving.
    static func media(_ t: NotchModel.Track, changedAt: Date, smart: Bool) -> LiveActivity? {
        guard smart else {
            return t.playing ? LiveActivity(kind: .media, priority: Rank.media, value: .playing,
                                            ear: Tokens.Size.liveEarMedia) : nil
        }
        return LiveActivity(kind: .media, priority: Rank.media, value: t.playing ? .playing : .paused,
                            ear: Tokens.Size.liveEarMedia, staysInFullScreen: false,
                            hiddenWhileFrontmost: t.bundle.isEmpty ? nil : t.bundle,
                            until: t.playing ? nil : changedAt.addingTimeInterval(Tokens.Live.pausedStays),
                            movesUntil: changedAt.addingTimeInterval(t.playing ? Tokens.Live.mediaMoves : 0))
    }
}

/// What around the notch decides what is worth showing — kept current by `NotchContextWatcher` from system events
/// (nothing polled). The defaults are "a normal desktop", so snapshots and tests pose each case explicitly.
struct NotchContext: Equatable, Sendable {
    /// The app in front (bundle id).
    var frontmost: String?
    /// An app fills the notch's screen (a full-screen video or app): only what must be seen stays, and nothing moves.
    var fullScreen = false
    /// The display sleeps or the Mac is locked: nobody sees the notch, so nothing moves and no song peeks.
    var screenOff = false
    /// On battery, Low Power Mode, Reduce Motion or a hot Mac: motion only where it tells something.
    var saveEnergy = false
    /// Reduce Motion: the character takes its new pose at once and holds it.
    var reduceMotion = false
    /// On battery with little left: the character is tired.
    var lowBattery = false
    static let lowBattery = 15
    /// Always on in the app since 2026-12-14 (the switch went); off only in self-tests that show the old behaviour.
    var smart = true
}
