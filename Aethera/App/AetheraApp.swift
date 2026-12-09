import Carbon.HIToolbox
import SwiftUI

@main
struct AetheraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(delegate: delegate)
        } label: {
            Image("MenuBarIcon")
        }
        Settings {
            SettingsView(settings: delegate.settings, placement: delegate.placement,
                         onPlacementChange: { delegate.placementChanged() },
                         onShowOnboarding: { delegate.showOnboarding() },
                         onListeningToggle: { delegate.setListening(enabled: $0) },
                         speaker: delegate.speaker,
                         onCalibrate: { progress in await delegate.calibrateWake(progress: progress) },
                         onOpenWindow: { delegate.openWindow($0) })
        }
    }
}

/// Menu-bar menu: quick status and shortcuts; the product UI is the notch, configuration is in Settings (⌘,).
private struct MenuContent: View {
    let delegate: AppDelegate

    var body: some View {
        Text("Hold fn to dictate · say “Aethera” for commands")
        if !Permissions.accessibilityGranted || !Permissions.microphoneGranted {
            Button("Finish setup…") { delegate.showOnboarding() }
        }
        Divider()
        Button("Open Aethera") { delegate.openWindow() }
            .keyboardShortcut("o")
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")
        Button("Screen…") { delegate.chooseScreen() }
        Button("Aethera Browser") { AgentBrowser.shared.open(URL(string: "https://www.google.com")!) }
        Button("Sign in to Google in Aethera Browser…") { AgentBrowser.shared.open(AgentBrowser.googleSignIn) }
        Divider()
        Button("Quit Aethera") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings()
    let placement = PlacementStore()
    private(set) lazy var speaker = Speaker(settings: settings)
    private let model = NotchModel()
    private var panel: NotchPanelController?
    private var picker: ScreenPickerController?
    private var onboarding: OnboardingWindowController?
    private var hotkeys: HotkeyMonitor?
    /// ⌃⌘V: the last dictation typed again.
    private var repasteKey: GlobalHotKey?
    private var dictation: DictationController?
    private(set) var assistant: AssistantController?
    private var mainWindow: MainWindowController?

    /// Free the language model before exit: llama.cpp's Metal device aborts in its static destructor while a model
    /// is still loaded — every Quit showed up as a crash report (2026-11-12 23:28).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        assistant?.disable()
        NotesController.shared.shutdown()  // a recording stops; its audio stays in notes-work
        // The now-playing perl child outlives _exit otherwise (left running after the 2026-11-17 install).
        MediaAdapter.shared.stop()
        SystemMute.shared.releaseNow()  // never leave the Mac silent after a quit mid-dictation
        TelegramBridge.stop()  // its port and token die with the app
        // Quit never waits more than 5 s: a Telegram close that TDLib never answered left Quit (and every install)
        // hanging (2026-11-14 17:55). Everything is already saved; the clean-up below is a courtesy.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { _exit(0) }
        Task {
            await assistant?.brain.unload()
            await Embedder.shared.unload()
            await TelegramService.shared.shutdown()
            UserDefaults.standard.synchronize()
            // Everything is saved (SQLite commits per write). Skip C++ static teardown: TDLib's receive thread and
            // llama's Metal device both crashed the app in it at Quit (crash reports 2026-11-13 16:04 and 17:06).
            _exit(0)
        }
        return .terminateLater
    }

