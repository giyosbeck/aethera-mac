import AppKit
import SwiftUI

/// `--selftest-notch-cost [SECONDS] [--out FILE]`: what the closed notch costs while nothing happens and while media
/// plays. Shows the real NotchView in a visible panel like the notch's own (bottom-left of the main screen, so it is
/// really drawn — an occluded window would measure a vacuous zero) and records, per phase, this process's CPU time,
/// the frames the character and the media bars drew, and WindowServer's CPU over the same time (it composites the
/// glass; other apps on screen move it too, so read it as a hint). Nothing else of the app starts.
@MainActor
enum NotchCostSelfTest {
    static func run(_ args: [String]) async {
        let seconds = args.firstIndex(of: "--selftest-notch-cost").flatMap { i in
            args.indices.contains(i + 1) ? Double(args[i + 1]) : nil
        } ?? 30
        let notch = CGSize(width: 185, height: 32)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: Tokens.Size.panelMax),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        if let screen = NSScreen.main { panel.setFrameOrigin(screen.visibleFrame.origin) }
        panel.orderFrontRegardless()
        let home = NotchHome()
        let artwork = NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app")

        func model(_ setup: (NotchModel) -> Void = { _ in }) -> NotchModel {
            let m = NotchModel()
            m.collapsedSize = notch
            setup(m)
            return m
        }
        func playing(_ m: NotchModel) {
            m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243,
                            position: 81, positionAt: .now, id: "cost", bundle: "com.spotify.client")
            m.artwork = artwork
        }
        func host(_ m: NotchModel) {
            panel.contentView = NSHostingView(rootView: NotchView(model: m, home: home)
                .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height, alignment: .top))
        }

        var rows: [String] = []
        func measure(_ name: String, settle: TimeInterval = 3) async {
            try? await Task.sleep(for: .seconds(settle))
            let ws0 = windowServerSeconds()
            let cpu0 = cpuSeconds(), avatar0 = AvatarPainter.draws, bars0 = MusicBars.frames, t0 = Date()
            try? await Task.sleep(for: .seconds(seconds))
            let wall = Date().timeIntervalSince(t0)
            let cpu = cpuSeconds() - cpu0
            let avatar = AvatarPainter.draws - avatar0, bars = MusicBars.frames - bars0
            let ws = windowServerSeconds().flatMap { end in ws0.map { end - $0 } }
            let row = String(format: "{\"phase\":\"%@\",\"seconds\":%.1f,\"cpu_percent\":%.3f,\"avatar_frames\":%d,\"bar_frames\":%d,\"windowserver_cpu_percent\":%@}",
                             name, wall, 100 * cpu / wall, avatar, bars,
                             ws.map { String(format: "%.2f", 100 * $0 / wall) } ?? "null")
            print(row)
            fflush(stdout)
            rows.append(row)
        }

        panel.contentView = NSHostingView(rootView: Color.clear)
        await measure("empty panel (process floor)")
        host(model())
        await measure("closed notch, idle (mark blinks)")
        // Media started 10 s before the phase: past any first moments of motion, the steady state it keeps for an hour.
        host(model(playing))
        await measure("closed notch, media playing in the background", settle: 10)
        // Smart notch off: what every build did before it — the bars move for as long as anything plays.
        host(model { playing($0); $0.context = NotchContext(smart: false) })
        await measure("smart notch off: media playing (as before)", settle: 10)
        host(model { playing($0); $0.context = NotchContext(frontmost: "com.spotify.client") })
        await measure("media playing, its app in front")
        host(model { playing($0); $0.context = NotchContext(fullScreen: true) })
        await measure("media playing, an app full screen")
        host(model { playing($0); $0.context = NotchContext(screenOff: true) })
        await measure("media playing, screen off or locked")
        host(model { m in
            m.research = .init(topic: "Bridge II", step: "Reading", progress: 0.42, started: .now)
        })
        await measure("research running (the character thinks)")
        host(model { m in
            m.research = .init(topic: "Bridge II", step: "Reading", progress: 0.42, started: .now)
            m.context = NotchContext(saveEnergy: true)
        })
        await measure("research running, saving energy")
        host(model { $0.timerEnds = [Date.now.addingTimeInterval(3600)] })
        await measure("closed notch, timer counting down")
        panel.orderOut(nil)
        if let i = args.firstIndex(of: "--out"), args.indices.contains(i + 1) {
            try? rows.joined(separator: "\n").write(toFile: args[i + 1], atomically: true, encoding: .utf8)
        }
    }

    /// User + system CPU time of this process so far.
    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    /// WindowServer's CPU time so far, from `ps` ("MMM:SS.ss"); nil when it can't be read.
    private static func windowServerSeconds() -> Double? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-A", "-o", "time=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let line = String(decoding: data, as: UTF8.self).split(separator: "\n")
            .first { $0.hasSuffix("/WindowServer") }
        guard let time = line?.split(separator: " ").first else { return nil }
        let parts = time.split(separator: ":").compactMap { Double($0) }
        return parts.reversed().enumerated().reduce(0) { $0 + $1.element * pow(60, Double($1.offset)) }
    }
}
