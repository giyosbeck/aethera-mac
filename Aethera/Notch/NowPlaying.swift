import AppKit

/// What's playing in Spotify or Apple Music, for the notch player and the closed-notch music activity.
/// Event-driven: both apps post a distributed notification on every play/pause/track change (no permission, no
/// polling). The position is extrapolated from the last report; artwork and the exact position come from the app's
/// AppleScript, only once Automation is already allowed (never a surprise prompt). Commands go to the app directly
/// (MediaControl) — the media key opened Apple Music instead of Spotify (owner 2026-11-13).
@MainActor
final class NowPlaying {
    private let model: NotchModel
    private var observers: [NSObjectProtocol] = []
    private var artFor = ""

    init(model: NotchModel) {
        self.model = model
    }

    func start() {
        // Every app's media (YouTube in a browser too) when the adapter is bundled; Spotify/Music notifications else.
        let adapter = MediaAdapter.shared
        if adapter.isAvailable {
            adapter.onUpdate = { [weak self] state in
                let track = MediaAdapter.track(from: state)
                let art = state["artworkData"] as? String
                Task { @MainActor in self?.adapterUpdate(track, artBase64: art) }
            }
            adapter.start()
            return
        }
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        for (name, app) in [("com.spotify.client.PlaybackStateChanged", MediaControl.spotify),
                            ("com.apple.Music.playerInfo", MediaControl.music)] {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                let info = Self.parse(note.userInfo ?? [:], app: app.name, bundle: app.bundle)
                MainActor.assumeIsolated { self.update(info) }
            })
        }
        Task { await refreshFromApp() }
    }

    /// The notification's fields → our info. Spotify reports the duration in ms and the position in s; Music reports
    /// "Total Time" in ms and no position (it comes from the script).
    nonisolated static func parse(_ u: [AnyHashable: Any], app: String, bundle: String = "") -> NotchModel.Track? {
        let state = (u["Player State"] as? String ?? "").lowercased()
        guard state != "stopped", let name = u["Name"] as? String, !name.isEmpty else { return nil }
        let durationMs = (u["Duration"] as? Double) ?? (u["Total Time"] as? Double) ?? 0
        return NotchModel.Track(title: name, artist: u["Artist"] as? String ?? "", app: app, playing: state == "playing",
                                duration: durationMs / 1000, position: u["Playback Position"] as? Double ?? 0,
                                positionAt: .now, id: (u["Track ID"] as? String) ?? "\(app):\(name)", bundle: bundle)
    }

    private func update(_ info: NotchModel.Track?) {
        let old = model.track
        if info != old { model.track = info }
        guard let info else { model.artwork = nil; return }
        if old?.id != info.id {
            // A new song asks for its peek; the arbiter decides whether it shows (NotchModel.showPeek).
            if info.playing { model.showPeek(.song(info)) }
            Task { await fetchArtwork(for: info) }
        }
        if info.position == 0 { Task { await refreshPosition(app: info.app) } }
    }

    /// At launch (nothing was posted yet) and after a track change: ask the running player directly.
    func refreshFromApp() async {
        guard let p = MediaControl.player(), isRunning(p.bundle), await ScriptPermission.check(p.bundle) == .granted
        else { return }
        let r = await ScriptActions.run("""
            tell application "\(p.name)"
              if player state is stopped then return ""
              set d to duration of current track
              return (name of current track) & linefeed & (artist of current track) & linefeed & (player state as string) & linefeed & (player position as string) & linefeed & (d as string)
            end tell
            """, timeout: 3)
        let l = (r.output ?? "").components(separatedBy: "\n")
        guard l.count >= 5, !l[0].isEmpty else { return }
        // Spotify gives the duration in ms, Music in s.
        let d = Double(l[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        update(.init(title: l[0], artist: l[1], app: p.name, playing: l[2] == "playing",
                     duration: p.name == "Spotify" ? d / 1000 : d,
                     position: Double(l[3].replacingOccurrences(of: ",", with: ".")) ?? 0, positionAt: .now,
                     id: "\(p.name):\(l[0])", bundle: p.bundle))
    }

    private func refreshPosition(app: String) async {
        guard let bundle = [MediaControl.spotify, MediaControl.music].first(where: { $0.name == app })?.bundle,
              await ScriptPermission.check(bundle) == .granted else { return }
        let r = await ScriptActions.run("tell application \"\(app)\" to return player position as string", timeout: 2)
        guard let pos = Double((r.output ?? "").replacingOccurrences(of: ",", with: ".")), var t = model.track else { return }
        t.position = pos
        t.positionAt = .now
        model.track = t
    }

    private var artKey = ""

    private func adapterUpdate(_ info: NotchModel.Track?, artBase64: String?) {
        let old = model.track
        // The stream repeats itself (artwork arriving, the same state again): unchanged, nothing is redrawn.
        if info != old { model.track = info }
        guard let info else { model.artwork = nil; artKey = ""; return }
        // A new song asks for its peek; the arbiter decides whether it shows (NotchModel.showPeek).
        if old?.id != info.id, info.playing { model.showPeek(.song(info)) }
        // Artwork arrives a little later than the title, as base64; decode only when it changes.
        if let b64 = artBase64, b64.count > 100, String(b64.prefix(200)) + String(b64.count) != artKey {
            artKey = String(b64.prefix(200)) + String(b64.count)
            let id = info.id
            Task.detached(priority: .utility) {
                let image = Data(base64Encoded: b64).flatMap(NSImage.init(data:))
                await MainActor.run { if self.model.track?.id == id { self.model.artwork = image } }
            }
        } else if artBase64 == nil, old?.id != info.id {
            model.artwork = nil
        }
    }

    /// Scrubbing in the notch player.
    func seek(to seconds: Double) {
        guard var t = model.track else { return }
        t.position = seconds
        t.positionAt = .now
        model.track = t
        if MediaAdapter.shared.isAvailable {
            MediaAdapter.shared.seek(to: seconds)
            return
        }
        Task { _ = await ScriptActions.run("tell application \"\(t.app)\" to set player position to \(Int(seconds))", timeout: 3) }
    }

    private func fetchArtwork(for info: NotchModel.Track) async {
        artFor = info.id
        let bundle = info.app == "Spotify" ? MediaControl.spotify.bundle : MediaControl.music.bundle
        guard await ScriptPermission.check(bundle) == .granted else { model.artwork = nil; return }
        var image: NSImage?
        if info.app == "Spotify" {
            let r = await ScriptActions.run("tell application \"Spotify\" to return artwork url of current track", timeout: 3)
            if let s = r.output, let url = URL(string: s), url.scheme == "https",
               let (data, _) = try? await URLSession.shared.data(from: url) {
                image = NSImage(data: data)
            }
        } else {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-artwork-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            let r = await ScriptActions.run("""
                tell application "Music"
                  if (count of artworks of current track) is 0 then return ""
                  set d to raw data of artwork 1 of current track
                end tell
                set f to open for access (POSIX file \(ScriptActions.quoted(file.path))) with write permission
                set eof f to 0
                write d to f
                close access f
                return "ok"
                """, timeout: 4)
            if r.output == "ok" { image = NSImage(contentsOf: file) }
        }
        guard artFor == info.id else { return }  // the track changed meanwhile
        model.artwork = image
    }

    private func isRunning(_ bundle: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundle }
    }
}
