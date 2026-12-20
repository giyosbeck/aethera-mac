import SwiftUI

/// Settings → Aethera: conversation mode, echo cancellation, Uzbek replies, subtitles (and Claude) and the power mode.
struct AssistantTab: View {
    @Bindable var settings: AppSettings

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
                Text("""
                    Speak to Aethera in Uzbek, Russian or English. Uzbek is heard by Telegram's Uzbek speech \
                    model on this Mac and goes to your AI as you said it; text you dictate in Uzbek stays in Uzbek.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Subtitles") {
                Text("""
                    Drop a video or audio file on the notch shelf and choose With times: Aethera writes .srt \
                    subtitles next to it — or the text only, .txt — here on this Mac, in the language chosen in General. \
                    Claude can make them too once it is connected.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                ClaudeConnectView()
            }
            Section("Performance") {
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
        }
        .formStyle(.grouped)
    }
}
