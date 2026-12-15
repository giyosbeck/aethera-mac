import AppKit

/// Play/pause/next for the player the owner uses. The system media key goes to the "now playing" app — and when
/// nothing has played yet macOS hands it to Apple Music, which opened instead of Spotify (owner 2026-11-13 10:10).
/// So the player is told directly: the running one (Spotify first), else Spotify if installed; the media key only
/// when there is no scriptable player at all.
enum MediaControl {
    static let spotify = (bundle: "com.spotify.client", name: "Spotify")
    static let music = (bundle: "com.apple.Music", name: "Music")

    /// Which app gets the command.
    @MainActor static func player() -> (bundle: String, name: String)? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if let p = [spotify, music].first(where: { running.contains($0.bundle) }) { return p }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: spotify.bundle) != nil { return spotify }
        return nil
    }

    /// AppleScript verb for an action: "toggle" (the notch button), "play", "pause", "next", "previous".
    nonisolated static func verb(_ action: String) -> String {
        switch action {
        case "next": "next track"
        case "previous": "previous track"
        case "pause": "pause"
        case "play": "play"
        default: "playpause"
        }
    }

    /// The AI's word as one of ours; nil for one that means nothing here (it would have toggled the player).
    nonisolated static func action(_ word: String) -> String? {
        switch word.lowercased() {
        case "play", "resume", "continue", "unpause": "play"
        case "pause", "stop": "pause"
        case "next", "skip": "next"
        case "previous", "prev", "back": "previous"
        case "fullscreen", "full screen": "fullscreen"
        default: nil
        }
    }

    /// Sends the action; false when there is nothing it could act on, or nothing plays after a "play" (an empty player has
    /// no song to go on with): "Playing." was said either way until 2026-12-15. Whatever is playing (YouTube in a browser
    /// too) gets it through the adapter, unless the command names Spotify or Music.
    @discardableResult
    static func send(_ action: String, command: String = "") async -> Bool {
        let named = command.lowercased().range(of: #"(spotify|спотиф|спотифай|apple music|music app|itunes)"#,
                                               options: .regularExpression) != nil
        if !named, MediaAdapter.shared.isAvailable, MediaAdapter.shared.hasMedia {
            MediaAdapter.shared.send(action)
            return await started(action)
        }
        var target = await player()
        if action != "play", let p = target, !(await isRunning(p.bundle)) { target = nil }
        guard let p = target else {
            // The media key would only open Apple Music; with no adapter there is no telling, so it is sent.
            guard !MediaAdapter.shared.isAvailable else { return false }
            await MainActor.run { MediaKeys.send(action) }
            return true
        }
        let r = await ScriptActions.run("tell application \"\(p.name)\" to \(verb(action))", timeout: 8)
        if r.error != nil {
            await MainActor.run { MediaKeys.send(action) }
        }
        return await started(action, in: p.bundle)
    }

    @MainActor private static func isRunning(_ bundle: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }

    /// Whether something plays after "play" — in that player, when one was told — up to 4 s, as a player that had to be
    /// opened needs. Other actions, and a Mac where this can't be seen, count as done.
    private static func started(_ action: String, in bundle: String? = nil) async -> Bool {
        guard action == "play", MediaAdapter.shared.isWatching else { return true }
        for _ in 0..<40 {
            if MediaAdapter.shared.isPlaying(in: bundle) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
}
