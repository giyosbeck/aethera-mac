import SwiftUI

/// Standard macOS settings window (⌘,) with five tabs and a search over every setting.
struct SettingsView: View {
    let settings: AppSettings
    let placement: PlacementStore
    let onPlacementChange: () -> Void
    let onShowOnboarding: () -> Void
    let onListeningToggle: (Bool) -> Void
    let speaker: Speaker
    let onCalibrate: (@escaping @MainActor (String) -> Void) async -> String
    /// Opens a page of the Aethera window (search results for things that live there).
    var onOpenWindow: (AppSection) -> Void = { _ in }
    @State private var tab: SettingsTab = .general
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search settings", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding([.horizontal, .top], Tokens.Space.m)
            if query.isEmpty { tabs } else { results }
        }
        .frame(width: Tokens.Window.settings.width, height: Tokens.Window.settings.height)
    }

    private var results: some View {
        let found = SettingsSearch.results(query)
        return List {
            if found.isEmpty {
                Text("No setting matches “\(query)”").foregroundStyle(.secondary)
            }
            ForEach(found) { e in
                Button {
                    if let page = e.window { onOpenWindow(page) } else { tab = e.tab }
                    query = ""
                } label: {
                    HStack {
                        Text(e.displayTitle)
                        Spacer()
                        Text(e.window == nil ? e.tab.title : String(localized: "Aethera window"))
                            .font(Tokens.Text.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            GeneralTab(settings: settings, placement: placement, onPlacementChange: onPlacementChange,
                       onShowOnboarding: onShowOnboarding)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            AssistantTab(settings: settings, onToggle: onListeningToggle, speaker: speaker, onCalibrate: onCalibrate)
                .tabItem { Label("Aethera", systemImage: "waveform.circle") }.tag(SettingsTab.aethera)
            PermissionsTab()
                .tabItem { Label("Permissions", systemImage: "lock.shield") }.tag(SettingsTab.permissions)
            DataTab(settings: settings)
                .tabItem { Label("Data", systemImage: "externaldrive") }.tag(SettingsTab.data)
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
    }
}

struct GeneralTab: View {
    @Bindable var settings: AppSettings
    let placement: PlacementStore
    let onPlacementChange: () -> Void
    let onShowOnboarding: () -> Void
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var interfaceLanguage = InterfaceLanguage.current

    var body: some View {
        Form {
            Section {
                Picker("Interface language", selection: $interfaceLanguage) {
                    ForEach(InterfaceLanguage.allCases) { language in
                        if language == .system {
                            Text("System").tag(language)
                        } else {
                            Text(verbatim: language.endonym).tag(language)
                        }
                    }
                }
                .onChange(of: interfaceLanguage) { _, language in language.apply() }
                if interfaceLanguage != InterfaceLanguage.atLaunch {
                    HStack {
                        Text("Restart Aethera to use the new language.")
                            .font(Tokens.Text.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart Aethera") { AppRelauncher.relaunch() }
                    }
                }
            }
            Section {
                Toggle("Open Aethera at login", isOn: $launchAtLogin)
                Toggle("Check for updates when Aethera opens", isOn: $settings.checkForUpdates)
                    .disabled(!UpdateCenter.shared.isConfigured)
                    .onChange(of: launchAtLogin) { _, on in LaunchAtLogin.set(on) }
                LabeledContent("Dictation key") { Text("Hold fn (🌐)") }
                Toggle("Tap fn twice for hands-free", isOn: $settings.dictationHandsFree)
                Text("fn again finishes, Esc cancels, ⌃⌘V types the last dictation again.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                Toggle("Mute the Mac while you dictate", isOn: $settings.dictationMutesMac)
                Picker("Clean-up", selection: $settings.dictationPolish) {
                    ForEach(AppSettings.DictationPolish.allCases) { Text($0.title).tag($0) }
                }
                Text("Per-app levels, your words and snippets: Aethera window → Dictations.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                Picker("Aethera speaks", selection: $settings.language) {
                    ForEach(AppSettings.AssistantLanguage.allCases) { Text($0.title).tag($0) }
                }
                Text("""
                    Talking, dictation and replies all use this language; Aethera still reads messages and pages in \
                    any language. Switch by voice (“switch to Russian”, “переключись на узбекский”, “oʻzbekchaga \
                    oʻt”) or with the language button in the notch.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("AI") {
                AIProviderForm()
            }
            Section("Research") {
                Picker("Web search", selection: $settings.researchSearch) {
                    ForEach(AppSettings.ResearchSearch.allCases) { Text($0.title).tag($0) }
                }
                Text(WebSearch.status(settings.researchSearch, WebSearch.availability))
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Screen") {
                ScreenChoiceList(displays: DisplayInfo.current(), placement: placement, onChange: onPlacementChange)
            }
            Section("Notch") {
                Toggle("Smart notch", isOn: $settings.smartNotch)
                Text("Music and video step aside while their app is in front or a video fills the screen, and the notch moves only when something changes — easier on the battery. Off: whatever plays always shows.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Show welcome tour again", action: onShowOnboarding)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PermissionsTab: View {
    @State private var mic = Permissions.microphoneGranted
    @State private var ax = Permissions.accessibilityGranted
    @State private var fn = FnKeyUsage.current
    @State private var location = LocationProvider.shared.isAllowed
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            row("Microphone", ok: mic, action: SystemLinks.openMicrophone)
            row("Accessibility", ok: ax, action: SystemLinks.openAccessibility)
            LabeledContent("Location (weather, local time)") {
                HStack {
                    StatusPill(text: location ? String(localized: "Allowed") : String(localized: "Not allowed"),
                               kind: location ? .ok : .needed)
                    if !location {
                        Button("Allow") { LocationProvider.shared.requestAccess() }
                        Button("Open settings", action: SystemLinks.openLocation)
                    }
                }
            }
            LabeledContent("fn key action") {
                HStack {
                    StatusPill(text: fn?.label ?? String(localized: "Unknown"), kind: fn == .doNothing ? .ok : .needed)
                    if fn != .doNothing { Button("Open Keyboard settings", action: SystemLinks.openKeyboard) }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(tick) { _ in
            mic = Permissions.microphoneGranted
            ax = Permissions.accessibilityGranted
            fn = FnKeyUsage.current
            location = LocationProvider.shared.isAllowed
        }
    }

    private func row(_ title: LocalizedStringKey, ok: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            HStack {
                StatusPill(text: ok ? String(localized: "Allowed") : String(localized: "Not allowed"),
                           kind: ok ? .ok : .needed)
                if !ok { Button("Open settings", action: action) }
            }
        }
    }
}

private struct DataTab: View {
    @Bindable var settings: AppSettings
    @State private var stats = DataStats.snapshot()
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section("What Aethera records") {
                Picker("Collection", selection: $settings.dataLevel) {
                    ForEach(DataCollectionLevel.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text(settings.dataLevel.detail).font(Tokens.Text.caption).foregroundStyle(.secondary)
                Toggle("Remember automatically", isOn: $settings.autoMemory)
                Text("""
                    After a conversation Aethera keeps what matters: facts about you and your work, how you want it \
                    to answer, what's going on. Each needs your own words as proof; see or forget them in the \
                    Aethera window → Memory. Off: only what you ask it to remember.
                    """)
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
            Section("Storage on this Mac") {
                LabeledContent("Used") { Text(ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file)) }
                LabeledContent("Audio clips") { Text(verbatim: "\(stats.audioClips)") }
                HStack {
                    Button("Open data folder") { NSWorkspace.shared.open(DataStats.folder) }
                    Spacer()
                    Button("Delete recorded audio…", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { stats = DataStats.snapshot() }
        .confirmationDialog("Delete all recorded audio?", isPresented: $confirmDelete) {
            Button("Delete audio", role: .destructive) {
                try? DataStats.deleteAudio()
                stats = DataStats.snapshot()
            }
        } message: {
            Text("This cannot be undone. Transcripts and timings stay.")
        }
    }
}

private struct AboutTab: View {
    @State private var showNotices = false
    private let center = UpdateCenter.shared

    @ViewBuilder private var updates: some View {
        HStack(spacing: Tokens.Space.s) {
            if center.available != nil {
                Button("Install \(center.available?.version ?? "")") { Task { await center.install() } }
                    .disabled(center.busy)
            } else {
                Button("Check for updates") { Task { await center.check() } }
                    .disabled(center.busy || !center.isConfigured)
            }
            if center.busy { ProgressView().controlSize(.small) }
        }
        Text(center.isConfigured ? center.status : String(localized: "Updates are not set up for this copy."))
            .font(Tokens.Text.caption).foregroundStyle(.secondary)
    }
    private static var notices: String {
        Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? String(localized: "Not included in this build.")
    }

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            AppIconBadge(size: 72)
            Text("Aethera").font(Tokens.Text.title)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")")
                .font(Tokens.Text.caption).foregroundStyle(.secondary)
            Text("Speech recognition: Telegram's tinyasr (GPL-3.0) and tinylid, on-device.")
                .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            updates
            Button("Acknowledgements…") { showNotices = true }
        }
        .padding(Tokens.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showNotices) {
            VStack(alignment: .trailing, spacing: Tokens.Space.m) {
                ScrollView {
                    Text(Self.notices).font(Tokens.Text.caption).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Done") { showNotices = false }.keyboardShortcut(.defaultAction)
            }
            .padding(Tokens.Space.l)
            .frame(width: Tokens.Window.settings.width, height: Tokens.Window.settings.height)
        }
    }
}
