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
    private let onCalibrate: (@escaping @MainActor (String) -> Void) async -> String
    private let onListening: (Bool) -> Void
    private let onOpen: (AppSection) -> Void

    init(settings: AppSettings, placement: PlacementStore, onPlacementChange: @escaping () -> Void,
         onCalibrate: @escaping (@escaping @MainActor (String) -> Void) async -> String,
         onListening: @escaping (Bool) -> Void, onOpen: @escaping (AppSection) -> Void) {
        self.settings = settings
        self.placement = placement
        self.onPlacementChange = onPlacementChange
        self.onCalibrate = onCalibrate
        self.onListening = onListening
        self.onOpen = onOpen
    }

    func present() {
        let view = OnboardingView(model: model, settings: settings, placement: placement,
                                  onPlacementChange: onPlacementChange, onCalibrate: onCalibrate,
                                  onListening: onListening, onOpen: onOpen) { [weak self] in
            self?.settings.onboardingCompleted = true
            self?.window?.close()
        }
        let w = window ?? NSWindow(contentRect: CGRect(origin: .zero, size: Tokens.Window.onboarding),
                                   styleMask: [.titled, .closable, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: view)
        w.center()
        window = w
        model.listening = settings.listeningEnabled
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
