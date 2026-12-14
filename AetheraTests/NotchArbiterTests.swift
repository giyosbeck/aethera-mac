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

    var recording: LiveActivity {
        .notes(.init(recording: true, title: "Taking notes", step: "Recording", progress: 0, started: now))
    }
    var research: LiveActivity {
        .research(.init(topic: "Bridge II", step: "Reading", progress: 0.4, started: now))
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

    @Test("A full-screen app hides media (a movie needs no ear), and nothing moves over it")
    func fullScreen() {
        #expect(shown([media()], .init(fullScreen: true)) == nil)
        #expect(shown([media(), timer], .init(fullScreen: true)) == .timer)
        #expect(moving([timer], .init(fullScreen: true)) == false)
    }

    @Test("The bars move for a few seconds after a play or a new song, then hold still while it keeps playing")
    func barsSettle() {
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

    @Test("Smart notch off: as before — media shows whenever it plays, even in front or full screen, bars always moving; paused media leaves at once")
    func notSmart() {
        let off = NotchContext(frontmost: spotify, fullScreen: false, smart: false)
        #expect(shown([media(ago: 3600, smart: false)], off) == .media)
        #expect(moving([media(ago: 3600, smart: false)], off) == true)
        #expect(media(playing: false, smart: false) == nil)
        #expect(A.nextChange([media(ago: 0, smart: false)!], now: now) == nil)
    }

    // MARK: Priorities

    /// The owner must always see a call is being recorded (Notes, 2026-11-20).
    @Test("A recording outranks everything and stays in every situation, full screen included")
    func recordingWins() {
        #expect(shown([media(), timer, research, recording]) == .recording)
        #expect(shown([media(), recording], .init(frontmost: spotify, fullScreen: true)) == .recording)
    }

    @Test("Higher priority wins the ear: a note being written, a timer, a research, then media")
    func order() {
        let writing = LiveActivity.notes(.init(recording: false, title: "Call", step: "Transcribing", progress: 0.3,
                                               started: now))
        #expect(shown([media(), research, timer, writing]) == .note)
        #expect(shown([media(), research, timer]) == .timer)
        #expect(shown([media(), research]) == .research)
    }

    /// Owner 2026-11-14: "while research runs, keep showing it, even when the notch shrinks".
    @Test("A research stays while it runs, over a full-screen app too")
    func researchStays() {
        #expect(shown([research], .init(fullScreen: true)) == .research)
        #expect(shown([research], .init(frontmost: spotify)) == .research)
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
        #expect(moving([research], .init(saveEnergy: true)) == false)
        #expect(moving([research]) == true)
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

    @Test("A song never covers a recording; other news still can")
    func songPeekUnderRecording() {
        #expect(!allows([media(ago: 0), recording]))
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
        #expect(A.presentation(.init(browserOpen: true, activities: acts), now: now) == .busy)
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

/// A character that holds still (screen off, full screen, saving energy) is drawn once — never stuck mid-blink, which
/// looked asleep beside a recording in the first snapshot.
@Suite("Still character")
struct StillCharacterTests {
    @Test("Frozen at any moment, its eyes are open for both blink rhythms")
    func eyesOpen() {
        for step in 0..<2000 {
            let still = AvatarClock.still(near: Date(timeIntervalSinceReferenceDate: 1_000_000 + Double(step) * 0.013))
            let t = still.now.timeIntervalSinceReferenceDate
            #expect(AvatarPose.blink(t, period: Tokens.Avatar.blinkPeriod) == 1)
            #expect(AvatarPose.blink(t, period: Tokens.Avatar.blinkPeriodBusy) == 1)
        }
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

    @Test("Aethera's own panel never counts")
    func ownPanel() {
        #expect(!fills([W(layer: 0, pid: me, bounds: monitor)], monitor))
    }
}
