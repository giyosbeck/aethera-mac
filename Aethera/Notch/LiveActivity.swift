import CoreGraphics
import Foundation

/// One live thing that wants the closed notch's ear: a call being recorded, a note being written, a timer, a research,
/// music or video. Each feature declares its activity here — what it draws and when it is worth a place — and
/// `NotchArbiter` decides, for all of them at once, what the ear shows (iPhone's Live Activities, own code).
///
/// A new feature plugs in by declaring an activity and listing it in `NotchModel.activities`; the views draw any
/// activity from its glyph and value, so they change only for a new kind of glyph or value.
struct LiveActivity: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case recording, note, timer, research, media }

    /// The ear's left side.
    enum Glyph: Equatable, Sendable {
        case symbol(String)
        /// Aethera's own character (its mood comes from the notch state: recording, thinking…).
        case character
        /// The media's artwork (a note until it arrives).
        case artwork
    }

    /// The ear's right side.
    enum Value: Equatable, Sendable {
        case countdown(to: Date)
        case elapsed(since: Date)
        case percent(Double)
        /// Moving bars while media plays (still when it may not move).
        case bars
        /// Media paused: a quiet pause sign.
        case paused
    }

    var kind: Kind
    var id: String { kind.rawValue }
    /// Higher takes the ear; the others wait (the home view still shows them all).
    var priority: Int
    var glyph: Glyph
    var value: Value
    /// How far the ear reaches right of the camera.
    var ear: CGFloat

    // When it is worth a place — declared here, applied by NotchArbiter against the context.

    /// Stays while an app fills the screen (a call being recorded, a timer); otherwise it steps aside over a movie.
    var staysInFullScreen = true
    /// Steps aside while this app is in front: music in its own player — you are looking at it already.
    var hiddenWhileFrontmost: String?
    /// Leaves the ear at this moment (media paused a while ago, a timer that ran out).
    var until: Date?
    /// Moves until this moment, then holds still; nil = moves for as long as it is shown.
    var movesUntil: Date?
    /// Nothing may cover it: song peeks are dropped while it holds the ear (the owner must always see a recording).
    var quietsSongPeeks = false
}

extension LiveActivity {
    /// Priorities, highest first — the order the ear has always used: a recording, a note being written, a timer,
    /// a research, media.
    enum Rank {
        static let recording = 100
        static let note = 90
        static let timer = 80
        static let research = 50
        static let media = 10
    }

    static func notes(_ n: NotchModel.NotesActivity) -> LiveActivity {
        n.recording
            ? LiveActivity(kind: .recording, priority: Rank.recording, glyph: .character, value: .elapsed(since: n.started),
                           ear: Tokens.Size.liveEar, quietsSongPeeks: true)
            : LiveActivity(kind: .note, priority: Rank.note, glyph: .character, value: .percent(n.progress),
                           ear: Tokens.Size.liveEar)
    }

    static func timer(ending end: Date) -> LiveActivity {
        LiveActivity(kind: .timer, priority: Rank.timer, glyph: .symbol("timer"), value: .countdown(to: end),
                     ear: Tokens.Size.liveEar, until: end)
    }

    /// Owner 2026-11-14: "while research runs, keep showing it" — so it stays over a full-screen app too.
    static func research(_ r: NotchModel.Research) -> LiveActivity {
        LiveActivity(kind: .research, priority: Rank.research, glyph: .character, value: .percent(r.progress),
                     ear: Tokens.Size.liveEar)
    }

    /// Music or video from any app. `changedAt`: its last play, pause or new track.
    /// - Smart: it steps aside while its own app is in front or an app fills the screen; the bars move for a few
    ///   seconds after a change, then hold still (an hour of music no longer redraws the notch 12 times a second);
    ///   paused, it stays a few minutes (hover to resume), then leaves.
    /// - Not smart (Settings → Smart notch off): as before — shown whenever it plays, bars always moving.
    static func media(_ t: NotchModel.Track, changedAt: Date, smart: Bool) -> LiveActivity? {
        guard smart else {
            return t.playing ? LiveActivity(kind: .media, priority: Rank.media, glyph: .artwork, value: .bars,
                                            ear: Tokens.Size.liveEarMedia) : nil
        }
        return LiveActivity(kind: .media, priority: Rank.media, glyph: .artwork, value: t.playing ? .bars : .paused,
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
    /// Settings → Smart notch.
    var smart = true
}
