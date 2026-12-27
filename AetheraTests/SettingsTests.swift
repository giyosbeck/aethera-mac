import Foundation
import Testing
@testable import Aethera

@MainActor
@Suite("AppSettings")
struct AppSettingsTests {
    @Test("Finishing the tour is remembered across launches, or onboarding would reopen every time")
    func onboardingPersists() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = AppSettings(defaults: defaults)
        #expect(!a.onboardingCompleted)
        a.onboardingCompleted = true
        #expect(AppSettings(defaults: defaults).onboardingCompleted)
    }
}

@Suite("Interface language")
struct InterfaceLanguageTests {
    @Test("A restart for a new language comes back on the page it was asked from; any other launch opens no window")
    func comesBack() {
        #expect(AppRelauncher.asked(["Aethera", AppRelauncher.pageFlag, "video"]).flatMap(AppSection.init) == .video)
        #expect(AppRelauncher.asked(["Aethera"]) == nil && AppRelauncher.asked(["Aethera", AppRelauncher.pageFlag]) == nil)
    }

    @Test("System removes the override, so the Mac's own language order decides — never a frozen copy of it")
    func systemRemovesOverride() {
        #expect(InterfaceLanguage.system.appleLanguages() == nil)
        #expect(InterfaceLanguage.from(appleLanguages: nil) == .system)
        #expect(InterfaceLanguage.from(appleLanguages: []) == .system)
    }

    @Test("A region-tagged override from macOS still picks the right translation (uz-UZ → Uzbek, ru-RU → Russian)")
    func regionTags() {
        #expect(InterfaceLanguage.from(appleLanguages: ["uz-UZ", "en-UZ"]) == .uzbek)
        #expect(InterfaceLanguage.from(appleLanguages: ["ru-RU"]) == .russian)
        #expect(InterfaceLanguage.from(appleLanguages: ["uz_Latn_UZ"]) == .uzbek)
        #expect(InterfaceLanguage.from(appleLanguages: ["EN"]) == .english)
    }

    @Test("A language Aethera has no translation for reads as System, not as a choice the owner never made")
    func unknownIsSystem() {
        #expect(InterfaceLanguage.from(appleLanguages: ["de-DE", "ru"]) == .system)
    }

    @Test("Every choice survives being written and read back, so Settings shows what the next launch uses")
    func roundTrip() {
        for language in InterfaceLanguage.allCases {
            #expect(InterfaceLanguage.from(appleLanguages: language.appleLanguages()) == language)
        }
    }
}
