import CoreGraphics
import Foundation
import Testing
@testable import Aethera

/// Smart notch (owner 2026-12-14: "the notch must not always react to media — like the iPhone's, it shows it in some
/// situations and something else in others — and it must stop eating the computer's resources"). One arbiter decides
/// what the closed notch shows; these tests pin every rule, so a new activity or a view change can't quietly break one.
@Suite("Smart notch arbiter")
struct NotchArbiterTests {
    typealias A = NotchArbiter
    let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    let spotify = "com.spotify.client"

    func track(playing: Bool = true, bundle: String = "com.spotify.client") -> NotchModel.Track {
        .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: playing, duration: 243, position: 81,
              positionAt: now, id: "\(bundle):Midnight City", bundle: bundle)
    }

    /// Media that started or paused `ago` seconds before `now`.
    func media(playing: Bool = true, ago: TimeInterval = 60, smart: Bool = true) -> LiveActivity? {
        LiveActivity.media(track(playing: playing), changedAt: now.addingTimeInterval(-ago), smart: smart)
    }

    var timer: LiveActivity { .timer(ending: now.addingTimeInterval(300)) }

    func shown(_ activities: [LiveActivity?], _ context: NotchContext = .init()) -> LiveActivity.Kind? {
        A.live(activities.compactMap { $0 }, context: context, now: now)?.kind
    }

    func moving(_ activities: [LiveActivity?], _ context: NotchContext = .init()) -> Bool? {
        if case .compact(_, let moving) = A.presentation(.init(activities: activities.compactMap { $0 }, context: context),
                                                         now: now) { return moving }
        return nil
    }

    // MARK: Media

    @Test("Music playing in the background takes the ear")
    func mediaInBackground() {
        #expect(shown([media()], .init(frontmost: "com.apple.mail")) == .media)
    }

    @Test("Media steps aside while its own app is in front — you are looking at the player already")
    func mediaAppInFront() {
        #expect(shown([media()], .init(frontmost: spotify)) == nil)
        // A browser playing a video counts as the player too (YouTube in Chrome in front: no media ear).
        let chrome = LiveActivity.media(track(bundle: "com.google.Chrome"), changedAt: now, smart: true)
        #expect(shown([chrome], .init(frontmost: "com.google.Chrome")) == nil)
        #expect(shown([chrome], .init(frontmost: spotify)) == .media)
    }

    /// Owner 2026-12-27, after a teammate force-quit Aethera because its pill sat on the game: "if the user does anything
    /// full screen, we vanish too".
    @Test("Over a full-screen app there is nothing, not even the mark — until Aethera is called")
    func fullScreen() {
        let film = NotchContext(fullScreen: true)
        func shows(_ i: A.Input) -> NotchPresentation { A.presentation(i, now: now) }
        #expect(shows(.init(context: film)) == .away)
        #expect(shows(.init(home: true, peek: .init(symbol: "brain", text: "News"), activities: [media()!, timer],
                            context: film)) == .away)
        for state in [NotchState.listening, .thinking, .result("Done"), .error("No")] {
            #expect(shows(.init(state: state, context: film)) == .busy)
        }
        #expect(shows(.init()) == .mark)
    }

    @MainActor
    @Test("The panel leaves and comes back once each time, and a call over a film brings it for as long as it lasts")
    func comesAndGoes() {
        let m = NotchModel()
        var seen: [Bool] = []
        m.onAway = { seen.append($0) }
        m.home = true
        m.context.fullScreen = true
        #expect(m.isAway && !m.home)
        m.context.frontmost = "com.valvesoftware.dota2"  // still the same game: nothing new to do
        m.state = .listening
        m.state = .transcribing
        #expect(!m.isAway)
        m.state = .idle
        m.context.fullScreen = false
        #expect(seen == [true, false, true, false])
    }

    @MainActor
    @Test("News waits for the end of the film; a song and the charger are old by then")
    func newsWaits() {
        let m = NotchModel()
        m.context.fullScreen = true
        m.showPeek(.init(symbol: "brain", text: "I'll remember that", mark: true, urgency: 2), for: 5)
        m.showPeek(.init(symbol: "battery.100.bolt", text: "Charging", urgency: 1, fleeting: true))
        m.showPeek(.song(track()))
        #expect(m.peek == nil)
        // The film ends while Aethera is answering: the news doesn't run out behind the answer.
        m.state = .result("Six o'clock")
        m.context.fullScreen = false
        #expect(m.peek == nil)
        m.state = .idle
        #expect(m.peek?.text == "I'll remember that" && m.peek?.seconds == 5 && m.peeksWaiting == 0)
    }

    @Test("The character moves for a few seconds after a play or a new song, then holds still while it keeps playing")
    func motionSettles() {
        #expect(moving([media(ago: 1)]) == true)
        #expect(moving([media(ago: Tokens.Live.mediaMoves + 1)]) == false)
        // The arbiter wakes exactly when they stop — no timer ticks in between.
        let fresh = media(ago: 1)!
        #expect(A.nextChange([fresh], now: now) == now.addingTimeInterval(Tokens.Live.mediaMoves - 1))
    }

    @Test("Paused media stays a few minutes (hover to resume), still and quiet, then leaves")
    func paused() {
        let pausedNow = media(playing: false, ago: 10)!
        #expect(pausedNow.value == .paused)
        #expect(shown([pausedNow]) == .media)
        #expect(moving([pausedNow]) == false)
        #expect(shown([media(playing: false, ago: Tokens.Live.pausedStays + 1)]) == nil)
        #expect(A.nextChange([pausedNow], now: now) == now.addingTimeInterval(Tokens.Live.pausedStays - 10))
    }

    @Test("Smart notch off: as before — media shows whenever it plays, even in front or full screen, always moving; paused media leaves at once")
    func notSmart() {
        let off = NotchContext(frontmost: spotify, fullScreen: false, smart: false)
        #expect(shown([media(ago: 3600, smart: false)], off) == .media)
        #expect(moving([media(ago: 3600, smart: false)], off) == true)
        #expect(media(playing: false, smart: false) == nil)
        #expect(A.nextChange([media(ago: 0, smart: false)!], now: now) == nil)
    }

    // MARK: Priorities

    @Test("Higher priority wins the ear: a timer, then media")
    func order() {
        #expect(shown([media(), timer]) == .timer)
        #expect(shown([timer, media()]) == .timer)
    }

    @Test("A timer leaves the ear when it runs out, and the arbiter wakes right then")
    func timerEnds() {
        let t = timer
        #expect(A.nextChange([t], now: now) == now.addingTimeInterval(300))
        #expect(A.live([t], context: .init(), now: now.addingTimeInterval(301)) == nil)
    }

    // MARK: Energy

    @Test("Screen off or locked, saving energy: nothing moves")
    func energy() {
        #expect(moving([media(ago: 1)], .init(screenOff: true)) == false)
        #expect(moving([media(ago: 1)], .init(saveEnergy: true)) == false)
        #expect(moving([timer], .init(saveEnergy: true)) == false)
        #expect(moving([timer]) == true)
    }

    // MARK: Song peeks

    func allows(_ activities: [LiveActivity?], _ context: NotchContext = .init(), state: NotchState = .idle,
                home: Bool = false) -> Bool {
        A.allowsSongPeek(.init(state: state, home: home, activities: activities.compactMap { $0 }, context: context),
                         now: now)
    }

    @Test("A new song peeks only where its ear would show: not with its app in front, not in full screen, not with the screen off")
    func songPeeks() {
        #expect(allows([media(ago: 0)], .init(frontmost: "com.apple.mail")))
        #expect(!allows([media(ago: 0)], .init(frontmost: spotify)))
        #expect(!allows([media(ago: 0)], .init(fullScreen: true)))
        #expect(!allows([media(ago: 0)], .init(screenOff: true)))
        #expect(!allows([media(ago: 0)], state: .listening))
        #expect(!allows([media(ago: 0)], home: true))
    }

    @Test("A new song still peeks while a timer holds the ear")
    func songPeekOverTimer() {
        #expect(allows([media(ago: 0), timer]))
    }

    @Test("Smart notch off: a new song peeks whenever Aethera is quiet, as before")
    func songPeeksNotSmart() {
        #expect(allows([media(ago: 0, smart: false)], .init(frontmost: spotify, fullScreen: true, smart: false)))
    }

    // MARK: What the notch shows

    @Test("Aethera's own work, the home view and news come before any live activity; nothing live = its mark")
    func layers() {
        let acts = [media(ago: 1)!]
        let peek = NotchModel.Peek(symbol: "battery.100.bolt", text: "Charging")
        #expect(A.presentation(.init(state: .listening, activities: acts), now: now) == .busy)
        #expect(A.presentation(.init(home: true, activities: acts), now: now) == .home)
        #expect(A.presentation(.init(peek: peek, activities: acts), now: now) == .peek(peek))
        #expect(A.presentation(.init(activities: acts, context: .init(frontmost: spotify)), now: now) == .mark)
        #expect(A.presentation(.init(), now: now) == .mark)
    }
}

