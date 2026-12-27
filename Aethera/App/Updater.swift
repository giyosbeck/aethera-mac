import AppKit
import CryptoKit
import Security

/// Updates for copies of Aethera outside this Mac (idea from Coucou's MacUpdater: check the new app's signature and
/// Gatekeeper before replacing anything; own code). Only release builds have a feed URL in Info.plist
/// (`AetheraUpdateFeed` = the public releases repo's releases/latest/download/update.json, built in by
/// scripts/release.sh from `credentials` AETHERA_RELEASE_REPO), so a personal build is never replaced.
/// Owner 2026-12-14 (Q3, option A): checked at launch and every 12 hours, installed by itself at a quiet moment —
/// no button, no switch.
///
/// Feed (written by scripts/release.sh): {"version":"0.2.0","build":"7","url":"https://…/Aethera-0.2.0-7.dmg",
/// "sha256":"…","notes":"…"}.
enum Updater {
    struct Update: Decodable, Equatable, Sendable {
        let version: String
        let build: String
        let url: URL
        let sha256: String
        var notes: String?
    }

    enum Failure: Error, Equatable {
        case noFeed, badDownload, checksum, notMounted, noApp, signature, gatekeeper, copy
    }

    static var feedURL: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "AetheraUpdateFeed") as? String)
            .flatMap { $0.isEmpty ? nil : URL(string: $0) }
            .flatMap { $0.scheme == "https" ? $0 : nil }  // never over plain HTTP
    }

    static var current: (version: String, build: String) {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
         Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")
    }

    /// "0.10.0" (7) is newer than "0.9.2" (12): versions compare part by part as numbers, then the build.
    static func isNewer(_ version: String, _ build: String, than current: (version: String, build: String)) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(version), b = parts(current.version)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return (Int(build) ?? 0) > (Int(current.build) ?? 0)
    }

    /// The newer version on the feed, or nil (none, no feed, offline).
    static func check(session: URLSession = .shared) async -> Update? {
        guard let feed = feedURL else { return nil }
        var request = URLRequest(url: feed, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let update = try? JSONDecoder().decode(Update.self, from: data),
              update.url.scheme == "https",
              isNewer(update.version, update.build, than: current) else { return nil }
        return update
    }

    /// Downloads, verifies and swaps in the new app, then relaunches. Throws before touching the installed app if
    /// any check fails.
    static func install(_ update: Update, reopens: Bool = true) async throws {
        let installed = Bundle.main.bundleURL
        let staged = installed.deletingLastPathComponent().appendingPathComponent(".Aethera-update.app")
        try await stage(update, at: staged)
        await relaunch(replacing: installed, with: staged, reopens: reopens)
    }

    /// The new app, checked, beside the installed one. The image is gone before the app quits: it would stay mounted.
    private static func stage(_ update: Update, at staged: URL) async throws {
        let (file, response) = try await URLSession.shared.download(from: update.url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.badDownload }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              sha256(data) == update.sha256.lowercased() else { throw Failure.checksum }
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-update-\(UUID().uuidString)")
        guard run("/usr/bin/hdiutil", ["attach", file.path, "-nobrowse", "-readonly", "-mountpoint", mount.path]) == 0
        else { throw Failure.notMounted }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let newApp = mount.appendingPathComponent("Aethera.app")
        guard FileManager.default.fileExists(atPath: newApp.path) else { throw Failure.noApp }
        // Same team AND the same app: another app of the same developer never replaces Aethera.
        guard signedBySameTeam(newApp), Bundle(url: newApp)?.bundleIdentifier == Bundle.main.bundleIdentifier
        else { throw Failure.signature }
        guard run("/usr/sbin/spctl", ["--assess", "--type", "execute", newApp.path]) == 0 else { throw Failure.gatekeeper }
        try? FileManager.default.removeItem(at: staged)
        guard run("/usr/bin/ditto", [newApp.path, staged.path]) == 0 else { throw Failure.copy }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The new app's signature is valid and carries the same team as the running one (a self-signed build has no
    /// team: then updates are refused — they only make sense for Developer ID builds).
    static func signedBySameTeam(_ app: URL) -> Bool {
        guard let mine = teamID(of: Bundle.main.bundleURL), let theirs = teamID(of: app) else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate),
                                         nil) == errSecSuccess else { return false }
        return mine == theirs
    }

    private static func teamID(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// A small shell waits for this process to quit, swaps the bundles (the old one goes to the Trash folder, not
    /// deleted) and opens the new app.
    @MainActor
    private static func relaunch(replacing installed: URL, with staged: URL, reopens: Bool) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Aethera-previous-\(Int(Date().timeIntervalSince1970)).app").path ?? "/tmp/Aethera-previous.app"
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        mv "$1" "$3" && mv "$2" "$1"\(reopens ? #" && open "$1""# : "")
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", installed.path, staged.path, trash]
        try? p.run()
        AppRelauncher.quit()
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let exit = ProcessExit(p)
        do { try p.run() } catch { return -1 }
        exit.wait()
        return p.terminationStatus
    }
}

