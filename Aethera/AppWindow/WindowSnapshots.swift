import AppKit
import SwiftUI

/// `Aethera --selftest-window DIR`: every page of the Aethera window as PNG, light and dark, filled with demo data
/// in a temporary folder (never the owner's own conversations).
@MainActor
enum WindowSnapshots {
    static func render(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-window-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let memory = try? MemoryStore(url: tmp.appendingPathComponent("memory.sqlite"))
        let log = try? EventLog(url: tmp.appendingPathComponent("events.sqlite"))
        await seed(memory, log)
        let settings = AppSettings(defaults: UserDefaults(suiteName: "aethera-window-snapshots") ?? .standard)
        let state = AppWindowState(log: log, memory: memory, settings: settings) { _ in "Demo reply." }
        state.notesFolder = tmp.appendingPathComponent("Notes", isDirectory: true)
        seedNotes(in: state.notesFolder)
        await state.refresh()
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for section in AppSection.allCases where section != .browser {
                state.section = section
                let name = "\(section.rawValue)-\(appearance == .aqua ? "light" : "dark").png"
                await snapshot(MainWindowView(state: state), appearance: appearance,
                               to: dir.appendingPathComponent(name))
            }
        }
        // The Dictations page's editor tabs (Words and Snippets show this Mac's own files).
        state.section = .dictations
        for tab in DictationTab.allCases where tab != .history {
            state.dictationTab = tab
            await snapshot(MainWindowView(state: state), appearance: .aqua,
                           to: dir.appendingPathComponent("dictations-\(tab.rawValue)-light.png"))
        }
        state.dictationTab = .history
        // Settings → General, tall enough to show every section, with throw-away settings (not the owner's).
        let suite = "aethera.snapshots.\(UUID())"
        if let defaults = UserDefaults(suiteName: suite) {
            let general = GeneralTab(settings: AppSettings(defaults: defaults), placement: PlacementStore(defaults: defaults),
                                     onPlacementChange: {}, onShowOnboarding: {})
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let name = "settings-general-\(appearance == .aqua ? "light" : "dark").png"
                await snapshot(general, appearance: appearance, to: dir.appendingPathComponent(name),
                               size: CGSize(width: Tokens.Window.settings.width, height: Tokens.Window.settings.height * 2))
            }
            defaults.removePersistentDomain(forName: suite)
        }
        await renderTour(to: dir)
        print("{\"window_snapshots\":\"\(dir.path)\"}")
    }

    /// The onboarding steps changed on 2026-11-14 (language, listening, voice lesson, connect, ready), with throw-away
    /// settings; Uzbek picked so the reply picker shows too.
    private static func renderTour(to dir: URL) async {
        let suite = "aethera.snapshots.tour.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.language = .uzbek
        for step in [OnboardingModel.Step.welcome, .microphone, .fnKey, .language, .personal, .listening, .wakeWord, .connect, .cloud, .notes, .ready] {
            defaults.set(step.rawValue, forKey: "onboarding.step")
            let model = OnboardingModel(defaults: defaults)
            model.listening = step == .wakeWord
            let view = OnboardingView(model: model, settings: settings, placement: PlacementStore(defaults: defaults),
                                      onPlacementChange: {}, onCalibrate: { _ in "" }, onListening: { _ in },
                                      onOpen: { _ in }, onFinish: {})
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let name = "onboarding-\(step)-\(appearance == .aqua ? "light" : "dark").png"
                await snapshot(view, appearance: appearance, to: dir.appendingPathComponent(name),
                               size: Tokens.Window.onboarding, settle: step == .cloud ? .seconds(3) : .milliseconds(700))
            }
        }
    }

    /// Two demo notes in the temporary folder (the Notes page lists files, never the owner's own notes here).
    private static func seedNotes(in folder: URL) {
        let lines = [NoteLine(speaker: "me", start: 2, end: 6, text: "Let's go through the warehouse budget."),
                     NoteLine(speaker: "s1", start: 7, end: 12, text: "The rent went up to 4,200 a month.")]
        let speakers = [NoteSpeaker(id: "me", name: "Me", isMe: true), NoteSpeaker(id: "s1", name: "Speaker 1")]
        for (title, hours) in [("Warehouse budget review", 2.0), ("Interview with Lola", 30.0)] {
            let doc = NoteDocument(title: title, started: Date.now.addingTimeInterval(-hours * 3600), seconds: 1520,
                                   source: .call, speakers: speakers, lines: lines,
                                   summary: NoteSummary(title: title, summary: "The rent rose.", points: [], actions: []),
                                   language: .english)
            _ = try? NoteStore.save(doc, in: folder)
        }
    }

    private static func seed(_ memory: MemoryStore?, _ log: EventLog?) async {
        let start = Date.now.addingTimeInterval(-3 * 3600)
        let talk = [
            ("What's the total in the sales Excel?", "The total is 47,100,000 across 7 sales."),
            ("Who is the biggest client?", "Zafar Opt, with 19,950,000."),
            ("Make a dashboard from it", "Done — it's open in your browser."),
        ]
        for (i, t) in talk.enumerated() {
            await memory?.addRound(user: t.0, reply: t.1, at: start.addingTimeInterval(Double(i) * 40))
        }
        await memory?.addRound(user: "Set a timer for 10 minutes", reply: "Timer set for 10 minutes.",
                               at: start.addingTimeInterval(-26 * 3600))
        _ = try? await memory?.save("My car is parked on level 2")
        _ = try? await memory?.save("Weekly team call is on Wednesdays at 10")
        let dictation = EventLog.Entry(kind: "dictation", app: "com.apple.Notes",
                                       transcript: "", output: "Meet on Friday at 3 to discuss the warehouse budget.",
                                       audioMs: 0, sttMs: 0, insertMs: 0, totalMs: 0, confidence: 1, audioFile: nil, error: nil)
        try? await log?.append(dictation)
    }

    /// `settle`: how long the view gets to load before the picture (the AI step reads the Keychain first).
    private static func snapshot(_ view: some View, appearance: NSAppearance.Name, to url: URL,
                                 size: CGSize = Tokens.Window.main, settle: Duration = .milliseconds(700)) async {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: settle)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
