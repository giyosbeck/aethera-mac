import Foundation
import Testing
@testable import Aethera

/// After the 2026-12-14 review the Telegram and Gmail secrets and the settings of removed features leave the Mac —
/// once, from the installed copy only, and never at the cost of the AI keys or a choice still in use.
@Suite("Legacy clean-up")
struct LegacyCleanupTests {
    private func suite() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "legacy-cleanup-\(UUID())"))
    }

    @Test("Runs only from the installed copy, never from tests, self-tests or a development build, and only once")
    func whereItRuns() throws {
        let d = try suite()
        let installed = "/Applications/Aethera.app"
        #expect(LegacyCleanup.shouldRun(bundlePath: installed, arguments: ["Aethera"], environment: [:], defaults: d))
        #expect(!LegacyCleanup.shouldRun(bundlePath: "/Users/x/aethera-mac/build/DD/Aethera.app", arguments: [],
                                         environment: [:], defaults: d))
        #expect(!LegacyCleanup.shouldRun(bundlePath: installed, arguments: ["Aethera", "--selftest-window", "/tmp/x"],
                                         environment: [:], defaults: d))
        #expect(!LegacyCleanup.shouldRun(bundlePath: installed, arguments: [],
                                         environment: ["XCTestConfigurationFilePath": "/x"], defaults: d))
        d.set(true, forKey: LegacyCleanup.doneKey)
        #expect(!LegacyCleanup.shouldRun(bundlePath: installed, arguments: [], environment: [:], defaults: d))
    }

    @Test("Retired settings go; settings still in use stay — the old hands-free switch still decides an existing install's dictation key")
    func settings() throws {
        let d = try suite()
        for key in LegacyCleanup.retiredDefaults { d.set(true, forKey: key) }
        d.set("uzbek", forKey: "assistant.language")
        d.set(false, forKey: "dictation.handsFree")
        d.set(true, forKey: "onboarding.completed")
        var secrets: [String] = []
        var items: [String] = []
        LegacyCleanup.run(defaults: d, removeSecrets: { secrets = $0; return true },
                          deleteKeychainItem: { items.append($0); return true })
        #expect(LegacyCleanup.retiredDefaults.allSatisfy { d.object(forKey: $0) == nil })
        #expect(d.string(forKey: "assistant.language") == "uzbek")
        #expect(d.object(forKey: "dictation.handsFree") as? Bool == false)
        #expect(!LegacyCleanup.retiredDefaults.contains("dictation.handsFree"))
        #expect(d.bool(forKey: LegacyCleanup.doneKey))
        #expect(Set(secrets) == ["telegram.api_id", "telegram.api_hash", "telegram.db_key", "gmail.app_password",
                                 "google.refresh_token"])
        #expect(items == LegacyCleanup.retiredKeychainItems)
    }

    @Test("A Keychain that refuses leaves the clean-up undone: tried again next launch, given up after three tries")
    func retries() throws {
        let d = try suite()
        LegacyCleanup.run(defaults: d, removeSecrets: { _ in false }, deleteKeychainItem: { _ in true })
        #expect(!d.bool(forKey: LegacyCleanup.doneKey))
        LegacyCleanup.run(defaults: d, removeSecrets: { _ in true }, deleteKeychainItem: { $0 != "telegram" })
        #expect(!d.bool(forKey: LegacyCleanup.doneKey))
        LegacyCleanup.run(defaults: d, removeSecrets: { _ in false }, deleteKeychainItem: { _ in false })
        #expect(d.bool(forKey: LegacyCleanup.doneKey))  // third try: stop asking
        #expect(d.object(forKey: LegacyCleanup.attemptsKey) == nil)
        let ok = try suite()
        LegacyCleanup.run(defaults: ok, removeSecrets: { _ in true }, deleteKeychainItem: { _ in true })
        #expect(ok.bool(forKey: LegacyCleanup.doneKey))
    }

    @Test("The one secret item keeps the AI keys; nothing is rewritten when there is nothing to remove or it couldn't be read")
    func secrets() {
        let all = ["llm.anthropic": "k1", "telegram.api_hash": "h", "gmail.app_password": "p"]
        #expect(SecretStore.without(LegacyCleanup.retiredSecrets, in: all) == ["llm.anthropic": "k1"])
        #expect(SecretStore.without(LegacyCleanup.retiredSecrets, in: ["llm.anthropic": "k1"]) == nil)
        // A refused Keychain prompt reads as empty: no write, so the AI key isn't wiped.
        #expect(SecretStore.without(LegacyCleanup.retiredSecrets, in: [:]) == nil)
    }
}

/// Owner 2026-12-14: Aethera opens at login from its first launch — the installed copy, once, so a later "off" stays.
@Suite("Open at login on first launch")
struct LoginOnFirstLaunchTests {
    @Test("Only the installed copy, only the first time, and a Mac that already used Aethera keeps its choice")
    func once() {
        let app = "/Applications/Aethera.app"
        #expect(LaunchAtLogin.shouldEnableOnFirstLaunch(bundlePath: app, done: false, existingInstall: false))
        #expect(!LaunchAtLogin.shouldEnableOnFirstLaunch(bundlePath: app, done: true, existingInstall: false))
        #expect(!LaunchAtLogin.shouldEnableOnFirstLaunch(bundlePath: app, done: false, existingInstall: true))
        #expect(!LaunchAtLogin.shouldEnableOnFirstLaunch(bundlePath: "/Users/x/build/Aethera.app", done: false,
                                                        existingInstall: false))
    }
}

/// Owner 2026-12-14 (Q3, option A): updates install themselves, but only when nobody is using the Mac or Aethera.
@Suite("Quiet updates")
struct QuietUpdateTests {
    @Test("Installs only after ten untouched minutes and while Aethera isn't listening, typing or answering")
    func quiet() {
        #expect(UpdateCenter.isQuiet(userIdle: 601, busy: false))
        #expect(!UpdateCenter.isQuiet(userIdle: 599, busy: false))
        #expect(!UpdateCenter.isQuiet(userIdle: 3600, busy: true))
    }
}
