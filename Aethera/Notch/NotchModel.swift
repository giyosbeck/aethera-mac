import AppKit
import Observation
import SwiftUI

/// What the notch is showing. Each case maps to one visible size in `NotchModel.visibleSize`.
enum NotchState: Equatable, Sendable {
    case idle
    case listening
    /// First use after launch/idle: the speech model is loading.
    case preparing
    case transcribing
    /// Aethera is routing / acting on a command.
    case thinking
    case result(String)
    case error(String)
}

@MainActor
@Observable
final class NotchModel {
    var state: NotchState = .idle {
        didSet {
            if state != .idle { home = false }
            // A new press or turn: the old words go.
            if state == .listening, card?.kind == .copy { card = nil }
            settleAway()
        }
    }
    /// Recent microphone levels in 0...1, newest last. Only updated while listening.
    var levels: [Float] = Array(repeating: 0, count: Tokens.Size.waveformBars)
    /// Real notch size (or virtual pill) for the collapsed state.
    var collapsedSize: CGSize = Tokens.Size.virtualNotch
    /// The screen has a hardware notch; without one the island floats, round on every side.
    var hasNotch = true
    /// Aethera's current card (a question waiting for yes/no, or what it just did). Shown over the listening state.
    var card: NotchCard?
    /// The pointer rests on the idle notch: show the home view (music, next event, timers, Aethera button).
    var home = false
    /// Running timers' end times — a live activity beside the notch while idle.
    var timerEnds: [Date] = [] {
        didSet { rescheduleArbiter() }
    }

    /// Spotify / Music, from NowPlaying (nil = nothing playing or paused).
    struct Track: Equatable, Sendable {
        var title: String
        var artist: String
        var app: String
        var playing: Bool
        /// Seconds; 0 = unknown.
        var duration: Double
        /// Seconds at `positionAt` — the view extrapolates while playing.
        var position: Double
        var positionAt: Date
        var id: String
        /// The playing app's bundle id: its media steps aside while that app is in front (smart notch).
        var bundle: String = ""

        func position(at now: Date) -> Double {
            let p = playing ? position + now.timeIntervalSince(positionAt) : position
            return duration > 0 ? min(max(0, p), duration) : max(0, p)
        }
    }

    var track: Track? {
        didSet {
            // A play, a pause or a new track (not a seek): the media's activity moves and stays from now. Media first
            // seen already paused (a video paused hours ago when Aethera starts) is old news: nothing to show.
            if let track {
                if oldValue?.id != track.id { mediaChangedAt = track.playing ? .now : .distantPast }
                else if oldValue?.playing != track.playing { mediaChangedAt = .now }
            }
            rescheduleArbiter()
        }
    }
    var artwork: NSImage?
    /// The media's last play, pause or new track.
    var mediaChangedAt = Date.distantPast {
        didSet { rescheduleArbiter() }
    }

    /// A few seconds of news beside the closed notch: a new song, the charger plugged in.
    struct Peek: Equatable {
        var symbol: String
        var text: String
        /// A second, quieter line (the artist under a song title).
        var detail: String?
        var good = false
        /// A new song: the ears show the artwork and the character moving to it, like the live activity it turns into.
        var music = false
        /// Aethera's own news (something it remembered): its mark instead of a symbol.
        var mark = false
        /// Higher goes first (PeekQueue): 0 songs and small news, 1 the charger, 2 what Aethera itself says.
        var urgency = 0
        /// Only true at this moment (the charger): not kept for when the full-screen app is gone.
        var fleeting = false
        /// How long it stays once it is on screen.
        var seconds: Double = 3
        var serial = UUID()
    }

    /// The peek on screen; others wait in `peeks`.
    private(set) var peek: Peek?
    private(set) var peeks = PeekQueue()
    /// Peeks waiting behind the one shown — the "+N" beside it.
    var peeksWaiting: Int { peeks.extra }

    func showPeek(_ p: Peek, for seconds: Double = 3) {
        // A new song is the media activity's expanded moment: the arbiter drops it where the ear wouldn't show it.
        if p.music, !NotchArbiter.allowsSongPeek(arbiterInput, now: .now) { return }
        var p = p
        p.seconds = seconds
        if isOverFullScreen {
            if !p.music, !p.fleeting { kept.append(p) }
            return
        }
        if peeks.add(p) { present() }
    }

