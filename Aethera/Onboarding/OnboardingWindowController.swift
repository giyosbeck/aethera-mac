import AppKit
import SwiftUI

/// Hosts the onboarding flow in a normal, centred app window with a transparent title bar.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = OnboardingModel()
    private let settings: AppSettings
    private let placement: PlacementStore
    private let onPlacementChange: () -> Void
    private let onFinish: () -> Void

    init(settings: AppSettings, placement: PlacementStore, onPlacementChange: @escaping () -> Void,
         onFinish: @escaping () -> Void) {
        self.settings = settings
        self.placement = placement
        self.onPlacementChange = onPlacementChange
        self.onFinish = onFinish
    }

    func present() {
        let full = Tokens.Window.onboarding
        let size = CGSize(width: full.width, height: min(full.height, (NSScreen.main?.visibleFrame.height ?? full.height) - Tokens.Space.l))
        let finish = { [weak self] in
            self?.settings.onboardingCompleted = true
            self?.window?.close()
            self?.onFinish()
        }
        let view = OnboardingView(model: model, settings: settings, placement: placement, onPlacementChange: onPlacementChange,
                                  onFinish: { finish() }, height: size.height)
        let w = window ?? NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                   styleMask: [.titled, .closable, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: view)
        w.setContentSize(size)
        w.center()
        window = w
        if settings.onboardingCompleted { model.restartTour() }
        model.refresh()
        model.startPolling()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
    }
}