/// The model wires the arbiter: the media's change time, the ear's width, the song peek gate.
@Suite("Smart notch model")
@MainActor
struct NotchModelArbiterTests {
    func track(_ id: String, playing: Bool = true) -> NotchModel.Track {
        .init(title: id, artist: "", app: "Spotify", playing: playing, duration: 200, position: 0, positionAt: .now,
              id: id, bundle: "com.spotify.client")
    }

    @Test("A play, a pause or a new track restarts the media's clock; a seek does not")
    func changedAt() {
        let m = NotchModel()
        m.track = track("a")
        let started = m.mediaChangedAt
        #expect(started > .distantPast)
        m.mediaChangedAt = .distantPast
        var seeked = track("a")
        seeked.position = 50
        m.track = seeked
        #expect(m.mediaChangedAt == .distantPast)
        m.track = track("a", playing: false)
        #expect(m.mediaChangedAt > .distantPast)
    }

    @Test("Media first seen already paused (a video paused hours ago when Aethera starts) shows nothing; pausing what plays does")
    func pausedAtLaunch() {
        let m = NotchModel()
        m.track = track("a", playing: false)
        #expect(m.mediaChangedAt == .distantPast && !m.hasLiveActivity)
        m.track = track("a")
        m.track = track("a", playing: false)
        #expect(m.hasLiveActivity)
    }

