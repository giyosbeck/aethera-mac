import AppKit

/// "Open Simulator", "открой телеграм" — installed Mac apps. Before this, every "open X" went to the browser: the owner
/// asked for the iOS Simulator and got simulator.com and simulator.apple.com (2026-11-13).
@MainActor
enum AppLauncher {
    /// Spoken names whose app isn't found by its file name (Xcode's Simulator lives inside Xcode.app).
    private nonisolated static let bundleAliases: [String: String] = [
        "simulator": "com.apple.iphonesimulator", "ios simulator": "com.apple.iphonesimulator",
        "симулятор": "com.apple.iphonesimulator", "device hub": "com.apple.dt.Devices", "devices": "com.apple.dt.Devices",
        "telegram": "ru.keepcoder.Telegram", "телеграм": "ru.keepcoder.Telegram",
        "settings": "com.apple.systempreferences", "system settings": "com.apple.systempreferences",
        "настройки": "com.apple.systempreferences",
        "notes": "com.apple.Notes", "заметки": "com.apple.Notes",
        "calendar": "com.apple.iCal", "календарь": "com.apple.iCal",
        "reminders": "com.apple.reminders", "напоминания": "com.apple.reminders",
        "messages": "com.apple.MobileSMS", "сообщения": "com.apple.MobileSMS",
        "terminal": "com.apple.Terminal", "терминал": "com.apple.Terminal",
        "chrome": "com.google.Chrome", "хром": "com.google.Chrome",
        "safari": "com.apple.Safari", "сафари": "com.apple.Safari",
        "finder": "com.apple.finder", "photos": "com.apple.Photos", "фото": "com.apple.Photos",
        "music": "com.apple.Music", "weather": "com.apple.weather", "погода": "com.apple.weather",
        "ворд": "com.microsoft.Word", "эксель": "com.microsoft.Excel",
    ]

    /// Words that mean "the website, not the app".
    private nonisolated static let webWords = #"\b(site|website|web ?page|\.(com|ru|uz|org|net|io)|dot com|in (the )?browser|сайт|в браузере)\b"#

    /// Names to try for a spoken target: "simulator.apple.com" → ["simulator.apple.com", "simulator"].
    nonisolated static func candidates(_ target: String) -> [String] {
        let t = target.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var out = [t]
        if t.contains("."), let first = t.split(separator: ".").first { out.append(String(first)) }
        if t.hasPrefix("the ") { out.append(String(t.dropFirst(4))) }
        if t.hasSuffix(" app") { out.append(String(t.dropLast(4))) }
        return out.filter { !$0.isEmpty }
    }

    /// True when the user clearly means a website ("github.com", "the YouTube site").
    nonisolated static func wantsWebsite(_ command: String) -> Bool {
        command.lowercased().range(of: webWords, options: .regularExpression) != nil
    }

    /// A name we know as an app ("simulator", "телеграм") — if it isn't installed, say so instead of guessing a
    /// website (there is no iOS Simulator.app on the owner's Mac; it opened simulator.com).
    /// Whether a spoken name is an app — one of the names above or an installed app ("zoom" for zoom.us). "Close the
    /// deal with Akmal" is not "quit an app" (owner's test, 2026-12-14): quit, hide and switch need one of these.
    /// A running app counts by its name or one whole word of it: "Word" (Microsoft Word), "Code" (VS Code runs as
    /// "Code") — but "chat" is not ChatGPT.
    nonisolated static func isAppName(_ target: String, running: [String] = runningNames()) -> Bool {
        let names = candidates(target)
        let words = Set(running.flatMap { name in
            [name.lowercased()] + name.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        })
        return names.contains {
            bundleAliases[$0] != nil || browserWords.contains($0) || installed[$0] != nil || installedShort.contains($0) || words.contains($0)
        }
    }

    /// Names of the apps running with a Dock icon.
    nonisolated static func runningNames() -> [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
    }

    static func knownAppName(_ target: String) -> String? {
        candidates(target).first { bundleAliases[$0] != nil }
    }

    /// The installed app for a spoken target, if any.
    /// Xcode 27 has no Simulator.app: simulators live in DeviceHub (com.apple.dt.Devices) — owner: "it's renamed".
    private static let fallbackBundles: [String: String] = ["com.apple.iphonesimulator": "com.apple.dt.Devices"]

    static func find(_ target: String) -> URL? {
        for name in candidates(target) {
            if let id = bundleAliases[name] {
                for bundle in [id, fallbackBundles[id]].compactMap({ $0 }) {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) { return url }
                }
            }
            if let url = installed[name] { return url }
            if browserWords.contains(name) {
                return URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
            }
            // One word of the name: "Word" → Microsoft Word, "Zoom" → zoom.us. A site ("Google") is not its browser.
            if name.count > 2, !SiteResolver.isKnownSite(name),
               let full = installed.keys.filter({ $0.split { !$0.isLetter && !$0.isNumber }.contains(Substring(name)) }).min(by: {
                   ($0.count, $0) < ($1.count, $1)
               }) { return installed[full] }
        }
        return nil
    }

    /// "The browser": the one the Mac opens pages in.
    private nonisolated static let browserWords: Set = ["browser", "my browser", "браузер", "brauzer"]

    static func open(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Lower-cased app names → bundle URL, from the usual app folders (scanned once).
    private nonisolated static let installed: [String: URL] = {
        let fm = FileManager.default
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications", "/Applications/Xcode.app/Contents/Applications"]
        var map: [String: URL] = [:]
        for dir in dirs {
            for item in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                let name = String(item.dropLast(4)).lowercased()
                map[name] = map[name] ?? URL(fileURLWithPath: dir).appendingPathComponent(item)
            }
        }
        return map
    }()

    /// "zoom.us" is said "Zoom": the part before the first dot of an installed app's name.
    private nonisolated static let installedShort: Set<String> = Set(installed.keys.compactMap {
        $0.contains(".") ? $0.split(separator: ".").first.map(String.init) : nil
    })
}
