import AppKit
import SwiftUI

/// Aethera Studio's window (owner 2026-12-27; "the app needs a UI", 2026-11-13). Aethera stays a menu-bar app — the Dock
/// icon shows only while this is open.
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
        Self.dress(w)
        w.isReleasedWhenClosed = false
        w.minSize = Tokens.Window.mainMin
        w.collectionBehavior = [.fullScreenPrimary]
        w.delegate = self
        w.contentView = NSHostingView(rootView: MainWindowView(state: state))
        if !w.setFrameUsingName(Self.frameName) { w.center() }
        w.setFrameAutosaveName(Self.frameName)
        return w
    }

    /// The Studio's window frame: no bar of its own; an empty toolbar sets the window's buttons in, onto the sidebar's glass.
    static func dress(_ w: NSWindow) {
        w.title = AppName.studio
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.titlebarSeparatorStyle = .none
        w.toolbar = NSToolbar()
        w.toolbarStyle = .unified
    }

    private static let frameName = "AetheraMainWindow"

    /// Files made meanwhile on the notch shelf or by Claude show up when the window is used again.
    func windowDidBecomeKey(_ notification: Notification) {
        Task { await state.loadWorks() }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
