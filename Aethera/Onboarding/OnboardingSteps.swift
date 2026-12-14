import SwiftUI

/// Onboarding → Your language: the same choice as Settings → General → Language, plus what Uzbek is answered in
/// (Aethera can't speak Uzbek yet — HQ research/aethera-mac/uzbek-tts-tadqiqot.html).
struct LanguageChoice: View {
    @Bindable var settings: AppSettings
    /// tinyasr's models hear every language since Parakeet went (2026-12-04): without them nothing is heard.
    private let speechReady = SpeechEngine.tinyasr

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            VStack(spacing: 0) {
                ForEach(AppSettings.AssistantLanguage.allCases) { language in
                    ChoiceRow(title: language.title, detail: detail(language), isSelected: settings.language == language) {
                        settings.language = language
                    }
                    Divider()
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Space.s))
            if settings.language.usesUzbek {
                Picker("Uzbek is answered in", selection: $settings.uzbekReply) {
                    ForEach(AppSettings.UzbekReply.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
    }

    private func detail(_ language: AppSettings.AssistantLanguage) -> String {
        guard speechReady else { return String(localized: "Needs Telegram's speech models on this Mac (scripts/build-tinyasr.sh)") }
        return switch language {
        case .russian: String(localized: "Speak, dictate and hear answers in Russian")
        case .english: String(localized: "Speak, dictate and hear answers in English")
        case .uzbek: String(localized: "Speak and dictate in Uzbek; answers come in Russian or English")
        case .automatic: String(localized: "Any of the three — each phrase is checked, a little slower")
        }
    }
}


/// Onboarding → Dictate anywhere: a box to try the dictation key in, without leaving the tour.
struct DictationTryBox: View {
    @State private var text = ""

    var body: some View {
        TextEditor(text: $text)
            .font(Tokens.Text.body)
            .frame(height: 64)
            .padding(Tokens.Space.xs)
            .background(Tokens.AppColor.card, in: RoundedRectangle(cornerRadius: Tokens.Space.s))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Space.s).stroke(Tokens.AppColor.border))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Try it here").font(Tokens.Text.body).foregroundStyle(.secondary)
                        .padding(Tokens.Space.s).allowsHitTesting(false)
                }
            }
    }
}
