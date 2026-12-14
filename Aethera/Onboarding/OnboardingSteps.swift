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

/// Onboarding → Notes: recording a call needs the Mac's own sound (macOS "Screen & System Audio Recording"), and
/// the others must know they are recorded. macOS has no way to read that permission back, so the step says it was
/// asked rather than showing a green "allowed" it can't know.
struct OnboardingNotesStep: View {
    let asked: Bool
    let onAsk: () -> Void

    var body: some View {
        OnboardingStep(symbol: "waveform.badge.mic", title: "Notes of calls and meetings",
                       text: "Say “Aethera, take notes” or press the notes button beside “Talk to Aethera” in the notch: your microphone is you, what the Mac plays is the others. You get a transcript (made on this Mac), a summary and action items (by your AI). Drop a recording on the notch to transcribe it too.") {
            StatusPill(text: asked ? String(localized: "Asked — choose Allow if macOS showed a prompt")
                                   : String(localized: "Not asked yet"),
                       kind: .info)  // the wake-word filter may have asked already — no way to read it, so no red
            Text("Always tell the other people on the call that you are recording it — in many places that is the law.")
                .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button(asked ? "Ask again" : "Allow the Mac's sound") { onAsk() }.buttonStyle(BrandButtonStyle())
            Button("Open settings") { SystemLinks.openSystemAudio() }.buttonStyle(BrandButtonStyle(variant: .secondary))
        }
    }
}
