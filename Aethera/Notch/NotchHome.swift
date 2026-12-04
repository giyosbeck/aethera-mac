import AppKit
import EventKit
import Observation

/// Live facts for the notch home view (hover the idle notch): what's playing, the next event today, the battery.
/// Read only while the home view is open (every 2 s) — nothing runs while the notch is closed.
@MainActor
@Observable
final class NotchHome {
    struct Event: Equatable {
        var time: String
        var title: String
        /// A Zoom / Meet / Teams / … link found in the event — the notch shows "Join".
        var joinURL: URL?
    }

    /// A player is running but Aethera may not ask it yet — the widget offers the macOS prompt instead of firing it
    /// on a mere hover.
    private(set) var playerNeedsPermission: String?
    private(set) var nextEvent: Event?
    private(set) var battery: (level: Int, charging: Bool)?
    @ObservationIgnored private let store = EKEventStore()

    /// Players that answer AppleScript, most specific first.
    static let players: [(bundle: String, name: String)] = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")]

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func refresh() async {
        battery = ComputerActions.batteryStatus().map { ($0.level, $0.charging) }
        nextEvent = upcomingEvent()
        await refreshTrack()
    }

    /// The widget's buttons: straight to the player (Spotify, not whatever the media key picks), then refresh.
    func media(_ action: String) {
        Task {
            await MediaControl.send(action)
            try? await Task.sleep(for: .milliseconds(300))
            await refresh()
        }
    }

    /// Runs the player's script once on purpose, so macOS shows its Automation prompt (owner clicks "Allow").
    func allowPlayer() {
        guard let name = playerNeedsPermission else { return }
        Task {
            _ = await ScriptActions.run("tell application \"\(name)\" to return player state as string", timeout: 30)
            await refresh()
        }
    }

    /// The track itself comes from NowPlaying; here only: is a player running that Aethera may not script yet?
    private func refreshTrack() async {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let player = Self.players.first { running.contains($0.bundle) }
        guard let player else { playerNeedsPermission = nil; return }
        guard let status = await ScriptPermission.check(player.bundle) else { return }  // no answer yet: keep the last
        playerNeedsPermission = status == .notAsked ? player.name : nil
    }

    private func upcomingEvent(now: Date = .now) -> Event? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) else { return nil }
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
        guard let e = events.first else { return nil }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        let where_ = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }.joined(separator: " ")
        return Event(time: f.string(from: e.startDate), title: e.title ?? "", joinURL: Self.meetingLink(in: where_))
    }

    /// The first video-call link in an event's URL, location or notes.
    nonisolated static func meetingLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "whereby.com", "webex.com",
                     "meet.jit.si", "telemost.yandex.ru", "telemost.360.yandex.ru"]
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).first { url in
            guard let host = url.host?.lowercased() else { return false }
            return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

/// Whether Aethera may send Apple events to an app, asked without showing the macOS prompt.
enum ScriptPermission {
    enum Status: Sendable { case granted, notAsked, denied, notRunning }

    /// `status` off the main thread, nil when it has not answered within `timeout`. The system call waits on tccd
    /// and can hang: on the owner's Mac (2026-11-26, Spotify open) it froze the whole app on the main thread.
    /// A call still hanging is shared, never started again.
    static func check(_ bundleID: String, timeout: Duration = .seconds(2)) async -> Status? {
        await PermissionQueries.shared.check(bundleID, timeout: timeout)
    }

    static func status(for bundleID: String) -> Status {
        var target = AEAddressDesc()
        let id = Array(bundleID.utf8)
        let made = id.withUnsafeBytes { AECreateDesc(typeApplicationBundleID, $0.baseAddress, $0.count, &target) }
        guard made == noErr else { return .denied }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) {
        case noErr: return .granted
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(procNotFound): return .notRunning
        default: return .denied
        }
    }
}

/// One permission question per app at a time, each on its own thread (see `ScriptPermission.check`).
actor PermissionQueries {
    static let shared = PermissionQueries()
    private var inFlight: [String: Task<ScriptPermission.Status, Never>] = [:]

    func check(_ bundleID: String, timeout: Duration) async -> ScriptPermission.Status? {
        let task: Task<ScriptPermission.Status, Never>
        if let running = inFlight[bundleID] {
            task = running
        } else {
            task = Task.detached(priority: .utility) { ScriptPermission.status(for: bundleID) }
            inFlight[bundleID] = task
            Task { _ = await task.value; self.finished(bundleID) }
        }
        return await Self.first(task, within: timeout)
    }

    private func finished(_ bundleID: String) { inFlight[bundleID] = nil }

    /// The task's answer, or nil after `timeout` — without waiting for a task that never ends.
    nonisolated static func first<T: Sendable>(_ task: Task<T, Never>, within timeout: Duration) async -> T? {
        await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
            let once = Once(done)
            Task { once.resume(await task.value) }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(nil)
            }
        }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        init(_ c: CheckedContinuation<T?, Never>) { continuation = c }
        func resume(_ value: T?) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}
