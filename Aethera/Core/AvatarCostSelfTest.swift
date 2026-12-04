import AppKit
import SwiftUI

/// `--selftest-avatar-cost [SECONDS]`: what Aethera's character costs on screen. Shows the real NotchView in a
/// visible panel like the notch's own (bottom-left of the main screen, so it is really drawn — an occluded window
/// would measure a vacuous zero) and records, per phase, this process's CPU time and how many frames the character
/// drew. Nothing else of the app starts (no microphone, hotkeys or models).
@MainActor
enum AvatarCostSelfTest {
    static func run(_ args: [String]) async {
        let seconds = args.firstIndex(of: "--selftest-avatar-cost").flatMap { i in
            args.indices.contains(i + 1) ? Double(args[i + 1]) : nil
        } ?? 60
        let short = max(10, seconds / 2)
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

        func model(_ setup: (NotchModel) -> Void = { _ in }) -> NotchModel {
            let m = NotchModel()
            m.collapsedSize = notch
            setup(m)
            return m
        }
        func host(_ view: some View, sleepAfter: TimeInterval = Tokens.Avatar.sleepAfter) {
            panel.contentView = NSHostingView(rootView: view.environment(\.avatarSleepAfter, sleepAfter)
                .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height, alignment: .top))
        }

        var rows: [String] = []
        func measure(_ name: String, _ duration: TimeInterval, settle: TimeInterval = 2) async {
            try? await Task.sleep(for: .seconds(settle))
            let cpu0 = cpuSeconds(), draws0 = AvatarPainter.draws, t0 = Date()
            try? await Task.sleep(for: .seconds(duration))
            let wall = Date().timeIntervalSince(t0)
            let cpu = cpuSeconds() - cpu0
            let draws = AvatarPainter.draws - draws0
            let row = String(format: "{\"phase\":\"%@\",\"seconds\":%.1f,\"cpu_percent\":%.3f,\"avatar_frames\":%d,\"frames_per_s\":%.2f}",
                             name, wall, 100 * cpu / wall, draws, Double(draws) / wall)
            print(row)
            fflush(stdout)
            rows.append(row)
        }

        host(Color.clear)
        await measure("empty panel (process floor)", short)
        host(NotchView(model: model(), home: home))
        await measure("closed notch, idle (blinks only)", seconds)
        // Falls asleep after 3 s instead of 3 minutes, so the phase measures sleep itself.
        host(NotchView(model: model(), home: home), sleepAfter: 3)
        await measure("closed notch, asleep", seconds, settle: 5)
        host(NotchView(model: model { $0.state = .thinking }, home: home))
        await measure("open, thinking (control: 12 fps)", short)
        host(NotchView(model: model { m in
            m.notes = .init(recording: true, title: "Taking notes", step: "Recording", progress: 0, started: .now)
        }, home: home))
        await measure("closed notch, recording a call (blinks only)", short)
        host(HStack { AetheraGlyph(mood: .thinking) }.padding().background(Tokens.Color.notch))
        await measure("old AE glyph, thinking (before)", short)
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
}
