import Foundation

/// What the closed notch shows while Aethera itself is quiet.
enum NotchPresentation: Equatable, Sendable {
    /// Aethera is listening, working or answering, or its browser is open: those views own the island.
    case busy
    /// The pointer opened the home view.
    case home
    /// A few seconds of news under the notch (a new song, the charger, something Aethera remembered).
    case peek(NotchModel.Peek)
    /// One live activity in the ear right of the camera. `moving`: the character may move to it.
    case compact(LiveActivity, moving: Bool)
    /// Nothing worth showing: Aethera's mark alone.
    case mark
    /// An app fills the notch's screen (a game, a film) and nobody called Aethera: nothing at all, not even the mark
    /// (owner 2026-12-27). The panel is off the screen, and the pointer can't open it.
    case away
}

/// The one place that decides what the closed notch shows. Pure, like `FaceMood.resolve` and `PeekQueue`, so every
/// rule is a unit test. Time-based rules (a paused song leaving, the character settling) report their next moment in
/// `nextChange`; the model wakes once then — no timer runs between changes.
enum NotchArbiter {
    struct Input: Equatable, Sendable {
        var state: NotchState = .idle
        var home = false
        var peek: NotchModel.Peek?
        var activities: [LiveActivity] = []
        var context = NotchContext()
    }

    static func presentation(_ i: Input, now: Date) -> NotchPresentation {
        if i.state != .idle { return .busy }  // called with a key, it shows itself over a full-screen app too
        if i.context.smart, i.context.fullScreen { return .away }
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
        if let app = a.hiddenWhileFrontmost, app == c.frontmost { return false }
        return true
    }

    /// Nothing moves where nobody sees it (screen off) or while saving energy; otherwise until the activity's own
    /// `movesUntil`.
    static func moves(_ a: LiveActivity, context c: NotchContext, now: Date) -> Bool {
        if c.screenOff || c.saveEnergy { return false }
        guard let until = a.movesUntil else { return true }
        return now < until
    }

    /// The earliest future moment a rule changes what is shown (an activity leaves, the character settles); nil = none.
    static func nextChange(_ activities: [LiveActivity], now: Date) -> Date? {
        activities.flatMap { [$0.until, $0.movesUntil] }.compactMap { $0 }.filter { $0 > now }.min()
    }

    /// A new song's peek (the media activity's expanded moment): only where its compact form would show, while the
    /// screen is on. Not smart: as before.
    static func allowsSongPeek(_ i: Input, now: Date) -> Bool {
        guard i.state == .idle, !i.home else { return false }
        guard i.context.smart else { return true }
        if i.context.screenOff || i.context.fullScreen { return false }
        guard let media = i.activities.first(where: { $0.kind == .media }) else { return false }
        return relevant(media, context: i.context, now: now)
    }
}
