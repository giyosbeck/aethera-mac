import SwiftUI

/// Settings, a page of the Studio (⌘, opens it): five tabs and a search over every setting.
struct SettingsPage: View {
    @Bindable var state: AppWindowState
    @State private var query = ""

    var body: some View {
        StudioPage(title: "Settings", subtitle: "Everything stays on this Mac, except what you ask the AI you connect.",
                   width: Tokens.AppSize.settingsWidth, lazy: false) {
            GlassField.search("Search settings", text: $query)
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                GlassTabs(tabs: SettingsTab.allCases, selection: $state.settingsTab, title: \.title)
                tab
            } else {
                results
            }
        }
    }

    @ViewBuilder private var tab: some View {
        switch state.settingsTab {
        case .general: GeneralTab(settings: state.settings, placement: state.placement, actions: state.actions)
        case .aethera: AssistantTab(settings: state.settings)
        case .permissions: GlassSection { PermissionList() }
        case .data: DataTab(settings: state.settings)
        case .about: AboutTab()
        }
    }

    private var results: some View {
        let found = SettingsSearch.results(query)
        return GlassSection {
            if found.isEmpty { SettingNote("No setting matches “\(query)”") }
            ForEach(found) { e in
                Button {
                    if let page = e.window { state.section = page } else { state.settingsTab = e.tab }
                    query = ""
                } label: {
                    HStack {
                        Text(e.displayTitle).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                        Spacer()
                        Text(e.window?.title ?? e.tab.title).font(Tokens.Text.caption)
                            .foregroundStyle(Tokens.AppColor.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct GeneralTab: View {
    @Bindable var settings: AppSettings
    let placement: PlacementStore
    let actions: StudioActions
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        GlassSection {
            InterfaceLanguagePicker()
            SettingToggle("Open Aethera Studio at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in LaunchAtLogin.set(on) }
        }
        GlassSection("Dictation") {
            DictationKeyPicker(settings: settings)
            SettingToggle("Mute the Mac while you dictate", isOn: $settings.dictationMutesMac)
            SettingPicker("Clean-up", selection: $settings.dictationPolish) {
                ForEach(AppSettings.DictationPolish.allCases) { Text($0.title).tag($0) }
            }
            SettingNote("Per-app levels and your words: Dictations in the sidebar.")
        }
        GlassSection("Language") {
            SettingPicker("Aethera speaks", selection: $settings.language) {
                ForEach(AppSettings.AssistantLanguage.allCases) { Text($0.title).tag($0) }
            }
            SettingNote("""
                Talking, dictation and replies all use this language; Aethera still reads messages and pages in \
                any language. Switch by voice (“switch to Russian”, “переключись на узбекский”, “oʻzbekchaga \
                oʻt”) or with the language button in the notch.
                """)
        }
        GlassSection("AI") { AIProviderForm() }
        GlassSection("Aethera's look") { FaceChoice(settings: settings).frame(maxWidth: .infinity) }
        GlassSection("Screen") {
            ScreenChoiceList(displays: DisplayInfo.current(), placement: placement, onChange: actions.placementChanged)
        }
        Button("Show welcome tour again", action: actions.showTour).buttonStyle(.glassSecondary).controlSize(.large)
    }
}

private struct DataTab: View {
    @Bindable var settings: AppSettings

    var body: some View {
        GlassSection("What Aethera records") {
            SettingNote("Aethera never keeps audio. Your dictations, conversations and memory stay as text on this Mac.")
            SettingToggle("Remember automatically", isOn: $settings.autoMemory)
            SettingNote("""
                After a conversation Aethera keeps what matters: facts about you and your work, how you want it \
                to answer, what's going on. Each needs your own words as proof; see or forget them in \
                Memory. Off: Aethera learns nothing new.
                """)
        }
    }
}

private struct AboutTab: View {
    @State private var showNotices = false
    private let center = UpdateCenter.shared

    private static var notices: String {
        Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? String(localized: "Not included in this build.")
    }

    var body: some View {
        GlassCard {
            VStack(spacing: Tokens.Space.m) {
                AppIconBadge(size: 72)
                Text(verbatim: AppName.studio).font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary)
                SettingNote("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")")
                SettingNote("Speech recognition: Telegram's tinyasr (GPL-3.0) and tinylid, on-device.")
                // Release builds update themselves (no button since 2026-12-14); this says what the last check found.
                if center.isConfigured, !center.status.isEmpty { SettingNote(verbatim: center.status) }
                Button("Acknowledgements…") { showNotices = true }.buttonStyle(.glassSecondary)
            }
            .padding(.vertical, Tokens.Space.l)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showNotices) {
            VStack(alignment: .trailing, spacing: Tokens.Space.m) {
                ScrollView {
                    Text(Self.notices).font(Tokens.Text.caption).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Done") { showNotices = false }.buttonStyle(.glassPrimary).keyboardShortcut(.defaultAction)
            }
            .padding(Tokens.Space.l)
            .frame(width: Tokens.Window.notices.width, height: Tokens.Window.notices.height)
        }
    }
}
