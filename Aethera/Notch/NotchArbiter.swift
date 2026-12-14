import Foundation

/// What the closed notch shows while Aethera itself is quiet.
enum NotchPresentation: Equatable, Sendable {
    /// Aethera is listening, working or answering, or its browser is open: those views own the island.
    case busy
    /// The pointer opened the home view.
    case home
    /// A few seconds of news under the notch (a new song, the charger, something Aethera remembered).
    case peek(NotchModel.Peek)
    /// One live activity in the ear right of the camera. `moving`: it may animate (bars, the character).
    case compact(LiveActivity, moving: Bool)
    /// Nothing worth showing: Aethera's mark alone.
    case mark
}

/// The one place that decides what the closed notch shows. Pure, like `AvatarMood.resolve` and `PeekQueue`, so every
/// rule is a unit test. Time-based rules (a paused song leaving, the bars stopping) report their next moment in
/// `nextChange`; the model wakes once then — no timer runs between changes.
enum NotchArbiter {
    struct Input: Equatable, Sendable {
        var state: NotchState = .idle
        var home = false
        var browserOpen = false
        var peek: NotchModel.Peek?
        var activities: [LiveActivity] = []
        var context = NotchContext()
    }

    static func presentation(_ i: Input, now: Date) -> NotchPresentation {
        if i.state != .idle || i.browserOpen { return .busy }
        if i.home { return .home }
        if let peek = i.peek { return .peek(peek) }
        guard let shown = live(i.activities, context: i.context, now: now) else { return .mark }
        return .compact(shown, moving: moves(shown, context: i.context, now: now))
    }

    /// The activity that takes the ear: the highest priority among those worth a place now.
    static func live(_ activities: [LiveActivity], context: NotchContext, now: Date) -> LiveActivity? {
        activities.filter { relevant($0, context: context, now: now) }.max { $0.priority < $1.priority }
    }

    static func relevant(_ a: LiveActivity, context c: NotchContext, now: Date) -> Bool {
        if let until = a.until, now >= until { return false }
        if c.fullScreen, !a.staysInFullScreen { return false }
        if let app = a.hiddenWhileFrontmost, app == c.frontmost { return false }
        return true
    }

    /// Nothing moves where nobody sees it (screen off), over a full-screen app, or while saving energy; otherwise
    /// until the activity's own `movesUntil`.
    static func moves(_ a: LiveActivity, context c: NotchContext, now: Date) -> Bool {
        if c.screenOff || c.fullScreen || c.saveEnergy { return false }
        guard let until = a.movesUntil else { return true }
        return now < until
    }

    /// The earliest future moment a rule changes what is shown (an activity leaves, the bars stop); nil = none.
    static func nextChange(_ activities: [LiveActivity], now: Date) -> Date? {
        activities.flatMap { [$0.until, $0.movesUntil] }.compactMap { $0 }.filter { $0 > now }.min()
    }

    /// A new song's peek (the media activity's expanded moment): only where its compact form would show, while the
    /// screen is on, and never over something that must stay in view (a recording). Not smart: as before.
    static func allowsSongPeek(_ i: Input, now: Date) -> Bool {
        guard i.state == .idle, !i.home else { return false }
        guard i.context.smart else { return true }
        if i.context.screenOff { return false }
        guard let media = i.activities.first(where: { $0.kind == .media }),
              relevant(media, context: i.context, now: now) else { return false }
        return live(i.activities, context: i.context, now: now)?.quietsSongPeeks != true
    }
}
