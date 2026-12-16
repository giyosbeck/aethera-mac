import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import IOKit.ps

/// Computer use, layer 1 (owner 2026-11-13: "it should really use the computer"): system facts, volume, apps, the
/// YouTube player's keys and files — through macOS APIs, no screenshots or vision, each well under 100 ms.
/// What each came to is `Told`: facts for the AI to word (CommandBrain.phrase) and a line of Persona's to say without it.
@MainActor
enum ComputerActions {
    // MARK: - System facts

    static func battery(_ l: SpokenLanguage) -> Told {
        let b = batteryStatus()
        return Told(l) { Persona.battery(b, $0) }
    }

    /// Level and power state (the notch home view shows it too). nil on Macs without a battery.
    static func batteryStatus() -> (level: Int, charging: Bool, plugged: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let d = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any],
              let level = d[kIOPSCurrentCapacityKey] as? Int
        else { return nil }
        return (level, (d[kIOPSIsChargingKey] as? Bool) == true,
                (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
    }

    static func disk(_ l: SpokenLanguage) -> Told {
        let space = diskSpace()
        return Told(l) { Persona.disk(space, $0) }
    }

    private static func diskSpace() -> (free: Int64, total: Int64)? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                          .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity
        else { return nil }
        return (free / 1_000_000_000, Int64(total) / 1_000_000_000)
    }

    static func runningApps(_ l: SpokenLanguage) -> Told {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        return Told(l) { Persona.running(apps, front: front, $0) }
    }

    static func frontmost(_ l: SpokenLanguage) -> Told {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        return Told(l) { Persona.front(front, $0) }
    }

    // MARK: - Volume (default output device, CoreAudio)

    private static func outputDevice() -> AudioObjectID? {
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return ok == noErr ? id : nil
    }

