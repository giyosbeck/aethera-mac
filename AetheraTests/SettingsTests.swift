import Foundation
import Testing
@testable import Aethera

@MainActor
@Suite("AppSettings")
struct AppSettingsTests {
    @Test("Personal phase defaults to collecting everything (owner decision), and the choice persists")
    func defaultsAndPersistence() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = AppSettings(defaults: defaults)
        #expect(a.dataLevel == .full)
        #expect(!a.onboardingCompleted)
        a.dataLevel = .minimal
        a.onboardingCompleted = true
        let b = AppSettings(defaults: defaults)
        #expect(b.dataLevel == .minimal)
        #expect(b.onboardingCompleted)
    }

    @Test("Minimal mode keeps neither audio nor text — the switch the commercial version relies on")
    func minimalKeepsNothingPersonal() {
        #expect(!DataCollectionLevel.minimal.keepsAudio)
        #expect(!DataCollectionLevel.minimal.keepsText)
        #expect(DataCollectionLevel.full.keepsAudio && DataCollectionLevel.full.keepsText)
    }
}

@Suite("DataStats")
struct DataStatsTests {
    @Test("Storage shown to the owner counts all files and audio clips; deleting audio keeps the log")
    func countsAndDeletesAudioOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-data-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = root.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1000).write(to: audio.appendingPathComponent("1.m4a"))
        try Data(repeating: 1, count: 500).write(to: audio.appendingPathComponent("2.m4a"))
        try Data(repeating: 1, count: 200).write(to: root.appendingPathComponent("aethera.sqlite"))
        let before = DataStats.snapshot(of: root)
        #expect(before.bytes == 1700)
        #expect(before.audioClips == 2)
        try DataStats.deleteAudio(in: root)
        let after = DataStats.snapshot(of: root)
        #expect(after.audioClips == 0)
        #expect(after.bytes == 200)
    }
}

@Suite("Interface language")
struct InterfaceLanguageTests {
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
