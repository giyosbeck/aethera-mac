import Foundation
import Testing
@testable import Aethera

/// Uzbek dictation (tinyasr's uz model): the Russian/English model can't hear Uzbek and the uz model knows nothing
/// else, so the language is the owner's choice — these checks keep that choice honest (no silent fallback).
@Suite("Uzbek dictation")
struct UzbekDictationTests {
    @Test("One language for everything; Mixed (the old behaviour) until he picks, and his old Uzbek choice carries over")
    @MainActor func languageSetting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).language == .automatic)
        AppSettings(defaults: defaults).language = .russian
        #expect(AppSettings(defaults: defaults).language == .russian)
        #expect(!AppSettings.AssistantLanguage.russian.usesUzbek)  // Russian mode never loads the Uzbek model
        let old = "aethera.tests.\(UUID())"
        let legacy = try #require(UserDefaults(suiteName: old))
        defer { legacy.removePersistentDomain(forName: old) }
        legacy.set("uzbek", forKey: "dictation.language")
        #expect(AppSettings(defaults: legacy).language == .uzbek)
    }

    @Test("Each mode answers in its own language; Uzbek mode in the reply language he chose; Mixed follows him")
    func replyLanguage() {
        #expect(AppSettings.AssistantLanguage.russian.reply(.english) == .russian)
        #expect(AppSettings.AssistantLanguage.english.reply(.russian) == .english)
        #expect(AppSettings.AssistantLanguage.uzbek.reply(.russian) == .russian)
        #expect(AppSettings.AssistantLanguage.uzbek.reply(.uzbek) == .uzbek)
        #expect(AppSettings.AssistantLanguage.automatic.reply(.russian) == nil)
        #expect(AppSettings.AssistantLanguage.russian.next == .english)  // the notch button cycles
    }

    @Test("Switching by voice: whole short sentences in three languages; commands that mention a language don't switch")
    func voiceSwitch() {
        #expect(LanguageSwitch.target("Switch to Russian") == .russian)
        #expect(LanguageSwitch.target("speak English please") == .english)
        #expect(LanguageSwitch.target("Переключись на узбекский.") == .uzbek)
        #expect(LanguageSwitch.target("по-русски") == .russian)
        #expect(LanguageSwitch.target("oʻzbekchaga oʻt") == .uzbek)
        #expect(LanguageSwitch.target("ruschaga o't") == .russian)
        #expect(LanguageSwitch.target("inglizcha gapir") == .english)
        #expect(LanguageSwitch.target("Reply to Ali in Russian") == nil)
        #expect(LanguageSwitch.target("Use English for the email") == nil)
        #expect(LanguageSwitch.target("Translate this to Russian") == nil)
        #expect(LanguageSwitch.target("Open Russian news") == nil)
    }

    @Test("The speech check says 'unknown' without the VAD model, so a missing model never silently drops dictation")
    func speechCheckWithoutModel() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-vad-\(UUID()).onnx")
        #expect(SpeechEndpointer.containsSpeech([Float](repeating: 0, count: 16_000), model: missing) == nil)
    }

    @Test("The light clean-up keeps Uzbek letters: oʻ, gʻ and apostrophes survive")
    func cleanerKeepsUzbek() {
        #expect(TextCleaner.clean("oʻzbekcha gʻoya, o'qish va ma'no") == "Oʻzbekcha gʻoya, o'qish va ma'no")
    }
}
