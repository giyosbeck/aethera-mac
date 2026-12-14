import AppKit
import ServiceManagement

/// Deep links into System Settings and small system queries used by onboarding/settings.
@MainActor
enum SystemLinks {
    static func openAccessibility() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openMicrophone() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    /// Privacy & Security → Automation: where Music, Spotify, Finder and the browsers are allowed or not.
    static func openAutomation() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    static func openKeyboard() {
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    private static func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}

/// macOS often applies a new Accessibility grant only to a fresh process — this restarts Aethera cleanly.
@MainActor
enum AppRelauncher {
    static func relaunch() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { @Sendable _, _ in  // called on a background queue
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// What the fn/🌐 key does system-wide. Dictation needs "Do Nothing", otherwise macOS also reacts to fn.
enum FnKeyUsage: Int {
    case doNothing = 0, changeInputSource = 1, emoji = 2, appleDictation = 3

    static var current: FnKeyUsage? {
        let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (value as? NSNumber).flatMap { FnKeyUsage(rawValue: $0.intValue) }
    }

    var label: String {
        switch self {
        case .doNothing: String(localized: "Do Nothing")
        case .changeInputSource: String(localized: "Change Input Source")
        case .emoji: String(localized: "Show Emoji & Symbols")
        case .appleDictation: String(localized: "Start Dictation")
        }
    }
}

/// Start Aethera when the user logs in (macOS 13+ SMAppService).
@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if enabled { UserDefaults.standard.set(Bundle.main.bundlePath, forKey: pathKey) }
        } catch {
            NSLog("Aethera: launch-at-login change failed: \(error.localizedDescription)")
        }
    }

    private static let pathKey = "launchAtLoginPath"
    private static let firstLaunchKey = "launchAtLogin.firstLaunchDone"

    /// Owner 2026-12-14: the installed copy turns itself on once, at its first launch. Never again after that — a
    /// later "off" (here or in System Settings → Login Items) stays off — and never on a Mac that already used
    /// Aethera, where the user's choice is already made.
    static func enableOnFirstLaunch(defaults: UserDefaults = .standard) {
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Applications/"), !defaults.bool(forKey: firstLaunchKey) else { return }
        defaults.set(true, forKey: firstLaunchKey)
        if shouldEnableOnFirstLaunch(bundlePath: path, done: false, existingInstall: defaults.bool(forKey: "onboarding.completed")),
           SMAppService.mainApp.status != .enabled {
            set(true)
        }
    }

    /// The installed copy, the first time only, and not on a Mac that already used Aethera.
    nonisolated static func shouldEnableOnFirstLaunch(bundlePath: String, done: Bool, existingInstall: Bool) -> Bool {
        bundlePath.hasPrefix("/Applications/") && !done && !existingInstall
    }

    /// The login item keeps the path of the copy that registered it. On the owner's Mac (found 2026-11-26) it still
    /// pointed at a deleted Xcode build folder, so Aethera never came back after it stopped. At launch the installed
    /// copy registers itself again when the path it knows is not its own; builds outside /Applications never do.
    static func repointToThisCopy() {
        let path = Bundle.main.bundlePath
        guard SMAppService.mainApp.status == .enabled,
              shouldRepoint(running: path, registered: UserDefaults.standard.string(forKey: pathKey)) else { return }
        do {
            try SMAppService.mainApp.unregister()
            try SMAppService.mainApp.register()
            UserDefaults.standard.set(path, forKey: pathKey)
            NSLog("Aethera: login item now opens \(path)")
        } catch {
            NSLog("Aethera: login item repoint failed: \(error.localizedDescription)")
        }
    }

    nonisolated static func shouldRepoint(running: String, registered: String?) -> Bool {
        running.hasPrefix("/Applications/") && registered != running
    }
}