    /// News from while an app filled the screen, shown when it no longer does.
    @ObservationIgnored private var kept: [Peek] = []

    private func present() {
        peek = peeks.current
        guard let shown = peek else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(shown.seconds))
            guard let self, self.peeks.finish(shown.serial) else { return }
            self.present()
        }
    }

    /// What around the notch decides what is worth showing (NotchContextWatcher).
    var context = NotchContext() {
        didSet {
            rescheduleArbiter()
            settleAway()
        }
    }
    /// An app fills the notch's screen and nobody called Aethera: the panel leaves the screen.
    private(set) var isAway = false
    @ObservationIgnored var onAway: ((Bool) -> Void)?

    private func settleAway() {
        let away = presentation == .away
        if away != isAway {
            isAway = away
            if away { home = false }
            onAway?(away)
        }
        guard !kept.isEmpty, state == .idle, !isOverFullScreen else { return }
        let news = kept
        kept = []
        news.forEach { showPeek($0, for: $0.seconds) }
    }

    private var isOverFullScreen: Bool { context.smart && context.fullScreen }
    /// "Now" for the arbiter's time rules: read again on every change that has one, and once at the next moment a
    /// rule changes what is shown (a paused song leaving, the character settling) — nothing ticks in between.
    private(set) var clock = Date()
    @ObservationIgnored private var arbiterWake: Task<Void, Never>?

    /// Every live activity as its feature declares it (LiveActivity). A new kind of activity is one more line here.
    var activities: [LiveActivity] {
        [timerEnds.filter { $0 > clock }.min().map(LiveActivity.timer(ending:)),
         track.flatMap { LiveActivity.media($0, changedAt: mediaChangedAt, smart: context.smart) }].compactMap { $0 }
    }

    var arbiterInput: NotchArbiter.Input {
        .init(state: state, home: home, peek: peek, activities: activities, context: context)
    }

    /// What the closed notch shows — decided by NotchArbiter alone; every size, the hit area and the view follow it.
    var presentation: NotchPresentation { NotchArbiter.presentation(arbiterInput, now: clock) }

    /// A live activity holds the ear beside the closed notch.
    var hasLiveActivity: Bool {
        if case .compact = presentation { return true }
        return false
    }

    private func rescheduleArbiter() {
        clock = .now
        arbiterWake?.cancel()
        guard let next = NotchArbiter.nextChange(activities, now: clock) else { return }
        arbiterWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 0.05))
            guard !Task.isCancelled else { return }
            self?.rescheduleArbiter()
        }
    }

    /// The home view's tabs.
    enum Tab: Equatable { case now, shelf }
    var tab: Tab = .now
    /// Files kept on the notch (drag in, drag out, AirDrop).
    var shelf: [URL] = ShelfStore.load() {
        didSet { ShelfStore.save(shelf) }
    }
    /// A file is being dragged anywhere on screen — the notch opens on the shelf when it comes near.
    var dragging = false

    /// Which of its seven looks Aethera's character wears (AppSettings.look), and the button that shows the next one.
    var look = VisiCharacter.sprout
    @ObservationIgnored var onLook: (() -> Void)?
    /// How often the character was petted (stroked with the pointer) since launch.
    var pets = 0
    /// Dictation holds the island, not a conversation: it stays small.
    var dictating = false
    /// How loud Aethera speaks at each moment; the character reads it as it draws.
    @ObservationIgnored var voice: VoiceEnvelope?
    /// The pointer moved, anywhere (the character may look at it). Not observed: it happens hundreds of times a second.
    @ObservationIgnored var onPointer: ((CGPoint) -> Void)?
    /// A video or audio file dropped on the shelf: the subtitles question, then its progress (ShelfMediaJob).
    var mediaJob: ShelfMediaJob?

    /// Wired by the app: a copy card's Copy button (dictation with no text field), the home view's Aethera button
    /// and timer cancel.
    @ObservationIgnored var onCopy: ((String) -> Void)?

    /// A card's button: Copy on a copy card (the only card with a button since the yes/no card went, 2026-12-14).
    func answerCard(_ yes: Bool) {
        if let card, card.kind == .copy { onCopy?(card.detail ?? "") }
    }
    @ObservationIgnored var onTalk: (() -> Void)?
    /// The home view opened (hover): Talk is likely next, so the models start loading now.
    @ObservationIgnored var onHomeOpened: (() -> Void)?
    /// Aethera's language (RU / EN / UZ / MIX) on the notch's top row; clicking moves to the next one.
    var languageCode = "MIX"
    @ObservationIgnored var onLanguage: (() -> Void)?
    /// The home view's window button: opens the Aethera window.
    @ObservationIgnored var onOpenApp: (() -> Void)?
    @ObservationIgnored var onCancelTimer: ((Date) -> Void)?
    @ObservationIgnored var onSeek: ((Double) -> Void)?

    /// Nothing else going on: the closed notch shows only Aethera's mark — in an ear right of the hardware notch
    /// (which would hide anything drawn inside it), or in the floating pill on screens without one.
    var showsMarkOnly: Bool { presentation == .mark }

    /// On a notched Mac the closed notch only ever grows to the right of the camera — the mark alone, or a live
    /// activity (media artwork — music or video —, a countdown) — so the left side never covers the app's
    /// menus (owner 2026-11-14). 0 = nothing beside the notch (expanded, or no hardware notch).
    var rightEar: CGFloat {
        guard hasNotch else { return 0 }
        switch presentation {
        case .compact(let activity, _): return activity.ear
        case .mark, .away: return Tokens.Size.markWing
        case .busy, .home, .peek: return 0
        }
    }

    /// The visible shape's centre, from the hardware notch's centre: the ear grows to the right only, so the left edge
    /// stays on the notch.
    var shapeOffsetX: CGFloat { rightEar / 2 }

    var visibleSize: CGSize {
        switch state {
        case .idle:
            if home { return Tokens.Size.home }
            if peek != nil {
                let lines = peek?.detail == nil ? Tokens.Size.peekLine : Tokens.Size.peekTwoLines
                let least = peek?.mark == true ? Tokens.Size.peekOwnWidth : Tokens.Size.peekWidth
                return CGSize(width: max(collapsedSize.width + 2 * Tokens.Size.liveWing, least),
                              height: collapsedSize.height + lines)
            }
            // Exactly the hardware notch's height (owner 2026-11-14): only an ear beside it, nothing below.
            if hasNotch { return CGSize(width: collapsedSize.width + rightEar, height: collapsedSize.height) }
            if hasLiveActivity {
                return CGSize(width: collapsedSize.width + 2 * Tokens.Size.liveWing, height: collapsedSize.height)
            }
            return collapsedSize
        case .listening, .result:
            if let card { return CGSize(width: Tokens.Size.cardWidth, height: card.height) }
            guard dictating else { return Tokens.Size.talk }
            return state == .listening ? Tokens.Size.listening : Tokens.Size.result
        case .preparing, .transcribing, .thinking:
            return dictating ? Tokens.Size.listening : Tokens.Size.talk
        case .error:
            return dictating ? Tokens.Size.result : Tokens.Size.talk
        }
    }

    var isExpanded: Bool { state != .idle || home || peek != nil }

    /// The pointer may click inside: the home view or a copy card.
    var isInteractive: Bool {
        (state == .idle && (home || hasLiveActivity)) || card?.kind == .copy
    }

    func push(level: Float) {
        levels = Array(levels.dropFirst()) + [min(max(level, 0), 1)]
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: Tokens.Size.waveformBars)
    }
}

/// The notch shelf survives restarts: a JSON list of file paths in Application Support (files themselves stay put).
enum ShelfStore {
    /// Off in self-tests and previews: rendering a sample shelf must never overwrite the owner's real one.
    nonisolated(unsafe) static var persists = true

    static var url: URL {
        AppPaths.support
            .appendingPathComponent("Aethera/shelf.json")
    }

    static func load() -> [URL] {
        guard let data = try? Data(contentsOf: url),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func save(_ urls: [URL]) {
        guard persists, let data = try? JSONEncoder().encode(urls.map(\.path)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }
}
