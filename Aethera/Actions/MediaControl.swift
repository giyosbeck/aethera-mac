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

    /// Sends the action; returns the player's name (nil = fell back to the media key). Whatever is playing (YouTube in a
    /// browser too) gets it through the adapter, unless the command names Spotify or Music.
    @discardableResult
    static func send(_ action: String, command: String = "") async -> String? {
        let named = command.lowercased().range(of: #"(spotify|спотиф|спотифай|apple music|music app|itunes)"#,
                                               options: .regularExpression) != nil
        if !named, MediaAdapter.shared.isAvailable, MediaAdapter.shared.hasMedia {
            MediaAdapter.shared.send(action)
            return "now playing"
        }
        guard let p = await player() else {
            await MainActor.run { MediaKeys.send(action) }
            return nil
        }
        let r = await ScriptActions.run("tell application \"\(p.name)\" to \(verb(action))", timeout: 8)
        if r.error != nil {
            await MainActor.run { MediaKeys.send(action) }
            return nil
        }
        return p.name
    }
}
