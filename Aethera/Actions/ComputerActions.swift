import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import IOKit.ps

/// Computer use, layer 1 (owner 2026-11-13: "it should really use the computer"): system facts, volume, apps, the
/// YouTube player's keys and files — through macOS APIs, no screenshots or vision, each well under 100 ms.
/// Every function returns plain FACTS; the speaking model words them (see CommandBrain.phrase).
@MainActor
enum ComputerActions {
    // MARK: - System facts

    static func battery() -> String {
        guard let b = batteryStatus() else { return "This Mac has no battery information." }
        return "Battery at \(b.level)%" + (b.charging ? ", charging." : b.plugged ? ", plugged in." : ", on battery.")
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

    static func disk() -> String {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                          .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity
        else { return "Couldn't read the disk space." }
        return "\(free / 1_000_000_000) GB free of \(Int64(total) / 1_000_000_000) GB."
    }

    static func runningApps() -> String {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
        return "\(apps.count) apps open: \(apps.prefix(8).joined(separator: ", ")). In front: \(front)."
    }

    static func frontmost() -> String {
        "In front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing")."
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
    static func setVolume(_ spoken: String) -> String {
        guard let dev = outputDevice() else { return "Couldn't find the sound output." }
        let s = spoken.lowercased()
        if s.contains("unmute") || s.contains("включи") || s.contains("mute") || s.contains("выключи") {
            var flag = UInt32(s.contains("unmute") || s.contains("включи") ? 0 : 1)
            var addr = volumeAddress(kAudioDevicePropertyMute)
            let r = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &flag)
            return r == noErr ? (flag == 1 ? "Sound muted." : "Sound unmuted.") : "This output can't be muted."
        }
        let current = volume() ?? 0.5
        var target: Float32
        if let n = Int(s.filter(\.isNumber)) { target = Float32(min(100, max(0, n))) / 100 }
        else if s.range(of: "down|тише|lower|quiet", options: .regularExpression) != nil { target = max(0, current - 0.15) }
        else if s.range(of: "up|громче|loud|higher", options: .regularExpression) != nil { target = min(1, current + 0.15) }
        else { return "The volume was not changed: \"\(spoken)\" is not a level." }
        var addr = volumeAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let r = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &target)
        return r == noErr ? "Volume set to \(Int((target * 100).rounded()))%." : "This output's volume can't be changed."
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
    static func app(_ action: String, _ name: String) -> String {
        if action == "switch" || action == "open" {
            if let app = runningApp(name) { app.activate(); return "Switched to \(app.localizedName ?? name)." }
            if let url = AppLauncher.find(name) { AppLauncher.open(url); return "Opening \(url.deletingPathExtension().lastPathComponent)." }
            return "Couldn't find \(name)."
        }
        guard let app = runningApp(name) else { return "\(name) isn't running." }
        let title = app.localizedName ?? name
        if action == "hide" { app.hide(); return "\(title) hidden." }
        // Closing is never what any other word falls through to ("minimize").
        guard action == "quit" else { return "Nothing was done to \(title): Aethera can only quit, hide or switch to an app." }
        return app.terminate() ? "Quitting \(title)." : "\(title) didn't quit."
    }

    // MARK: - YouTube player keys

    /// "Full screen my YouTube video", "play the video": YouTube's own player keys (f, k) in the browser in front —
    /// window full screen made the whole browser full screen and the video didn't play (owner 2026-11-13 11:29).
    /// nil when the front tab isn't YouTube.
    static func youtubeKey(_ action: String) async -> String? {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let app = front == "com.google.Chrome" ? "Google Chrome" : front == "com.apple.Safari" ? "Safari" : nil
        guard let app else { return nil }
        let current = app == "Google Chrome" ? "active tab of front window" : "current tab of front window"
        let r = await ScriptActions.run("tell application \"\(app)\" to return URL of \(current)", timeout: 3)
        guard let url = r.output, url.contains("youtube.com/watch") || url.contains("youtube.com/shorts") else { return nil }
        let key = action == "play" || action == "pause" ? "k" : "f"
        _ = UIControl.pressKey(key)
        return action == "play" || action == "pause" ? "Pressed play/pause in the YouTube player."
            : "Switched the YouTube video's full screen."
    }

    nonisolated static func mentionsVideo(_ command: String) -> Bool {
        command.lowercased().range(of: #"(video|youtube|clip|видео|ютуб|ролик)"#, options: .regularExpression) != nil
    }

    // MARK: - Files

    /// count / list / size / recent for a standard folder (Downloads by default).
    static func files(_ question: String, _ folderSpoken: String, command: String = "") -> String {
        let said = [question, folderSpoken, command].joined(separator: " ")
        let folder = FileFinder.folder(in: folderSpoken) ?? FileFinder.folder(in: said) ?? FileFinder.folder(in: "downloads")!
        let name = folder.lastPathComponent
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey, .contentTypeKey]
        guard let all = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return "Couldn't read \(name)."
        }
        // "How many images…": only that kind is counted, and the facts say so — never a total passed off as it.
        let kind = FileKind.detect(said)
        let items = kind.map { k in all.filter { k.matches((try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType) } }
            ?? all
        let what = kind.map { "\($0.noun) (of \(all.count) items)" } ?? "items"
        let q = (question + " " + command).lowercased()
        if q.contains("size") || q.contains("big") || q.contains("размер") || q.contains("вес") {
            var bytes: Int64 = 0
            for item in items {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                bytes += Int64(size)
            }
            return "\(name) holds \(items.count) \(what), \(bytes / 1_000_000) MB in files at the top level."
        }
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        let byDate = items.sorted { modified($0) > modified($1) }
        let newest = byDate.map { $0.lastPathComponent }
        if items.isEmpty { return "No \(kind?.noun ?? "items") in \(name)." }
        if q.contains("recent") || q.contains("latest") || q.contains("last") || q.contains("послед") || q.contains("нов") {
            return "Newest \(kind?.noun ?? "items") in \(name): " + newest.prefix(3).joined(separator: "; ") + "."
        }
        if q.contains("list") || q.contains("what") || q.contains("покажи") || q.contains("что") || q.contains("which") {
            return "\(items.count) \(what) in \(name), newest: " + newest.prefix(5).joined(separator: "; ") + "."
        }
        return "\(items.count) \(what) in \(name)."
    }
}
