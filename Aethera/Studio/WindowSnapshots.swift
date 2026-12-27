import AppKit
import SwiftUI

/// `Aethera --selftest-window DIR`: every page of the Studio and every step of the tour as PNG, light and dark, filled with
/// demo data (`StudioDemo`) — a layout check that needs no permission. Panes are flat here: a drawn picture has no glass
/// (`--selftest-studio-shots` photographs the real thing).
@MainActor
enum WindowSnapshots {
    static func render(to dir: URL) async {
        GlassRendering.flat = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let demo = await StudioDemo.make()
        defer { demo.clean() }
        let state = demo.state
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = appearance == .aqua ? "light" : "dark"
            for section in AppSection.allCases {
                state.section = section
                await snapshot(MainWindowView(state: state), appearance: appearance,
                               to: dir.appendingPathComponent("\(section.rawValue)-\(mode).png"))
            }
            // Settings, tall enough to show a whole tab.
            state.section = .settings
            for tab in SettingsTab.allCases {
                state.settingsTab = tab
                await snapshot(MainWindowView(state: state), appearance: appearance,
                               to: dir.appendingPathComponent("settings-\(tab.rawValue)-\(mode).png"),
                               size: CGSize(width: Tokens.Window.main.width, height: Tokens.Window.main.height * 2))
            }
            state.settingsTab = .general
        }
        // The Dictations page's editor tabs (Words shows this Mac's own file).
        state.section = .dictations
        for tab in DictationTab.allCases where tab != .history {
            state.dictationTab = tab
            await snapshot(MainWindowView(state: state), appearance: .aqua,
                           to: dir.appendingPathComponent("dictations-\(tab.rawValue)-light.png"))
        }
        await renderTour(demo, to: dir)
        print("{\"window_snapshots\":\"\(dir.path)\"}")
    }

    /// Every onboarding step, the screen step forced on.
    private static func renderTour(_ demo: StudioDemo, to dir: URL) async {
        for step in OnboardingModel.Step.allCases {
            demo.defaults.set(step.rawValue, forKey: "onboarding.step")
            let view = OnboardingView(model: OnboardingModel(defaults: demo.defaults), settings: demo.state.settings,
                                      placement: demo.state.placement, onPlacementChange: {}, onFinish: {})
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let name = "onboarding-\(step)-\(appearance == .aqua ? "light" : "dark").png"
                await snapshot(view, appearance: appearance, to: dir.appendingPathComponent(name),
                               size: Tokens.Window.onboarding, settle: step == .cloud ? .seconds(3) : .milliseconds(700))
            }
        }
    }

    /// `settle`: how long the view gets to load before the picture (the AI step reads the Keychain first).
    private static func snapshot(_ view: some View, appearance: NSAppearance.Name, to url: URL,
                                 size: CGSize = Tokens.Window.main, settle: Duration = .milliseconds(700)) async {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: settle)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
