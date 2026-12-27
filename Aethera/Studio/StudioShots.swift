#if DEBUG
import AppKit
import SwiftUI

/// `Aethera --selftest-studio-shots DIR [--only NAME]` (Debug builds): the real windows with real Liquid Glass, light and dark, photographed
/// by macOS (`--selftest-window` pictures have no glass). Demo data only. The window opens under the others, without
/// taking the keyboard; the shell it runs from needs the Screen Recording permission.
@MainActor
enum StudioShots {
    /// Looks active without being it: in an inactive window macOS greys the glass, the sidebar and the main buttons. The two
    /// underscored methods are AppKit's own answer to "draw as active?", so this file is in Debug builds only.
    private final class ShotWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc(_hasActiveAppearance) dynamic func shotHasActiveAppearance() -> Bool { true }
        @objc(_hasKeyAppearance) dynamic func shotHasKeyAppearance() -> Bool { true }
        @objc(_hasMainAppearance) dynamic func shotHasMainAppearance() -> Bool { true }
    }

    static func run(_ args: [String], to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        let demo = await StudioDemo.make()
        defer { demo.clean() }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = appearance == .aqua ? "light" : "dark"
            let window = open(MainWindowView(state: demo.state), size: Tokens.Window.main, appearance, dress: MainWindowController.dress)
            for section in AppSection.allCases where only == nil || only == section.rawValue {
                demo.state.section = section
                await shoot(window, to: dir.appendingPathComponent("\(section.rawValue)-\(mode).png"))
            }
            window.orderOut(nil)
            for step in OnboardingModel.Step.allCases where only == nil || only == "onboarding" {
                demo.defaults.set(step.rawValue, forKey: "onboarding.step")
                let tour = open(OnboardingView(model: OnboardingModel(defaults: demo.defaults), settings: demo.state.settings,
                                               placement: demo.state.placement, onPlacementChange: {}, onFinish: {}),
                                size: Tokens.Window.onboarding, appearance)
                await shoot(tour, to: dir.appendingPathComponent("onboarding-\(step)-\(mode).png"))
                tour.orderOut(nil)
            }
        }
        if only == nil || only == "notch" { await notch(to: dir) }
        print("{\"studio_shots\":\"\(dir.path)\"}")
    }

    /// The open notch over a bright page: its glass and the buttons on it.
    private static func notch(to dir: URL) async {
        ShelfStore.persists = false
        let home = NotchHome()
        let states: [(String, (NotchModel) -> Void)] = [
            ("home", { m in
                m.home = true
                m.timerEnds = [Date.now.addingTimeInterval(272)]
                m.track = .init(title: "Midnight City", artist: "M83", app: "Spotify", playing: true, duration: 243, position: 81,
                                positionAt: .now, id: "x")
            }),
            ("card", { m in
                m.state = .result("x")
                m.card = .result(for: .fileQuery, spoken: "You have three PDFs in Downloads.",
                                 facts: "3 files in Downloads, newest: invoice.pdf; contract.pdf; menu.pdf.")
            }),
        ]
        for (name, setup) in states {
            let model = NotchModel()
            model.hasNotch = false
            model.collapsedSize = Tokens.Size.virtualNotch
            setup(model)
            let page = LinearGradient(colors: [.white, .orange.opacity(0.7), .blue.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            let view = ZStack(alignment: .top) {
                page
                NotchView(model: model, home: home)
            }
            .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height)
            .environment(\.faceIsStill, true)
            let window = open(view, size: Tokens.Size.panelMax, .darkAqua)
            await shoot(window, to: dir.appendingPathComponent("notch-\(name).png"))
            window.orderOut(nil)
        }
    }

    private static func open(_ view: some View, size: CGSize, _ appearance: NSAppearance.Name,
                             dress: (NSWindow) -> Void = { _ in }) -> NSWindow {
        let w = ShotWindow(contentRect: CGRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: appearance)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        dress(w)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
        w.setContentSize(size)
        w.center()
        w.orderBack(nil)
        // Tells the views they are in an active window; the keyboard stays with the owner's app.
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: w)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w)
        return w
    }

    private static func shoot(_ window: NSWindow, to url: URL) async {
        try? await Task.sleep(for: .milliseconds(1200))
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        do { try camera.run() } catch { print("{\"error\":\"screencapture\"}"); return }
        while camera.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
#endif
