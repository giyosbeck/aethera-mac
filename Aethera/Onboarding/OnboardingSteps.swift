import SwiftUI

/// Onboarding → Your language: the same choice as Settings → General → Language (each language is answered in
/// itself; Uzbek in its own voice since 2026-12-15).
struct LanguageChoice: View {
    @Bindable var settings: AppSettings
    /// tinyasr's models hear every language since Parakeet went (2026-12-04): without them nothing is heard.
    private let speechReady = SpeechEngine.tinyasr

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            ChoiceList {
                ForEach(AppSettings.AssistantLanguage.allCases) { language in
                    ChoiceRow(title: language.title, detail: detail(language), isSelected: settings.language == language) {
                        settings.language = language
                    }
                }
            }
        }
    }

    private func detail(_ language: AppSettings.AssistantLanguage) -> String {
        guard speechReady else { return String(localized: "Needs Telegram's speech models on this Mac (scripts/build-tinyasr.sh)") }
        return switch language {
        case .russian: String(localized: "Speak, dictate and hear answers in Russian")
        case .english: String(localized: "Speak, dictate and hear answers in English")
        case .uzbek: String(localized: "Speak, dictate and hear answers in Uzbek")
        case .automatic: String(localized: "Any of the three — each phrase is checked, a little slower")
        }
    }
}


/// Onboarding → Dictate anywhere: a box to try the dictation key in, without leaving the tour.
struct DictationTryBox: View {
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .font(Tokens.Text.body).scrollContentBackground(.hidden)
            .frame(height: 56)
            .padding(Tokens.Space.s)
            .glassSurface(.control, in: RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Try it here").font(Tokens.Text.body).foregroundStyle(.secondary)
                        .padding(Tokens.Space.m).allowsHitTesting(false)
                }
            }
    }
}
