import AppKit
import SwiftUI

/// `--selftest-notch DIR`: renders the notch in each state to PNGs (over a grey "menu bar") — checks the layout
/// without a second live Aethera on the owner's Mac.
@MainActor
enum NotchSnapshots {
    static func render(to dir: URL) async {
        ShelfStore.persists = false
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let home = NotchHome()
        await home.refresh()
        let notch = CGSize(width: 185, height: 32)
        let cases: [(String, (NotchModel) -> Void)] = [
            ("1-idle", { _ in }),
            ("1b-idle-no-notch", { m in m.hasNotch = false; m.collapsedSize = Tokens.Size.virtualNotch }),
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
                m.mediaChangedAt = Date.now.addingTimeInterval(-60)  // playing a minute: the bars hold still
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
            ("3c7-recording-full-screen-over-music", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.notes = .init(recording: true, title: "Taking notes", step: "Recording", progress: 0,
                                started: Date.now.addingTimeInterval(-754))
                m.context = NotchContext(fullScreen: true)  // the recording stays, still
            }),
            ("3c8-music-smart-off-app-in-front", { m in
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                                position: 81, positionAt: .now, id: "x", bundle: "com.spotify.client")
                m.context = NotchContext(frontmost: "com.spotify.client", smart: false)  // as before: shown
            }),
            ("3g-live-research", { m in
                m.research = .init(topic: "Bridge II", step: "Reading source 4: bridgell.uz", progress: 0.42, started: .now)
            }),
            ("3h-home-research", { m in
                m.home = true
                m.tab = .research
                m.research = .init(topic: "Bridge II company in Uzbekistan", step: "Reading source 4: bridgell.uz",
                                   progress: 0.42, started: Date.now.addingTimeInterval(-95))
            }),
            ("4-listening", { $0.state = .listening; $0.levels = (0..<24).map { Float(abs(sin(Double($0) / 3))) } }),
            ("4b-thinking", { $0.state = .thinking }),
            ("4c-said", { $0.state = .result("Timer set for 10 minutes.") }),
            ("5-confirm-trash", {
                $0.state = .listening
                $0.card = .confirm("trash.fill", "Shall I move these 3 files to the Trash?",
                                   items: ["invoice-old.pdf", "invoice-old (1).pdf", "invoice-draft.docx"])
            }),
            ("6-confirm-mail", {
                $0.state = .result("x")
                $0.card = .confirm("envelope.fill", "Send an email to Lola Karimova?", detail: "I'm running 10 minutes late")
            }),
            ("7-result-tabs", {
                $0.state = .result("x")
                $0.card = .result(for: .browserTabs, spoken: "You have four tabs open in Chrome.",
                                  facts: "4 tabs open in Google Chrome: Inbox (3); YouTube; Aethera docs; Weather.")
            }),
            ("8-answer", {
                $0.state = .listening
                $0.card = .result(for: .answer, spoken: "I run entirely on this Mac: Qwen 2B understands your commands, the 4B words my replies, and Telegram's tinyasr hears you.", facts: "")
            }),
            ("9b-copy", {
                $0.state = .result("x")
                $0.card = .copy("Send the contract to Lola by Friday and ask her to sign the second page as well.")
            }),
            ("3i-live-notes-recording", { m in
                m.notes = .init(recording: true, title: "Taking notes", step: "Recording", progress: 0,
                                started: Date.now.addingTimeInterval(-754))
            }),
            ("3j-live-notes-writing", { m in
                m.notes = .init(recording: false, title: "Interview", step: "Transcribing", progress: 0.37, started: .now)
            }),
            ("3k-home-notes-recording", { m in
                m.home = true
                m.notes = .init(recording: true, title: "Taking notes", step: "Recording", progress: 0,
                                started: Date.now.addingTimeInterval(-754))
            }),
            ("9c-note-ready", {
                $0.state = .result("x")
                $0.card = .note(title: "Warehouse budget review",
                                firstLines: "Me: Let's go through the warehouse budget. · Speaker 1: The rent went up to 4,200 a month. · Me: Then we move the shelves by Friday.",
                                transcript: "…", page: URL(fileURLWithPath: "/tmp/note.html"))
            }),
            ("9-problem", {
                $0.state = .result("x")
                $0.card = .result(for: .uiClick, spoken: "I couldn't find a Save button in Finder.",
                                  facts: "Couldn't find Save in Finder.")
            }),
        ]
        for (name, setup) in cases {
            let model = NotchModel()
            model.collapsedSize = notch
            setup(model)
            guard let png = png(model, home: home, notch: notch) else { continue }
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
        }
        AvatarSnapshots.render(to: dir.appendingPathComponent("avatar"), home: home, notch: notch)
        print("notch snapshots: \(dir.path)")
    }

    /// One notch state over a grey "menu bar", the hardware notch drawn on top. `clock` freezes the character.
    static func png(_ model: NotchModel, home: NotchHome, notch: CGSize, clock: AvatarClock? = nil) -> Data? {
        NotchSurface.solid = true  // no backdrop for glass in ImageRenderer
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
        .environment(\.avatarClock, clock)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }
}
