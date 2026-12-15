import AppKit

/// "Now Playing" for every app — YouTube in a browser, Spotify, Music, podcasts (owner 2026-11-13: "it should act for
/// all media"). Since macOS 15.4 only Apple-signed processes may read it, so the bundled mediaremote-adapter
/// (BSD-3-Clause, built by scripts/build-mediaremote.sh) runs inside /usr/bin/perl and streams JSON lines; commands
/// go the same way. Nothing is polled: the stream only speaks when something changes.
final class MediaAdapter: @unchecked Sendable {
    static let shared = MediaAdapter()

    private let lock = NSLock()
    private var process: Process?
    private var state: [String: Any] = [:]
    private var buffer = Data()
    /// Merged now-playing state after every change (empty = nothing playing anywhere).
    var onUpdate: (@Sendable ([String: Any]) -> Void)?

    private var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("mediaremote") }
    private var script: URL? { folder?.appendingPathComponent("mediaremote-adapter.pl") }
    private var framework: URL? { folder?.appendingPathComponent("MediaRemoteAdapter.framework") }

    var isAvailable: Bool {
        guard let script, let framework else { return false }
        return FileManager.default.fileExists(atPath: script.path) && FileManager.default.fileExists(atPath: framework.path)
    }

    var hasMedia: Bool { lock.withLock { state["title"] != nil } }
    /// The stream is up: what it says about the players is worth something.
    var isWatching: Bool { isAvailable && lock.withLock { process != nil } }
    /// Something plays — in this app, when one is given (a browser's sound comes from a helper with a longer name).
    func isPlaying(in bundle: String? = nil) -> Bool {
        lock.withLock {
            guard state["title"] != nil, state["playing"] as? Bool == true else { return false }
            guard let bundle, let playing = (state["parentApplicationBundleIdentifier"] ?? state["bundleIdentifier"]) as? String
            else { return true }
            return playing == bundle
        }
    }

    func start() {
        guard isAvailable, lock.withLock({ process == nil }) else { return }
        let p = perl(["stream", "--debounce=150", "--micros"])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in self?.receive(h.availableData) }
        p.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.process = nil }
            // The adapter stopped (macOS update, perl killed): try again in a while, never in a tight loop.
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) { self.start() }
        }
        do {
            try p.run()
            lock.withLock { process = p }
        } catch {
            Log.app.error("media adapter didn't start")
        }
    }

    func stop() {
        let p = lock.withLock { () -> Process? in let p = process; process = nil; return p }
        p?.terminationHandler = nil
        p?.terminate()
    }

    /// MediaRemote command ids: 0 play, 1 pause, 2 toggle, 4 next, 5 previous — to whatever is playing now.
    func send(_ action: String) {
        let id = switch action {
        case "play": 0
        case "pause": 1
        case "next": 4
        case "previous": 5
        default: 2
        }
        run(["send", String(id)])
    }

    func seek(to seconds: Double) { run(["seek", String(Int(seconds * 1_000_000))]) }

    private func run(_ args: [String]) {
        guard isAvailable else { return }
        let p = perl(args)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    private func perl(_ args: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script?.path ?? "", framework?.path ?? ""] + args
        return p
    }

    /// Stream lines: {"type":"data","diff":Bool,"payload":{…}}; a diff updates the last full state, null removes a key.
    private func receive(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        var updates: [[String: Any]] = []
        lock.withLock {
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any] else { continue }
                state = Self.merge(state, payload, diff: obj["diff"] as? Bool ?? false)
                updates.append(state)
            }
        }
        if let last = updates.last { onUpdate?(last) }
    }

    nonisolated static func merge(_ old: [String: Any], _ payload: [String: Any], diff: Bool) -> [String: Any] {
        guard diff else { return payload }
        var s = old
        for (k, v) in payload {
            if v is NSNull { s[k] = nil } else { s[k] = v }
        }
        return s
    }

    /// The adapter's state → the notch's track (nil = nothing playing). Times come in microseconds (--micros).
    nonisolated static func track(from s: [String: Any], now: Date = .now) -> NotchModel.Track? {
        guard let title = s["title"] as? String, !title.isEmpty else { return nil }
        // A page playing in a browser can be reported by its helper process (WebKit's GPU process for Safari); the app
        // the owner sees is the parent — the smart notch matches it against the app in front.
        let bundle = s["parentApplicationBundleIdentifier"] as? String ?? s["bundleIdentifier"] as? String ?? ""
        let micros = { (k: String) -> Double in (s[k] as? NSNumber)?.doubleValue ?? 0 }
        let stamp = micros("timestampEpochMicros")
        let at = stamp > 0 ? Date(timeIntervalSince1970: stamp / 1_000_000) : now
        return NotchModel.Track(title: title, artist: s["artist"] as? String ?? "", app: appName(bundle),
                                playing: (s["playing"] as? Bool) ?? false, duration: micros("durationMicros") / 1_000_000,
                                position: micros("elapsedTimeMicros") / 1_000_000, positionAt: at,
                                id: "\(bundle):\(title)", bundle: bundle)
    }

    nonisolated static func appName(_ bundle: String) -> String {
        switch bundle {
        case "com.google.Chrome": "Chrome"
        case "com.apple.Safari": "Safari"
        case "com.spotify.client": "Spotify"
        case "com.apple.Music": "Music"
        case "com.apple.podcasts": "Podcasts"
        default: bundle.split(separator: ".").last.map(String.init)?.capitalized ?? "Media"
        }
    }
}
