import AVFoundation
import SwiftUI

/// Settings → Aethera: wake word, follow-up window, sensitivity, and the voice picker (Apple voices per language).
struct AssistantTab: View {
    @Bindable var settings: AppSettings
    let onToggle: (Bool) -> Void
    let speaker: Speaker
    let onCalibrate: (@escaping @MainActor (String) -> Void) async -> String
    @State private var enabled = false

    var body: some View {
        Form {
            Section {
                Toggle("Listen for “Aethera”", isOn: $enabled)
                    .onChange(of: enabled) { _, on in onToggle(on) }
                // "percent", not "%": a "%" in a localized key reads as a format specifier.
                Text("""
                    On: the microphone stays on and waits for “Aethera” (macOS shows the orange dot; about 1.5 percent \
                    of one CPU core). Off: the microphone stays closed — press Talk to Aethera in the notch, or hold fn \
                    to dictate; it closes again when the conversation ends.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                Toggle("Conversation mode — keep listening after “Aethera” until you go quiet", isOn: $settings.followUp)
                Toggle("Let me talk over Aethera (echo cancellation)", isOn: $settings.echoCancellation)
                Toggle("Ignore “Aethera” and speech from videos and calls on this Mac", isOn: $settings.ignoreComputerAudio)
                Toggle("Open sites I ask for in Aethera's browser instead of mine (lookups always use Aethera's)",
                       isOn: $settings.ownBrowser)
                Picker("Morning briefing", selection: $settings.morningBriefing) {
                    ForEach(AppSettings.MorningBriefing.allCases) { Text($0.title).tag($0) }
                }
                Text("""
                    The first time you use the Mac in the morning: today's events, reminders, unread chats and mail. \
                    Ask any time: “What's my day?”
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                LabeledContent("Sensitivity") {
                    Slider(value: $settings.wakeThreshold, in: 0.05...0.35, step: 0.05) {
                        EmptyView()
                    } minimumValueLabel: { Text("More").font(Tokens.Text.caption) }
                      maximumValueLabel: { Text("Fewer false wakes").font(Tokens.Text.caption) }
                }
                Text("""
                    Sensitivity, echo cancellation and the video filter apply the next time Aethera is switched on. \
                    The video filter keeps the last 15 s of the Mac's sound in memory only — never saved.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Your “Aethera”") {
                WakeCalibrationControl(onCalibrate: onCalibrate, enabled: enabled)
                Text("""
                    Read 18 short phrases after each click — 6 in English, 6 in Russian, 6 in Uzbek, each with \
                    “Aethera” in it. Aethera learns the sound of your “Aethera”, so it wakes however you say it, \
                    with or without “hey”. The recordings stay on this Mac only.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                LabeledContent(settings.wakeVoiceThreshold > 0 ? "Voice match: on" : "Voice match: off — take the lesson") {
                    Button("Forget my voice") {
                        WakeSamples.forget()
                        settings.wakeVoiceThreshold = 0
                    }
                    .disabled(settings.wakeVoiceThreshold == 0)
                }
                .font(Tokens.Text.caption)
                if !settings.wakeLearned.isEmpty {
                    LabeledContent("Learned: \(settings.wakeLearned.joined(separator: ", "))") {
                        Button("Forget") { settings.wakeLearned = [] }
                    }
                    .font(Tokens.Text.caption)
                }
            }
            TelegramSection(telegram: TelegramService.shared)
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
                Picker("Speaking model", selection: $settings.talkModel) {
                    ForEach(AppSettings.TalkModel.allCases) { m in
                        Text(m.title).tag(m)
                            .disabled(!FileManager.default.fileExists(atPath: m.path.path))
                    }
                }
                Text("""
                    Understanding commands always uses the fast 2B. The speaking model words every reply from the \
                    facts. 4B sounds more natural but is slower; after switching it loads in a few seconds.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                Picker("Power mode", selection: $settings.powerMode) {
                    ForEach(AppSettings.PowerMode.allCases) { Text($0.title).tag($0) }
                }
                Text("""
                    Fast keeps the models ready for an hour after you talk; Economy frees their memory after 2 \
                    minutes; Battery after 1 minute and also pauses listening for “Aethera” (the Talk button still \
                    works). Auto: Fast when plugged in, Battery on battery or in Low Power Mode. When macOS runs \
                    short of memory, idle models are freed at once.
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
        .onAppear { enabled = settings.listeningEnabled }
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
