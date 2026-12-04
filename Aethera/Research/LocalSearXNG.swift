import Foundation

/// SearXNG on this Mac (scripts/install-searxng.sh, honest mode: no browser disguise, Google engines removed).
/// Started for a research job and stopped after it — nothing runs while there is no research. Its launcher exits by
/// itself if the app goes away, so a crash leaves no server behind.
actor LocalSearXNG {
    static let shared = LocalSearXNG()

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/searxng", isDirectory: true)
    }
    nonisolated static let port = 18888
    nonisolated static var base: URL { URL(string: "http://127.0.0.1:\(port)")! }

    nonisolated static var isInstalled: Bool {
        ["venv/bin/python", "aethera_run.py", "settings.yml"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    private var process: Process?
    /// Research jobs using it now; it stops when the last one ends.
    private var users = 0

    /// Starts it (or finds it already answering); true once it answers. Every call is paired with `stop()`.
    func start() async -> Bool {
        users += 1
        if await Self.healthy() { return true }
        if process?.isRunning != true {
            guard Self.isInstalled else { return false }
            let p = Process()
            p.executableURL = Self.folder.appendingPathComponent("venv/bin/python")
            p.arguments = [Self.folder.appendingPathComponent("aethera_run.py").path]
            p.currentDirectoryURL = Self.folder
            var env = ProcessInfo.processInfo.environment
            env["SEARXNG_SETTINGS_PATH"] = Self.folder.appendingPathComponent("settings.yml").path
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch {
                Log.assistant.error("searxng: could not start")
                return false
            }
            process = p
        }
        for _ in 0..<40 {  // ~4 s measured; 20 s at most
            try? await Task.sleep(for: .milliseconds(500))
            if await Self.healthy() { return true }
        }
        Log.assistant.error("searxng: no answer after 20 s")
        return false
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0, let p = process else { return }
        if p.isRunning { p.terminate() }
        process = nil
    }

    nonisolated static func healthy() async -> Bool {
        let req = URLRequest(url: base.appendingPathComponent("healthz"), timeoutInterval: 1)
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}
