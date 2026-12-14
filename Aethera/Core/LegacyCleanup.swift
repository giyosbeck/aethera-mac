import Foundation

/// Once, after the 2026-12-14 review (owner): the secrets of the removed Telegram and Gmail connections and the
/// settings of features that are gone leave this Mac. Runs only from the installed copy (/Applications) — never from
/// a test, a self-test or a development build, which share this Mac's settings and Keychain with the copy in use.
/// Never logs a value.
enum LegacyCleanup {
    static let doneKey = "legacy.cleaned.2026-12-14"

    /// The wake word, the voice lesson, the data level, the old voice picks, the update switch, the smart-notch
    /// switch. "dictation.handsFree" stays: it still says which dictation key an existing install had chosen.
    static let retiredDefaults = [
        "jarvis.enabled", "jarvis.wakeThreshold", "jarvis.ignoreComputerAudio", "wake.aethera.learned",
        "wake.voice.threshold", "data.level", "voice.pace", "voice.en", "voice.ru", "updates.check", "notch.smart",
    ]
    /// Inside the one SecretStore item, next to the AI keys (which stay).
    static let retiredSecrets = [
        "telegram.api_id", "telegram.api_hash", "telegram.db_key", "gmail.app_password", "google.refresh_token",
    ]
    /// Telegram's own Keychain items from before SecretStore.
    static let retiredKeychainItems = ["telegram", "telegram.api_id", "telegram.api_hash", "telegram.db_key"]

    static func shouldRun(bundlePath: String, arguments: [String], environment: [String: String],
                          defaults: UserDefaults) -> Bool {
        bundlePath.hasPrefix("/Applications/") && !arguments.contains { $0.hasPrefix("--selftest") }
            && environment["XCTestConfigurationFilePath"] == nil && !defaults.bool(forKey: doneKey)
    }

    /// The clean-up itself; tests pass their own defaults and stand-ins for the Keychain.
    static func run(defaults: UserDefaults, removeSecrets: ([String]) -> Void, deleteKeychainItem: (String) -> Void) {
        retiredDefaults.forEach(defaults.removeObject(forKey:))
        removeSecrets(retiredSecrets)
        retiredKeychainItems.forEach(deleteKeychainItem)
        defaults.set(true, forKey: doneKey)
        Log.app.notice("legacy clean-up done: \(retiredDefaults.count) settings, \(retiredKeychainItems.count) Keychain items")
    }

    /// At launch, off the main thread (the Keychain can wait on the user).
    static func runIfNeeded() {
        guard shouldRun(bundlePath: Bundle.main.bundlePath, arguments: CommandLine.arguments,
                        environment: ProcessInfo.processInfo.environment, defaults: .standard) else { return }
        Task.detached(priority: .background) {
            run(defaults: .standard, removeSecrets: SecretStore.remove, deleteKeychainItem: Keychain.delete)
        }
    }
}