    @Test("Media with its app in front: the closed notch shows only Aethera's mark, in its small ear")
    func earFollowsArbiter() {
        let m = NotchModel()
        m.track = track("a")
        #expect(m.hasLiveActivity && m.rightEar == Tokens.Size.liveEarMedia)
        m.context = NotchContext(frontmost: "com.spotify.client")
        #expect(!m.hasLiveActivity && m.showsMarkOnly && m.rightEar == Tokens.Size.markWing)
    }

    @Test("A song peek asked for while its app is in front is dropped, not queued for later")
    func songPeekGate() {
        let m = NotchModel()
        m.context = NotchContext(frontmost: "com.spotify.client")
        m.track = track("a")
        m.showPeek(.song(track("a")))
        #expect(m.peek == nil)
        m.context = NotchContext(frontmost: "com.apple.mail")
        m.showPeek(.song(track("a")))
        #expect(m.peek?.music == true)
    }

    @Test("A video in Safari, reported by WebKit's helper process, still steps aside while Safari is in front")
    func browserHelperProcess() {
        let s: [String: Any] = ["bundleIdentifier": "com.apple.WebKit.GPU", "parentApplicationBundleIdentifier": "com.apple.Safari",
                                "playing": true, "title": "A video"]
        let t = MediaAdapter.track(from: s)
        #expect(t?.bundle == "com.apple.Safari" && t?.app == "Safari")
        let m = NotchModel()
        m.track = t
        m.context = NotchContext(frontmost: "com.apple.Safari")
        #expect(!m.hasLiveActivity)
    }
}

/// Full screen is read from the on-screen window list (levels and frames only — no Screen Recording permission).
@Suite("Full-screen check")
struct FullScreenTests {
    typealias W = NotchContextWatcher.Window
    // The owner's setup, recorded 2026-12-14: a 14" MacBook (1512×982, 32 pt camera housing) and a 3440×1440 monitor
    // left of it; Stage Manager on.
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let monitor = CGRect(x: -3440, y: -233, width: 3440, height: 1440)
    let me: pid_t = 1
    var menuBars: [W] {
        [W(layer: 24, pid: 99, bounds: CGRect(x: -3440, y: -233, width: 3440, height: 30)),
         W(layer: 24, pid: 99, bounds: CGRect(x: 0, y: 0, width: 1512, height: 33))]
    }
    let stage = W(layer: 0, pid: 7, bounds: CGRect(x: -3425, y: 207, width: 155, height: 108))

    func fills(_ windows: [W], _ display: CGRect, inset: CGFloat = 0) -> Bool {
        NotchContextWatcher.fillsScreen(windows, display: display, topInset: inset, ownPID: me)
    }

    @Test("Ordinary desktop with Stage Manager: nothing fills a screen")
    func desktop() {
        let claude = W(layer: 0, pid: 5, bounds: CGRect(x: -3164, y: -203, width: 3164, height: 1410))
        #expect(!fills(menuBars + [claude, stage], monitor))
        #expect(!fills(menuBars + [claude, stage], laptop, inset: 32))
    }

    @Test("A window filling the screen while its menu bar still shows is not full screen (a zoomed window)")
    func zoomedWindow() {
        let zoomed = W(layer: 0, pid: 5, bounds: CGRect(x: -3440, y: -203, width: 3440, height: 1410))
        #expect(!fills(menuBars + [zoomed], monitor))
    }

