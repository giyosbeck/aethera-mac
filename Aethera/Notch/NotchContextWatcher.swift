import AppKit
import CoreGraphics

/// Keeps `NotchModel.context` current from system events — nothing is polled. It looks again only when the app in
/// front changes, a Space changes (an app entering or leaving full screen gets its own), displays sleep, wake or
/// change, the Mac locks or unlocks, the power source, Low Power Mode, the Mac's temperature or Reduce Motion
/// change, or Settings → Smart notch is switched.
@MainActor
final class NotchContextWatcher {
    /// Settings → Smart notch (AppSettings writes it and posts `smartChanged`).
    nonisolated static let smartKey = "notch.smart"
    nonisolated static let smartChanged = Notification.Name("AetheraSmartNotchChanged")

    private let model: NotchModel
    /// The screen the notch lives on (NotchPanelController's current display).
    private let screen: @MainActor () -> NSScreen?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var presentation: NSKeyValueObservation?

    init(model: NotchModel, screen: @escaping @MainActor () -> NSScreen?) {
        self.model = model
        self.screen = screen
    }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.screensDidWakeNotification, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            observe(workspace, name)
        }
        // Entering or leaving full screen animates for a moment: the window list read right away can still show the
        // old frames, so the Space change is read once more when the animation is over.
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, again: Tokens.Live.settleAfterSpaceChange)
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked"))
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked"))
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                     PowerWatcher.changedNotification, NSApplication.didChangeScreenParametersNotification,
                     Self.smartChanged] {
            observe(NotificationCenter.default, name)
        }
        // A full-screen app hides the menu bar: when macOS reports it through the presentation options, that is one
        // more signal — the window check below covers it when it does not.
        presentation = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, again: TimeInterval? = nil) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                guard let again else { return }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(again))
                    self?.refresh()
                }
            }
        }
        observers.append((center, token))
    }

    /// Reads the whole context again (each piece is a cheap system call) and writes it only when it changed.
    func refresh() {
        let display = screen()?.displayID ?? CGMainDisplayID()
        let topInset = screen()?.safeAreaInsets.top ?? 0
        let process = ProcessInfo.processInfo
        var c = NotchContext()
        c.frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        c.fullScreen = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
            || Self.fillsScreen(Self.windows(), display: CGDisplayBounds(display), topInset: topInset,
                                ownPID: process.processIdentifier)
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        c.screenOff = locked || CGDisplayIsAsleep(display) != 0
        c.saveEnergy = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || ComputerActions.batteryStatus().map { !$0.plugged } == true
        c.smart = UserDefaults.standard.object(forKey: Self.smartKey) as? Bool ?? true
        if c != model.context { model.context = c }
    }

    // MARK: Full screen

    struct Window: Equatable, Sendable {
        var layer: Int
        var pid: pid_t
        /// Global display coordinates (top-left origin), as CGWindowList reports them.
        var bounds: CGRect
    }

    /// The menu bar's window level (kCGMainMenuWindowLevel): one such window per screen while its menu bar shows.
    nonisolated static let menuBarLayer = 24

    /// An app fills the notch's screen: no menu bar shows on it, and a normal window (not ours) covers it edge to
    /// edge — down from the top, or from under the camera housing on a notched screen (macOS keeps full-screen apps
    /// below the notch unless they ask otherwise). Stage Manager's thumbnails are normal windows too, but small.
    /// Pure, so it is tested with recorded window lists.
    nonisolated static func fillsScreen(_ windows: [Window], display: CGRect, topInset: CGFloat, ownPID: pid_t) -> Bool {
        let here = windows.filter { $0.pid != ownPID && $0.bounds.intersects(display) }
        if here.contains(where: { $0.layer == menuBarLayer && $0.bounds.minY <= display.minY + 1 }) { return false }
        return here.contains { w in
            w.layer == 0 && w.bounds.minX <= display.minX + 1 && w.bounds.width >= display.width - 1
                && w.bounds.minY <= display.minY + topInset + 1 && w.bounds.height >= display.height - topInset - 1
        }
    }

    /// On-screen windows, front to back: level, owner and frame only (no titles — those would need Screen Recording).
    private static func windows() -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return Window(layer: layer, pid: pid, bounds: bounds)
        }
    }
}
