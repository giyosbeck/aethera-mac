import AppKit
import SwiftUI

/// The Aethera window: conversations, Aethera's browser, Telegram, dictations, files, memory and skills (owner
/// 2026-11-13: "the app needs a UI"). Aethera stays a menu-bar app — the Dock icon shows only while this is open.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    /// Set at launch, so Aethera ("open the app") and the notch can open it.
    static weak var shared: MainWindowController?

    let state: AppWindowState
    private var window: NSWindow?

    init(state: AppWindowState) {
        self.state = state
        super.init()
        Self.shared = self
    }

    var isVisible: Bool { window?.isVisible == true }

    func present(_ section: AppSection? = nil) {
        if let section { state.section = section }
        let w = window ?? makeWindow()
        window = w
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        Task { await state.refresh() }
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: Tokens.Window.main),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Aethera"
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.minSize = Tokens.Window.mainMin
        w.collectionBehavior = [.fullScreenPrimary]
        w.delegate = self
        w.contentView = NSHostingView(rootView: MainWindowView(state: state))
        if !w.setFrameUsingName(Self.frameName) { w.center() }
        w.setFrameAutosaveName(Self.frameName)
        return w
    }

    private static let frameName = "AetheraMainWindow"

    func windowWillClose(_ notification: Notification) {
        state.windowClosed()
        NSApp.setActivationPolicy(.accessory)
    }
}