/// Finds and installs updates by itself (release builds only); Settings → About shows what it last did.
@MainActor
@Observable
final class UpdateCenter {
    static let shared = UpdateCenter()
    private(set) var available: Updater.Update?
    private(set) var status = ""
    private(set) var busy = false
    private var loop: Task<Void, Never>?

    static let checkEvery: Duration = .seconds(12 * 3600)
    /// A quiet moment: nobody has touched the Mac for this long, and Aethera isn't listening, typing or answering and
    /// has no timer running (timers live only in memory; the restart would drop them).
    nonisolated static let quietAfter: TimeInterval = 600
    static let quietRetry: Duration = .seconds(300)

    var isConfigured: Bool { Updater.feedURL != nil }

    /// Checks now and every 12 hours; a newer version is installed at the next quiet moment (Aethera restarts into it).
    /// `isBusy`: Aethera is in the middle of something the user is doing.
    func startAutomatic(isBusy: @escaping @MainActor () -> Bool) {
        guard isConfigured, loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                if self?.available != nil { await self?.installWhenQuiet(isBusy: isBusy) }
                try? await Task.sleep(for: Self.checkEvery)
            }
        }
    }

    /// Waits for a quiet moment, then installs. A failed install waits for the next check.
    private func installWhenQuiet(isBusy: @MainActor () -> Bool) async {
        while !Task.isCancelled {
            if Self.isQuiet(userIdle: Self.userIdleSeconds(), busy: isBusy()) {
                await install()
                return
            }
            try? await Task.sleep(for: Self.quietRetry)
        }
    }

    nonisolated static func isQuiet(userIdle: TimeInterval, busy: Bool) -> Bool {
        !busy && userIdle >= quietAfter
    }

    /// Seconds since the last key press, click or mouse move anywhere on this Mac.
    private static func userIdleSeconds() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    func check() async {
        guard isConfigured else {
            status = String(localized: "Updates are not set up for this copy.")
            return
        }
        busy = true
        available = await Updater.check()
        busy = false
        status = available.map { String(localized: "Version \($0.version) is available.") }
            ?? String(localized: "Aethera is up to date.")
    }

    func install() async {
        guard let update = available else { return }
        busy = true
        status = String(localized: "Downloading \(update.version)…")
        do {
            try await Updater.install(update)
        } catch {
            busy = false
            status = Self.describe(error)
            Log.app.error("update failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// One whole sentence per failure, so each language can phrase it naturally.
    private static func describe(_ error: Error) -> String {
        switch error as? Updater.Failure {
        case .checksum: String(localized: "Update not installed: the download was damaged. Nothing was changed.")
        case .signature: String(localized: "Update not installed: it isn't signed by the same developer. Nothing was changed.")
        case .gatekeeper: String(localized: "Update not installed: macOS didn't accept it. Nothing was changed.")
        case .notMounted, .noApp: String(localized: "Update not installed: the disk image was not readable. Nothing was changed.")
        default: String(localized: "Update not installed: the download failed. Nothing was changed.")
        }
    }
}