    private static func volumeAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func volume() -> Float? {
        guard let dev = outputDevice() else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = volumeAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    /// "up" / "down" (±15 %), "mute" / "unmute", or a number 0–100.
    static func setVolume(_ spoken: String, _ l: SpokenLanguage) -> Told {
        guard let dev = outputDevice() else { return Told(l, Persona.noSoundOutput) }
        let s = spoken.lowercased()
        if s.contains("unmute") || s.contains("включи") || s.contains("mute") || s.contains("выключи") {
            var flag = UInt32(s.contains("unmute") || s.contains("включи") ? 0 : 1)
            var addr = volumeAddress(kAudioDevicePropertyMute)
            let r = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &flag)
            let muted = flag == 1
            return r == noErr ? Told(l) { Persona.muted(muted, $0) } : Told(l, Persona.cannotMute)
        }
        let current = volume() ?? 0.5
        var target: Float32
        if let n = Int(s.filter(\.isNumber)) { target = Float32(min(100, max(0, n))) / 100 }
        else if s.range(of: "down|тише|lower|quiet", options: .regularExpression) != nil { target = max(0, current - 0.15) }
        else if s.range(of: "up|громче|loud|higher", options: .regularExpression) != nil { target = min(1, current + 0.15) }
        else { return Told(l) { Persona.notALevel(spoken, $0) } }
        var addr = volumeAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let r = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &target)
        let percent = Int((target * 100).rounded())
        return r == noErr ? Told(l) { Persona.volumeSet(percent, $0) } : Told(l, Persona.cannotSetVolume)
    }

    // MARK: - Apps

    /// A running app whose name matches what was said ("telegram", "хром" → Chrome via AppLauncher's names).
    private static func runningApp(_ name: String) -> NSRunningApplication? {
        let want = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let exact = apps.first(where: { $0.localizedName?.lowercased() == want }) { return exact }
        if let url = AppLauncher.find(want),
           let byURL = apps.first(where: { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }) {
            return byURL
        }
        return apps.first { $0.localizedName?.lowercased().split(separator: " ").contains(Substring(want)) == true }
    }

    /// quit / hide / switch. Quitting asks the app to quit normally, so unsaved documents still get their own prompt.
    static func app(_ action: String, _ name: String, _ l: SpokenLanguage) -> Told {
        if action == "switch" || action == "open" {
            if let app = runningApp(name) {
                app.activate()
                let title = app.localizedName ?? name
                return Told(l) { Persona.switched(title, $0) }
            }
            if let url = AppLauncher.find(name) {
                AppLauncher.open(url)
                return Told(l) { Persona.opening(url.deletingPathExtension().lastPathComponent, $0) }
            }
            return Told(l) { Persona.notFound(name, $0) }
        }
        guard let app = runningApp(name) else { return Told(l) { Persona.notRunning(name, $0) } }
        let title = app.localizedName ?? name
        if action == "hide" { app.hide(); return Told(l) { Persona.hidden(title, $0) } }
        // Closing is never what any other word falls through to ("minimize").
        guard action == "quit" else { return Told(l) { Persona.onlyQuitHideSwitch(title, $0) } }
        return app.terminate() ? Told(l) { Persona.quitting(title, $0) } : Told(l) { Persona.didNotQuit(title, $0) }
    }

    // MARK: - YouTube player keys

    /// "Full screen my YouTube video", "play the video": YouTube's own player keys (f, k) in the browser in front —
    /// window full screen made the whole browser full screen and the video didn't play (owner 2026-11-13 11:29).
    /// nil when the front tab isn't YouTube.
    static func youtubeKey(_ action: String, _ l: SpokenLanguage) async -> Told? {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let app = front == "com.google.Chrome" ? "Google Chrome" : front == "com.apple.Safari" ? "Safari" : nil
        guard let app else { return nil }
        let current = app == "Google Chrome" ? "active tab of front window" : "current tab of front window"
        let r = await ScriptActions.run("tell application \"\(app)\" to return URL of \(current)", timeout: 3)
        guard let url = r.output, url.contains("youtube.com/watch") || url.contains("youtube.com/shorts") else { return nil }
        let fullScreen = action != "play" && action != "pause"
        _ = UIControl.pressKey(fullScreen ? "f" : "k")
        return Told(l) { Persona.youTubeKey(fullScreen: fullScreen, $0) }
    }

    nonisolated static func mentionsVideo(_ command: String) -> Bool {
        command.lowercased().range(of: #"(video|youtube|clip|видео|ютуб|ролик)"#, options: .regularExpression) != nil
    }

    // MARK: - Files

    /// count / list / size / recent for a standard folder (Downloads by default).
    static func files(_ question: String, _ folderSpoken: String, command: String, _ l: SpokenLanguage) -> Told {
        let said = [question, folderSpoken, command].joined(separator: " ")
        let folder = FileFinder.folder(in: folderSpoken) ?? FileFinder.folder(in: said) ?? FileFinder.folder(in: "downloads")!
        let name = folder.lastPathComponent
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey, .contentTypeKey]
        guard let all = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return Told(l) { Persona.cannotRead(name, $0) }
        }
        // "How many images…": only that kind is counted, and the facts say so — never a total passed off as it.
        let kind = FileKind.detect(said)
        let items = kind.map { k in all.filter { k.matches((try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType) } }
            ?? all
        let counted: Persona.Counted = (items.count, kind, all.count, name)
        let q = (question + " " + command).lowercased()
        if q.contains("size") || q.contains("big") || q.contains("размер") || q.contains("вес") {
            var bytes: Int64 = 0
            for item in items {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                bytes += Int64(size)
            }
            let megabytes = bytes / 1_000_000
            return Told(l) { Persona.files(counted, megabytes: megabytes, $0) }
        }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let byDate = items.sorted { modified($0) > modified($1) }
        let newest = byDate.map { $0.lastPathComponent }
        if items.isEmpty { return Told(l) { Persona.noFiles(kind, in: name, $0) } }
        if q.contains("recent") || q.contains("latest") || q.contains("last") || q.contains("послед") || q.contains("нов") {
            return Told(l) { Persona.newest(newest, kind, in: name, $0) }
        }
        if q.contains("list") || q.contains("what") || q.contains("покажи") || q.contains("что") || q.contains("which") {
            return Told(l) { Persona.files(counted, newest: newest, $0) }
        }
        return Told(l) { Persona.files(counted, $0) }
    }
}
