import AVFoundation
import SwiftUI

/// Settings → Aethera: conversation mode, echo cancellation, Uzbek replies, power mode and the voice picker.
struct AssistantTab: View {
    @Bindable var settings: AppSettings
    let speaker: Speaker

    var body: some View {
        Form {
            Section {
                Text("""
                    Press Talk to Aethera in the notch and speak; the microphone closes again when the conversation \
                    ends. Hold fn to dictate.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                Toggle("Conversation mode — keep listening after each answer until you go quiet", isOn: $settings.followUp)
                Toggle("Let me talk over Aethera (echo cancellation)", isOn: $settings.echoCancellation)
            }
            Section("Uzbek") {
                Picker("In Oʻzbekcha (and Mixed), reply in", selection: $settings.uzbekReply) {
                    ForEach(AppSettings.UzbekReply.allCases) { Text($0.title).tag($0) }
                }
                Text("""
                    Speak to Aethera in Uzbek, Russian or English. Uzbek is heard by Telegram's Uzbek speech \
                    model, on this Mac, and read into English for the commands; a message or note you dictate in \
                    Uzbek stays in Uzbek.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Brain") {
                Picker("Power mode", selection: $settings.powerMode) {
                    ForEach(AppSettings.PowerMode.allCases) { Text($0.title).tag($0) }
                }
                Text("""
                    Fast keeps the speech models ready for an hour after you talk; Economy frees their memory \
                    after 2 minutes; Battery after 1 minute. Auto: Fast when plugged in, Battery on battery or in \
                    Low Power Mode. When macOS runs short of memory, idle models are freed at once. The AI itself \
                    (Settings → AI) runs at its provider.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Voice") {
                LabeledContent("Pace") {
                    Slider(value: $settings.speechRate, in: 0.7...1.1, step: 0.02) {
                        EmptyView()
                    } minimumValueLabel: { Text("Calmer").font(Tokens.Text.caption) }
                      maximumValueLabel: { Text("Faster").font(Tokens.Text.caption) }
                }
                voicePicker("English", language: .english, selection: $settings.voiceEN,
                            sample: "Good evening. Your reminder is set.")
                voicePicker("Russian", language: .russian, selection: $settings.voiceRU,
                            sample: "Добрый вечер. Напоминание готово.")
                Text("""
                    English neural voices: Tiny Voca M2 (default) and F2, built in. Russian: the personal voice pack \
                    (scripts/install-voices.sh). Better Apple voices: System Settings → Accessibility → Spoken \
                    Content → System voice → Manage Voices → Enhanced/Premium.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func voicePicker(_ title: LocalizedStringKey, language: SpokenLanguage, selection: Binding<String?>,
                             sample: String) -> some View {
        HStack {
            Picker(title, selection: selection) {
                Text("Default (\(defaultName(language)))").tag(String?.none)
                ForEach(VoiceCatalog.neuralVoices(for: language)) { v in
                    Text(verbatim: "\(v.name) · \(v.detail)").tag(String?.some(v.id))
                }
                ForEach(Speaker.choices(for: language), id: \.identifier) { v in
                    Text(verbatim: "\(v.name) · Apple\(v.quality == .enhanced || v.quality == .premium ? " HQ" : "")")
                        .tag(String?.some(v.identifier))
                }
            }
            Button("Play") { speaker.preview(sample, voiceID: selection.wrappedValue, language: language) }
        }
    }

    private func defaultName(_ language: SpokenLanguage) -> String {
        if let id = VoiceCatalog.defaultID(for: language),
           let v = VoiceCatalog.neuralVoices(for: language).first(where: { $0.id == id }) { return v.name }
        return language == .russian ? "Milena" : "Daniel"
    }
}
