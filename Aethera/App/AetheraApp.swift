import Carbon.HIToolbox
import SwiftUI

/// Started by `AetheraMain` (the --mcp server branches off before it).
struct AetheraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(delegate: delegate)
        } label: {
            Image("MenuBarIcon")
        }
        .commands {
            // Settings are a page of the Studio, not a window of their own; ⌘, stays where every Mac app has it.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.openWindow(.settings) }.keyboardShortcut(",")
            }
        }
    }
}

/// Menu-bar menu: quick status and shortcuts; the product UI is the notch, what is made and kept is in the Studio.
private struct MenuContent: View {
    let delegate: AppDelegate

    var body: some View {
        Text("Talk in the notch · hold \(delegate.settings.dictationKeyLabel) to dictate")
        if !Permissions.accessibilityGranted || !Permissions.microphoneGranted {
            Button("Finish setup…") { delegate.showOnboarding() }
        }
        Divider()
        Button("Open Aethera Studio") { delegate.openWindow() }
            .keyboardShortcut("o")
        Button("Settings…") { delegate.openWindow(.settings) }
            .keyboardShortcut(",")
        Button("Screen…") { delegate.chooseScreen() }
        Divider()
        Button("Quit Aethera Studio") { NSApplication.shared.terminate(nil) }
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

    /// Free the embedding model before exit: llama.cpp's Metal device aborts in its static destructor while a model
    /// is still loaded — every Quit showed up as a crash report (2026-11-12 23:28).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let videos = mainWindow?.state.videos, making = videos?.unfinished == true
        // A kill or an update has nobody to ask.
        if making, !quitting, !Self.quitsAnyway() {
            AppRelauncher.stay()
            return .terminateCancel
        }
        videos?.close()
        assistant?.disable()
        // The now-playing perl child outlives _exit otherwise (left running after the 2026-11-17 install).
        MediaAdapter.shared.stop()
        SystemMute.shared.releaseNow()  // never leave the Mac silent after a quit mid-dictation
        // Quit never waits more than 5 s, whatever holds the main queue. Everything is already saved; the clean-up below is
        // a courtesy.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { _exit(0) }
        Task {
            // The programs that were working on a video see the stop within a fifth of a second.
            if making { try? await Task.sleep(for: .milliseconds(500)) }
            UserDefaults.standard.synchronize()
            await AppRelauncher.openIfAsked()
            await Embedder.shared.unload()
            // Everything is saved (SQLite commits per write). Skip C++ static teardown: llama's Metal device
            // crashed the app in it at Quit (crash report 2026-11-13 17:06).
            _exit(0)
        }
        return .terminateLater
    }