    /// Opening Aethera again (Finder, Spotlight, Launchpad) while it runs shows its window, like any Mac app.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow()
        return false
    }

    /// Settings toggle for the wake word.
    func setListening(enabled: Bool) {
        settings.listeningEnabled = enabled
        if enabled { Task { await assistant?.enable() } } else { assistant?.disable() }
    }

    /// `kill`/`pkill` (installs, logout) quits like ⌘Q: without it the process exited with the model still loaded and
    /// llama's Metal device aborted in its static destructor (crash report 2026-11-13 16:04).
    private var termSignal: DispatchSourceSignal?
    /// Wake / unlock observers for the morning briefing.
    private var briefingObservers: [NSObjectProtocol] = []
    /// F5: power source / Low Power Mode observers and the memory-pressure source.
    private var powerObservers: [NSObjectProtocol] = []
    private var memoryPressure: DispatchSourceMemoryPressure?

    /// F5: what Aethera keeps in memory follows the chosen mode, the power source and Low Power Mode.
    private func applyPower() {
        let battery = ComputerActions.batteryStatus()
        let policy = PowerPolicy.resolve(settings.powerMode, onBattery: battery.map { !$0.plugged } ?? false,
                                         lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        Log.app.notice("power mode: \(policy.mode.rawValue, privacy: .public)")
        Task { await assistant?.applyPower(policy) }
    }

    private func watchPower() {
        settings.onPowerMode = { [weak self] in self?.applyPower() }
        for name in [PowerWatcher.changedNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            powerObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyPower() }
            })
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let critical = source?.data.contains(.critical) == true
            MainActor.assumeIsolated { self?.assistant?.memoryPressure(critical: critical) }
        }
        source.resume()
        memoryPressure = source
    }

    private func quitOnTerm() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Not terminate() inside this handler: it runs as a main-queue item, and applicationShouldTerminate's 5 s
        // watchdog and clean-up Task wait on that same queue while AppKit waits for them — kill -TERM hung the app
        // until kill -9 (2026-11-29 install). A run-loop block leaves the main queue free during that wait.
        source.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        source.resume()
        termSignal = source
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests load the app as their host; don't open windows or ask for permissions there.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        quitOnTerm()
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
            Task {
                _ = await SelfTest.runIfRequested()
                // _exit like Quit: exit() runs C++ static teardown while TDLib's receive thread is still reading,
                // and every selftest ended in a crash report (2026-11-17 10:28, 10:30).
                fflush(stdout)
                _exit(0)
            }
            return
        }
        guard dictation == nil else {
            Log.app.error("applicationDidFinishLaunching called again — ignored")
            return
        }
        // Not in self-tests: a test process started the CRM schedule and reached for Telegram's database (2026-11-26).
        CRMSync.listenForRemoteTrigger()
        CRMSync.startSchedule()
        TelegramBridge.startIfEnabled()  // Claude Code's Telegram MCP; off unless the owner turned it on
        Log.app.notice("launch pid=\(ProcessInfo.processInfo.processIdentifier)")
        LaunchAtLogin.repointToThisCopy()
        DiskWatch.start(model: model)  // a full disk makes macOS empty the Core ML cache (the diarizer then recompiles)
        SystemMute.shared.restoreLeftover()  // a dictation cut short by a crash left the Mac muted
        let log = try? EventLog(url: EventLog.defaultURL())
        let transcriber = Transcriber()
        let recorder = AudioRecorder()
        // Load the Russian/English model once in the background at launch (~0.1 s); it unloads after 5 idle minutes.
        Task.detached(priority: .utility) { try? await transcriber.warmUp() }
        BrowserOpener.useOwnBrowser = settings.ownBrowser
        let brain = CommandBrain()  // one copy of the models for Aethera and polished dictation
        // Uzbek dictation (tinyasr uz): loaded only when the dictation language may use it (Automatic, Uzbek) — at launch,
        // or the moment the owner picks it — so the model load never lands on a key press.
        let uzbek = UzbekTranscriber()
        CRMVoice.engine = uzbek  // Aethera CRM voice messages use the same Uzbek copy
        CRMVoice.russian = transcriber  // …and the same Russian/English one for Russian ones
        TelegramSTT.shared.uzbek = uzbek  // the Telegram page's voice-to-text: the same model copies again
        TelegramSTT.shared.russianEnglish = transcriber
        TelegramSTT.shared.auto = AutoDictationEngine(russianEnglish: transcriber, uzbek: uzbek)
        if settings.language.usesUzbek { Task.detached(priority: .utility) { try? await uzbek.warmUp() } }
        model.languageCode = settings.language.code
        settings.onLanguage = { [weak model] language in
            model?.languageCode = language.code
            if language.usesUzbek { Task.detached(priority: .utility) { try? await uzbek.warmUp() } }
        }
        model.onLanguage = { [settings] in settings.language = settings.language.next }
        let controller = DictationController(model: model, transcriber: transcriber, log: log, settings: settings,
                                             recorder: recorder, brain: brain, uzbek: uzbek)
        dictation = controller
        let assistant = AssistantController(model: model, recorder: recorder, transcriber: transcriber,
                                      brain: brain, speaker: speaker,
                                      settings: settings, log: log)
        self.assistant = assistant
        assistant.uzbekEngine = AutoDictationEngine(russianEnglish: transcriber, uzbek: uzbek)  // Uzbek voice commands
        // Notes (calls, meetings, files) share the speech models; nothing of it runs until a recording starts.
        NotesController.shared.configure(transcriber: transcriber, uzbek: uzbek, settings: settings, notch: model)
        controller.onPressBegan = { [weak assistant] in assistant?.yieldToDictation() }
        controller.onPressEnded = { [weak assistant] in assistant?.suspended = false }
        // F5: the power mode is applied once listening has started (Battery may pause it), then on every change.
        Task { @MainActor [weak self] in
            if self?.settings.listeningEnabled == true { await assistant.enable() }
            self?.applyPower()
        }
        watchPower()
        let panel = NotchPanelController(model: model, store: placement) { [weak self] in
            // A new desk setup (e.g. monitor plugged in) — ask once where to live, unless onboarding will ask.
            guard self?.settings.onboardingCompleted == true else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.chooseScreen() } }
        }
        self.panel = panel
        picker = ScreenPickerController(store: placement) { [weak panel] in panel?.reposition() }
        onboarding = OnboardingWindowController(settings: settings, placement: placement,
                                                onPlacementChange: { [weak panel] in panel?.reposition() },
                                                onCalibrate: { [weak self] progress in
            await self?.calibrateWake(progress: progress) ?? ""
        }, onListening: { [weak self] on in self?.setListening(enabled: on) },
           onOpen: { [weak self] section in self?.mainWindow?.present(section) })
        assistant.onSessionStart = { [weak panel] in panel?.prepareForInteraction() }
        AgentBrowser.shared.model = model  // pages show inside the island
        mainWindow = MainWindowController(state: AppWindowState(log: log, memory: assistant.memory, settings: settings) { [weak assistant] text in
            await assistant?.typed(text)
        })
        model.onOpenApp = { [weak self] in self?.openWindow() }
        panel.show()
        WhatsNew.peekIfNew(on: model)
        if settings.checkForUpdates {
            Task { [weak model] in
                await UpdateCenter.shared.check()
                guard let update = UpdateCenter.shared.available else { return }
                model?.showPeek(.init(symbol: "arrow.down.circle", text: String(localized: "Aethera \(update.version) is ready"),
                                      detail: String(localized: "Settings → About → Install"), mark: true, urgency: 1), for: 8)
            }
        }
        let monitor = HotkeyMonitor(handsFree: { [settings] in settings.dictationHandsFree }) {
            [weak controller, weak panel] event in
            if event == .begin { panel?.prepareForInteraction() }
            controller?.handle(event)
        }
        monitor.start()
        repasteKey = GlobalHotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | controlKey) { [weak controller] in
            Task { await controller?.repasteLast() }
        }
        // F3: the morning briefing the first time the Mac is used in the morning — launch, wake from sleep, unlock.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            briefingObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak assistant] _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))  // the network and the screen are back
                    await assistant?.morningBriefing()
                }
            })
        }
        Task { @MainActor [weak assistant] in
            try? await Task.sleep(for: .seconds(20))
            await assistant?.morningBriefing()
        }
        hotkeys = monitor
        if !settings.onboardingCompleted { showOnboarding() }
        // Logged in before: reconnect to Telegram quietly (no login UI unless the session is gone).
        // Telegram connects when it is used (a command, its page) — not here: see TelegramService.ensureConnected.
    }

    func showOnboarding() { onboarding?.present() }
    func openWindow(_ section: AppSection? = nil) { mainWindow?.present(section) }

    /// Wake-word calibration from onboarding or Settings. During first-run setup Aethera may still be off (it starts
    /// once the microphone is allowed), so it is switched on here first.
    func calibrateWake(progress: @escaping @MainActor (String) -> Void) async -> String {
        guard let assistant else { return String(localized: "Aethera isn't ready yet.") }
        guard Permissions.microphoneGranted else { return String(localized: "Allow the microphone first.") }
        if assistant.phase == .off {
            settings.listeningEnabled = true
            await assistant.enable()
        }
        return await assistant.calibrateWake(progress: progress)
    }
    func chooseScreen() { picker?.present() }
    func placementChanged() { panel?.reposition() }
}
