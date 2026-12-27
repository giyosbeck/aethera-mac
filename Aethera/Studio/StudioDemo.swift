import Foundation

/// A Studio filled with demo data in a temporary folder, for pictures — never the owner's own conversations or files.
@MainActor
struct StudioDemo {
    let state: AppWindowState
    let defaults: UserDefaults
    private let folder: URL
    private let suite: String

    static func make() async -> StudioDemo {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-studio-\(UUID().uuidString)")
        let suite = "aethera.snapshots.\(UUID())"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let memory = try? MemoryStore(url: folder.appendingPathComponent("memory.sqlite"))
        let log = try? EventLog(url: folder.appendingPathComponent("events.sqlite"))
        await seed(memory, log)
        let works = seedWorks(in: folder.appendingPathComponent("Works"))
        let settings = AppSettings(defaults: defaults)
        settings.language = .uzbek  // the reply picker shows too
        // No AI is asked for a picture.
        let videos = VideoQueue(director: Director { _, _, _ in throw LLMError.notConnected },
                                maker: FilmMaker(writer: FilmWriter { _, _, _ in throw LLMError.notConnected }))
        let state = AppWindowState(log: log, memory: memory, settings: settings, placement: PlacementStore(defaults: defaults), videos: videos,
                                   workFiles: { works }) { _ in "Demo reply." }
        await state.refresh()
        return StudioDemo(state: state, defaults: defaults, folder: folder, suite: suite)
    }

    func clean() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private static func seedWorks(in folder: URL) -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = ["Interview.srt", "sales — dashboard.html", "Lecture 3.txt", "Workshop tour.srt", "stock — dashboard.html"]
        return names.enumerated().map { i, name in
            let file = folder.appendingPathComponent(name)
            try? Data("demo".utf8).write(to: file)
            try? FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-Double(i) * 9000)],
                                                   ofItemAtPath: file.path)
            return file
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
        _ = try? await log?.append(dictation)
    }
}