    @Test("A full-screen app: no menu bar on that screen and a window edge to edge — under the camera on a notched Mac")
    func fullScreenApp() {
        let movie = W(layer: 0, pid: 5, bounds: CGRect(x: 0, y: 32, width: 1512, height: 950))
        #expect(fills([menuBars[0], movie, stage], laptop, inset: 32))
        let video = W(layer: 0, pid: 5, bounds: monitor)
        #expect(fills([menuBars[1], video], monitor))
        // Full screen on the other display doesn't count for this one.
        #expect(!fills([menuBars[1], video], laptop, inset: 32))
    }

    /// Recorded on macOS 27.3, 2026-12-27: the notched screen keeps its menu bar in the list, under a strip of the same size.
    @Test("Full screen on a notched Mac: the menu bar is still listed, the Space tells")
    func notchedFullScreen() {
        let game = W(layer: 0, pid: 5, bounds: CGRect(x: 0, y: 33, width: 1512, height: 949))
        let strip = W(layer: 25, pid: 98, bounds: CGRect(x: 0, y: 0, width: 1512, height: 33), isApp: false)
        func gone(space: Bool, notch: CGDirectDisplayID, front: pid_t) -> Bool {
            let screens = [NotchContextWatcher.Screen(id: 1, bounds: laptop, topInset: 32, fullScreenSpace: space),
                           .init(id: 2, bounds: monitor, topInset: 0)]
            return NotchContextWatcher.fillsAScreen(menuBars + [strip, game], screens: screens, notch: notch, front: front,
                                                    ownPID: me)
        }
        #expect(gone(space: true, notch: 1, front: 6))
        // The same window on an ordinary desktop (a big one, the Dock hidden) is work, not a film.
        #expect(!gone(space: false, notch: 1, front: 5))
        // The notch on the other screen: gone only while the full-screen app is the one in use.
        #expect(gone(space: true, notch: 2, front: 5))
        #expect(!gone(space: true, notch: 2, front: 6))
    }

    @Test("Which screens show a full-screen Space, as macOS words it")
    func spaces() {
        let list: [[String: Any]] = [["Display Identifier": "A", "Current Space": ["type": 0]],
                                     ["Display Identifier": "B", "Current Space": ["type": 4]],
                                     ["Display Identifier": "C"]]
        #expect(FullScreenSpaces.screens(in: list) == ["B"])
        #expect(FullScreenSpaces.screens(in: []).isEmpty)
    }

    @Test("A game raises its window over the menu bar, which stays listed under it on the other screen too")
    func game() {
        for level in [25, 1000, Int(CGShieldingWindowLevel())] {
            let game = W(layer: level, pid: 5, bounds: monitor)
            #expect(fills(menuBars + [game, stage], monitor))
            #expect(!fills(menuBars + [game, stage], laptop, inset: 32))
        }
        // A little above ordinary windows, with the menu bar gone.
        #expect(fills([W(layer: 3, pid: 5, bounds: monitor)], monitor))
        // Under a menu bar that shows, it isn't full screen.
        #expect(!fills(menuBars + [W(layer: 3, pid: 5, bounds: monitor)], monitor))
    }

    @Test("A clear window that a helper or the Dock lays over the whole screen is not an app filling it")
    func overlay() {
        #expect(!fills(menuBars + [W(layer: 1000, pid: 5, bounds: monitor, isApp: false)], monitor))
        #expect(!fills([W(layer: 20, pid: 5, bounds: monitor, isApp: false)], monitor))
        #expect(!fills(menuBars + [W(layer: 25, pid: 5, bounds: CGRect(x: -3440, y: -233, width: 3440, height: 300))], monitor))
    }

    @Test("The app in use fills one screen: gone from the other too. A film left running there while you work here: not")
    func otherScreen() {
        let screens = [NotchContextWatcher.Screen(id: 1, bounds: laptop, topInset: 32), .init(id: 2, bounds: monitor, topInset: 0)]
        let film = W(layer: 0, pid: 5, bounds: monitor), mail = W(layer: 0, pid: 6, bounds: CGRect(x: 90, y: 60, width: 900, height: 700))
        func gone(notch: CGDirectDisplayID, front: pid_t) -> Bool {
            NotchContextWatcher.fillsAScreen([menuBars[1], film, mail], screens: screens, notch: notch, front: front, ownPID: me)
        }
        #expect(gone(notch: 1, front: 5))
        #expect(!gone(notch: 1, front: 6))
        // On the film's own screen it stays away, whatever is in front.
        #expect(gone(notch: 2, front: 6))
    }

    @Test("Aethera's own panel never counts")
    func ownPanel() {
        #expect(!fills([W(layer: 0, pid: me, bounds: monitor)], monitor))
    }
}