    private static func quitsAnyway() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "A video is still being made")
        alert.informativeText = String(localized: "If you quit now, it is lost and has to be made again.")
        alert.addButton(withTitle: String(localized: "Keep working"))
        alert.addButton(withTitle: String(localized: "Quit anyway")).hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Opening Aethera again (Finder, Spotlight, Launchpad) while it runs shows its window, like any Mac app.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow()
        return false
    }

    /// `kill`/`pkill` (installs, logout) quits like ⌘Q: without it the process exited with the model still loaded and
    /// llama's Metal device aborted in its static destructor (crash report 2026-11-13 16:04).
    private var termSignal: DispatchSourceSignal?
    private var quitting = false
    /// F5: power source / Low Power Mode observers and the memory-pressure source.
    private var powerObservers: [NSObjectProtocol] = []
    private var memoryPressure: DispatchSourceMemoryPressure?

    /// F5: what Aethera keeps in memory follows the chosen mode, the power source and Low Power Mode.
    private func applyPower() {
        let battery = ComputerActions.batteryStatus()
        let policy = PowerPolicy.resolve(settings.powerMode, onBattery: battery.map { !$0.plugged } ?? false,
                                         lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        Log.app.notice("power mode: \(policy.mode.rawValue, privacy: .public)")
        assistant?.applyPower(policy)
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
        source.setEventHandler { [weak self] in
            RunLoop.main.perform { MainActor.assumeIsolated {
                self?.quitting = true
                NSApp.terminate(nil)
            } }
        }
        source.resume()
        termSignal = source
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests load the app as their host: start nothing there (no windows, permissions, models, migrations),
        // and never host them in the owner's settings domain (TestHost).
        guard !TestHost.isActive else {
            if let problem = TestHost.problem(bundleID: Bundle.main.bundleIdentifier) { fatalError(problem) }
            return
        }
        quitOnTerm()
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
            Task {
                _ = await SelfTest.runIfRequested()
                // _exit like Quit: skips C++ static teardown while engine threads may still run (with TDLib in the
                // app every selftest ended in a crash report, 2026-11-17 10:28, 10:30).
                fflush(stdout)
                _exit(0)
            }
            return
        }
        guard dictation == nil else {
            Log.app.error("applicationDidFinishLaunching called again — ignored")
            return
        }
        Log.app.notice("launch pid=\(ProcessInfo.processInfo.processIdentifier)")
        LaunchAtLogin.repointToThisCopy()
        LaunchAtLogin.enableOnFirstLaunch()
        LegacyCleanup.runIfNeeded()
        DiskWatch.start(model: model)  // the notch warns before a full disk makes macOS delete app caches
        SystemMute.shared.restoreLeftover()  // a dictation cut short by a crash left the Mac muted
        let log = try? EventLog(url: EventLog.defaultURL())
        let transcriber = Transcriber()
        let recorder = AudioRecorder()
        // Load the Russian/English model once in the background at launch (~0.1 s); it unloads after 5 idle minutes.
        Task.detached(priority: .utility) { try? await transcriber.warmUp() }
        let brain = CommandBrain()  // one copy of the models for Aethera and polished dictation
        // Uzbek dictation (tinyasr uz): loaded only when the dictation language may use it (Automatic, Uzbek) — at launch,
        // or the moment the owner picks it — so the model load never lands on a key press.
        let uzbek = UzbekTranscriber()
        if settings.language.usesUzbek { Task.detached(priority: .utility) { try? await uzbek.warmUp() } }
        model.languageCode = settings.language.code
        settings.onLanguage = { [weak model] language in
            model?.languageCode = language.code
            if language.usesUzbek { Task.detached(priority: .utility) { try? await uzbek.warmUp() } }
        }
        model.onLanguage = { [settings] in settings.language = settings.language.next }
        model.look = settings.look
        settings.onLook = { [weak model] in model?.look = $0 }
        model.onLook = { [settings] in settings.look = settings.look.next }
        model.voice = speaker.envelope  // the character moves with the voice
        let controller = DictationController(model: model, transcriber: transcriber, log: log, settings: settings,
                                             recorder: recorder, brain: brain, uzbek: uzbek)
        dictation = controller
        let assistant = AssistantController(model: model, recorder: recorder, transcriber: transcriber,
                                      brain: brain, speaker: speaker,
                                      settings: settings, log: log)
        self.assistant = assistant
        assistant.uzbekEngine = AutoDictationEngine(russianEnglish: transcriber, uzbek: uzbek)  // Uzbek voice commands
        controller.onPressBegan = { [weak assistant] in assistant?.yieldToDictation() }
        controller.onPressEnded = { [weak assistant] in assistant?.suspended = false }
        applyPower()  // F5: now, then on every change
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
                                                onFinish: { [weak self] in self?.openWindow(.home) })
        assistant.onSessionStart = { [weak panel, weak model] in
            panel?.prepareForInteraction()
            model?.dictating = false  // a conversation right after a dictation takes the big island
        }
        let actions = StudioActions(talk: { [weak model] in model?.onTalk?() },
                                    placementChanged: { [weak self] in self?.placementChanged() },
                                    showTour: { [weak self] in self?.showOnboarding() })
        mainWindow = MainWindowController(state: AppWindowState(log: log, memory: assistant.memory, settings: settings,
                                                                placement: placement, actions: actions) { [weak assistant] text in
            await assistant?.typed(text)
        })
        model.onOpenApp = { [weak self] in self?.openWindow() }
        panel.show()
        WhatsNew.peekIfNew(on: model)
        // An update restarts the app: never in the middle of a talk, a timer or a file being made.
        UpdateCenter.shared.startAutomatic { [weak model, weak assistant, weak self] in
            model?.state != .idle || assistant?.phase == .session || assistant?.runner.timers.isRunning == true
                || model?.mediaJob?.isWorking == true || self?.mainWindow?.state.maker.unfinished == true
                || self?.mainWindow?.state.videos.unfinished == true
        }
        let monitor = HotkeyMonitor(key: { [settings] in (settings.dictationKey, settings.dictationShortcut) }) {
            [weak controller, weak panel] event in
            if event == .begin { panel?.prepareForInteraction() }
            controller?.handle(event)
        }
        monitor.start()
        settings.onDictationKey = { [weak monitor] in monitor?.reload() }
        repasteKey = GlobalHotKey(keyCode: kVK_ANSI_V, modifiers: cmdKey | controlKey) { [weak controller] in
            Task { await controller?.repasteLast() }
        }
        hotkeys = monitor
        if !settings.onboardingCompleted { showOnboarding() }
        else if let page = AppRelauncher.asked(CommandLine.arguments).flatMap(AppSection.init) { openWindow(page) }
    }

    func showOnboarding() { onboarding?.present() }
    func openWindow(_ section: AppSection? = nil) { mainWindow?.present(section) }

    func chooseScreen() { picker?.present() }
    func placementChanged() { panel?.reposition() }
}
