import AppKit
import SwiftUI

/// `--selftest-notch DIR`: renders the notch in each state to PNGs (over a grey "menu bar") — checks the layout
/// without a second live Aethera on the owner's Mac.
@MainActor
enum NotchSnapshots {
    private static let files = ["Notes", "Mail", "Music", "Maps"].map { URL(filePath: "/System/Applications/\($0).app") }

    /// A screen without a hardware notch: the floating pill.
    private static func pill(_ setup: @escaping (NotchModel) -> Void) -> (NotchModel) -> Void {
        { m in m.hasNotch = false; m.collapsedSize = Tokens.Size.virtualNotch; setup(m) }
    }

    static func render(to dir: URL) async {
        ShelfStore.persists = false
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let home = NotchHome()
        await home.refresh()
        let notch = CGSize(width: 185, height: 32)
        let cases: [(String, (NotchModel) -> Void)] = [
            ("1-idle", { _ in }),
            ("1b-idle-no-notch", pill { _ in }),
            ("n1-home", pill { $0.home = true }),
            ("n2-shelf", pill { m in m.home = true; m.tab = .shelf; m.shelf = Self.files }),
            ("n3-listening", pill { m in m.state = .listening; m.levels = (0..<24).map { Float(abs(sin(Double($0) / 3))) } }),
            ("n4-card", pill { m in
                m.state = .result("x")
                m.card = .result(for: .fileQuery, spoken: "You have three PDFs in Downloads.",
                                 facts: "3 files in Downloads, newest: invoice.pdf; contract.pdf; menu.pdf.")
            }),
            ("n5-own-news", pill { m in
                m.showPeek(.init(symbol: "brain", text: "I'll remember that", detail: "Calls only after ten in the morning.",
                                 mark: true, urgency: 2), for: 60)
            }),
            ("n6-song", pill { m in
                let t = NotchModel.Track(title: "I Wonder", artist: "Kanye West", app: "Spotify", playing: true,
                                         duration: 243, position: 3, positionAt: .now, id: "n")
                m.track = t
                m.showPeek(.song(t), for: 60)
            }),
            ("n7-music", pill { m in
                m.track = .init(title: "t", artist: "a", app: "Spotify", playing: true, duration: 243, position: 3,
                                positionAt: .now, id: "n")
            }),
            ("n8-broad-shoulders", pill { m in m.look = .keeper; m.state = .result("Timer set for 10 minutes.") }),
            ("3j-home-broad-shoulders", { $0.home = true; $0.look = .keeper }),
            ("3k-two-timers", { m in
                m.home = true
                m.timerEnds = [Date.now.addingTimeInterval(272), Date.now.addingTimeInterval(1500)]
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x")
            }),
            ("3l-shelf-full", { m in m.home = true; m.tab = .shelf; m.shelf = Self.files }),
            ("2-live-timer", { $0.timerEnds = [Date.now.addingTimeInterval(272)] }),
            ("3-home", { m in
                m.home = true
                m.timerEnds = [Date.now.addingTimeInterval(272)]
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x")
            }),
            ("3b-shelf", { m in
                m.home = true
                m.tab = .shelf
                m.shelf = [URL(fileURLWithPath: "/System/Applications/Notes.app"),
                           URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")]
            }),
            ("3f-shelf-video-ask", { m in
                m.home = true
                m.tab = .shelf
                m.mediaJob = ShelfMediaJob(url: URL(fileURLWithPath: NSHomeDirectory() + "/Movies/Intervyu.mp4"))
            }),
            ("3g-shelf-video-working", { m in
                m.home = true
                m.tab = .shelf
                m.mediaJob = ShelfMediaJob(url: URL(fileURLWithPath: NSHomeDirectory() + "/Movies/Intervyu.mp4"),
                                           phase: .working(0.42))
            }),
            ("3c-live-music", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x")
            }),
            ("3d-peek", { m in
                let level = 84  // same localized text as PowerWatcher
                m.showPeek(.init(symbol: "battery.100.bolt", text: String(localized: "Charging · \(level)%"), good: true), for: 60) }),
            ("3e-peek-song", { m in
                let t = NotchModel.Track(title: "I Wonder", artist: "Kanye West", app: "Spotify", playing: true,
                                         duration: 243, position: 3, positionAt: .now, id: "y")
                m.track = t
                m.artwork = NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app")
                m.showPeek(.song(t), for: 60)
            }),
            ("3f-peek-song-long", { m in
                let t = NotchModel.Track(title: "Through the Wire (Live at Abbey Road Studios, 2026 Remaster)",
                                         artist: "Kanye West, Syleena Johnson", app: "Spotify", playing: true,
                                         duration: 243, position: 3, positionAt: .now, id: "z")
                m.track = t
                m.showPeek(.song(t), for: 60)
            }),
            ("3c2-live-video", { m in
                m.track = .init(title: "Interview", artist: "Channel", app: "Google Chrome", playing: true, duration: 600,
                                position: 30, positionAt: .now, id: "v")
                m.artwork = NSImage(size: NSSize(width: 320, height: 180), flipped: false) { r in
                    NSColor.systemTeal.setFill(); r.fill(); return true
                }
            }),
            // Smart notch (NotchArbiter): the same music in each situation.
            ("3c3-music-still", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.mediaChangedAt = Date.now.addingTimeInterval(-60)  // playing a minute: the character holds still
            }),
            ("3c4-music-app-in-front", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.context = NotchContext(frontmost: "com.spotify.client")  // only the mark: you're in the player
            }),
            ("3c5-music-paused", { m in
                let t = NotchModel.Track(title: "Midnight City", artist: "M83", app: "Spotify", playing: true,
                                         duration: 243, position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.track = t
                var paused = t
                paused.playing = false
                m.track = paused  // paused just now: it stays a few minutes, still
            }),
            ("3c6-video-full-screen", { m in
                m.track = .init(title: "Interview", artist: "Channel", app: "Google Chrome", playing: true, duration: 600,
                                position: 30, positionAt: .now, id: "v", bundle: "com.google.Chrome")
                m.context = NotchContext(frontmost: "org.videolan.vlc", fullScreen: true)  // only the mark
            }),
            ("3c8-music-smart-off-app-in-front", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.context = NotchContext(frontmost: "com.spotify.client", smart: false)  // as before: shown
            }),
            ("4-listening", { $0.state = .listening; $0.levels = (0..<24).map { Float(abs(sin(Double($0) / 3))) } }),
            ("4b-thinking", { $0.state = .thinking }),
            ("4c-said", { $0.state = .result("Timer set for 10 minutes.") }),
            ("7-result-files", {
                $0.state = .result("x")
                $0.card = .result(for: .fileQuery, spoken: "You have three PDFs in Downloads.",
                                  facts: "3 PDFs in Downloads, newest: invoice-old.pdf; contract.pdf; menu.pdf.")
            }),
            ("8-answer", {
                $0.state = .listening
                $0.card = .result(for: .answer, spoken: "Telegram's tinyasr hears you on this Mac; the AI you connected understands your commands and words my replies.", facts: "")
            }),
            ("9b-copy", {
                $0.state = .result("x")
                $0.card = .copy("Send the contract to Lola by Friday and ask her to sign the second page as well.")
            }),
            ("4d-dictating", {
                $0.dictating = true
                $0.state = .listening
                $0.levels = (0..<24).map { Float(abs(sin(Double($0) / 3))) }
            }),
            ("4e-dictated", {
                $0.dictating = true
                $0.state = .result("Send the contract to Lola by Friday.")
            }),
            ("4f-error", { $0.state = .error("No microphone") }),
            ("3h-home-quiet", { $0.home = true }),
            ("3i-peek-own-news", { m in
                m.showPeek(.init(symbol: "brain", text: "I'll remember that", detail: "Calls only after ten in the morning.",
                                 mark: true, urgency: 2), for: 60)
            }),
            ("9-problem", {
                $0.state = .result("x")
                $0.card = .result(for: .fileFind, spoken: "I couldn't find a file called budget.",
                                  facts: "Couldn't find budget.")
            }),
        ]
        for (name, setup) in cases {
            let model = NotchModel()
            model.collapsedSize = notch
            setup(model)
            // The greeting shows where no player runs, whatever runs on this Mac.
            guard let png = png(model, home: name.hasPrefix("3h") ? NotchHome() : home, notch: notch) else { continue }
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
        }
        for (name, view) in FaceSnapshots.sheets {
            try? png(view)?.write(to: dir.appendingPathComponent("\(name).png"))
        }
        print("notch snapshots: \(dir.path)")
    }

    /// One notch state over a grey "menu bar", the hardware notch drawn on top.
    static func png(_ model: NotchModel, home: NotchHome, notch: CGSize) -> Data? {
        GlassRendering.flat = true  // no backdrop for glass in ImageRenderer
        let view = ZStack(alignment: .top) {
            Color(white: 0.75)
            Color(white: 0.9).frame(height: notch.height)  // the menu bar
            NotchView(model: model, home: home)
            // The hardware notch covers whatever is drawn under it — dark grey here, so the snapshot shows
            // what stays visible beside it.
            if model.hasNotch { Color(white: 0.22).frame(width: notch.width, height: notch.height) }
        }
        .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height)
        .environment(\.colorScheme, .dark)
        return png(view)
    }

    private static func png(_ view: some View) -> Data? {
        let renderer = ImageRenderer(content: view.environment(\.faceIsStill, true))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }
}
