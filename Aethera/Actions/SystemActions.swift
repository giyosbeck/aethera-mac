import AppKit

/// Media keys (play/pause, next, previous) — work with Music, Spotify, YouTube in the browser, anything that
/// listens to the keyboard's media keys. No per-app Automation permission needed.
enum MediaKeys {
    private static let play: Int32 = 16      // NX_KEYTYPE_PLAY
    private static let next: Int32 = 17      // NX_KEYTYPE_NEXT
    private static let previous: Int32 = 18  // NX_KEYTYPE_PREVIOUS

    static func send(_ action: String) {
        let key: Int32 = switch action {
        case "next": next
        case "previous": previous
        default: play  // play and pause are the same toggle key
        }
        post(key, down: true)
        post(key, down: false)
    }

    private static func post(_ key: Int32, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        let data1 = Int((key << 16) | (down ? 0xA00 : 0xB00))
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                           windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
            .cgEvent?.post(tap: .cghidEventTap)
    }
}

/// Opens URLs in the requested browser.
@MainActor
enum BrowserOpener {
    /// Settings → where sites the user asks to OPEN go (default: his own browser — owner 2026-11-13: "open YouTube
    /// for me = in my browser"). Lookups, the agent and Gmail reading always use Aethera's browser (AgentBrowser).
    @MainActor static var useOwnBrowser = false

    @MainActor static func open(_ url: URL, in browser: SiteResolver.Browser) {
        let web = url.scheme == "https" || url.scheme == "http"
        if web, browser == .own || (browser == .systemDefault && useOwnBrowser) {
            AgentBrowser.shared.open(url)
            return
        }
        let bundle: String? = switch browser {
        case .chrome: "com.google.Chrome"
        case .safari: "com.apple.Safari"
        case .systemDefault, .own, .mine: nil
        }
        if let bundle, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

/// In-app countdown timers (F2: they live while Aethera runs).
@MainActor
final class TimerCenter {
    private var tasks: [UUID: (end: Date, task: Task<Void, Never>)] = [:]
    var onFire: ((SpokenLanguage) -> Void)?
    /// End times of the running timers, whenever they change (the notch shows them live).
    var onChange: (([Date]) -> Void)?

    func start(seconds: TimeInterval, language: SpokenLanguage) {
        let id = UUID()
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.tasks[id] = nil
            self?.changed()
            self?.onFire?(language)
        }
        tasks[id] = (Date.now.addingTimeInterval(seconds), task)
        changed()
    }

    /// The notch's ✕ on a running timer.
    func cancel(end: Date) {
        for (id, t) in tasks where t.end == end {
            t.task.cancel()
            tasks[id] = nil
        }
        changed()
    }

    private func changed() { onChange?(tasks.values.map(\.end).sorted()) }
}
