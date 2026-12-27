import AppKit
import CoreGraphics

/// Keeps `NotchModel.context` current from system events — nothing is polled. It looks again only when the pointer is
/// used (`lookSoon`), the app in front changes, a Space changes (an app entering or leaving full screen gets its own),
/// displays sleep, wake or change, the Mac locks or unlocks, the power source, Low Power Mode, the Mac's temperature or
/// Reduce Motion change. Always smart since 2026-12-14 (owner): the switch went, and a stored "off" is ignored.
@MainActor
final class NotchContextWatcher {
    private let model: NotchModel
    /// The screen the notch lives on (NotchPanelController's current display).
    private let screen: @MainActor () -> NSScreen?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var presentation: NSKeyValueObservation?
    private var look: Task<Void, Never>?
    /// The pointer was used since the last look began.
    private var used = false

    init(model: NotchModel, screen: @escaping @MainActor () -> NSScreen?) {
        self.model = model
        self.screen = screen
    }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            observe(workspace, name)
        }
        // Entering or leaving full screen animates for a moment: the window list read right away can still show the
        // old frames, so the Space change is read once more when the animation is over.
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, again: Tokens.Live.settleAfterSpaceChange)
        // A game comes to the front first and takes the screen a moment later.
        observe(workspace, NSWorkspace.didActivateApplicationNotification, again: Tokens.Live.settleAfterSpaceChange)
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked"))
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked"))
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                     PowerWatcher.changedNotification, NSApplication.didChangeScreenParametersNotification] {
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

    /// A game or a player can take the whole screen, or give it back, without a new Space and without telling anybody.
    /// Whoever does that uses the pointer: while it is used there is one look every `lookAfterPointer`, and one after it
    /// rests. A look takes half a millisecond.
    func lookSoon() {
        used = true
        guard look == nil else { return }
        look = Task { [weak self] in
            while self?.used == true {
                self?.used = false
                try? await Task.sleep(for: .seconds(Tokens.Live.lookAfterPointer))
                self?.refresh()
            }
            self?.look = nil
        }
    }

    /// Reads the whole context again (each piece is a cheap system call) and writes it only when it changed.
    func refresh() {
        let display = screen()?.displayID ?? CGMainDisplayID()
        let process = ProcessInfo.processInfo
        var c = NotchContext()
        c.frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        c.fullScreen = Self.fillsAScreen(Self.windows(), screens: Self.screens(), notch: display,
                                         front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                         ownPID: process.processIdentifier)
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        c.screenOff = locked || CGDisplayIsAsleep(display) != 0
        let battery = ComputerActions.batteryStatus()
        c.saveEnergy = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || battery.map { !$0.plugged } == true
        c.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        c.lowBattery = battery.map { !$0.plugged && $0.level <= NotchContext.lowBattery } == true
        if c != model.context { model.context = c }
    }

    // MARK: Full screen

    struct Window: Equatable, Sendable {
        var layer: Int
        var pid: pid_t
        /// Global display coordinates (top-left origin), as CGWindowList reports them.
        var bounds: CGRect
        /// An app with a Dock icon, not the Dock itself or a helper that lays a clear window over the screen.
        var isApp = true
    }

    struct Screen: Equatable, Sendable {
        var id: CGDirectDisplayID
        /// Global display coordinates, like the windows'.
        var bounds: CGRect
        var topInset: CGFloat
        /// It shows a full-screen Space now (`FullScreenSpaces`).
        var fullScreenSpace = false
    }

    /// Any app fills the notch's screen, or the app in use fills any screen: whoever plays or watches on one screen isn't
    /// disturbed from the other either.
    nonisolated static func fillsAScreen(_ windows: [Window], screens: [Screen], notch: CGDirectDisplayID, front: pid_t?,
                                         ownPID: pid_t) -> Bool {
        let inUse = windows.filter { $0.layer == menuBarLayer || $0.pid == front }
        return screens.contains { s in
            s.id == notch && s.fullScreenSpace
                || fillsScreen(s.id == notch ? windows : inUse, display: s.bounds, topInset: s.topInset,
                               fullScreenSpace: s.fullScreenSpace, ownPID: ownPID)
        }
    }

    private static func screens() -> [Screen] {
        let spaces = FullScreenSpaces.now()
        return NSScreen.screens.compactMap { s in
            guard let id = s.displayID else { return nil }
            let own = spaces.contains(FullScreenSpaces.everyScreen) || s.displayUUID.map(spaces.contains) == true
            return Screen(id: id, bounds: CGDisplayBounds(id), topInset: s.safeAreaInsets.top, fullScreenSpace: own)
        }
    }

    /// The menu bar's window level (kCGMainMenuWindowLevel): one such window per screen while its menu bar shows.
    nonisolated static let menuBarLayer = 24

    /// An app fills this screen: its window covers it edge to edge — down from the top, or from under the camera
    /// housing on a notched screen (macOS keeps full-screen apps below the notch unless they ask otherwise) — and no menu
    /// bar shows there (in a full-screen Space it doesn't, listed or not), or the window lies above it (games raise theirs,
    /// and with two screens the menu bar stays listed under them). Stage Manager's thumbnails are normal windows too, but
    /// small.
    /// Pure, so it is tested with recorded window lists.
    nonisolated static func fillsScreen(_ windows: [Window], display: CGRect, topInset: CGFloat,
                                        fullScreenSpace: Bool = false, ownPID: pid_t) -> Bool {
        let here = windows.filter { $0.pid != ownPID && $0.bounds.intersects(display) }
        let menuBar = !fullScreenSpace && here.contains { $0.layer == menuBarLayer && $0.bounds.minY <= display.minY + 1 }
        return here.contains { w in
            w.isApp && (menuBar ? w.layer > menuBarLayer : w.layer >= 0)
                && covers(w.bounds, display: display, topInset: topInset)
        }
    }

    nonisolated private static func covers(_ b: CGRect, display: CGRect, topInset: CGFloat) -> Bool {
        b.minX <= display.minX + 1 && b.width >= display.width - 1
            && b.minY <= display.minY + topInset + 1 && b.height >= display.height - topInset - 1
    }

    /// On-screen windows, front to back: level, owner and frame only (no titles — those would need Screen Recording).
    /// Who owns a raised window is asked only for one as wide as a screen.
    private static func windows() -> [Window] {
        let narrowest = NSScreen.screens.map(\.frame.width).min() ?? 0
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  w[kCGWindowAlpha as String] as? Double != 0,
                  let bounds = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            let asks = layer != 0 && layer != menuBarLayer && bounds.width >= narrowest - 1
            let isApp = !asks || NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
            return Window(layer: layer, pid: pid, bounds: bounds, isApp: isApp)
        }
    }
}
