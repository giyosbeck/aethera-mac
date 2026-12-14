import AppKit
import Observation

/// First-run flow. Permission states are polled once a second only while the window is open — the user grants
/// Accessibility in System Settings, and the step must turn green the moment they do.
@MainActor
@Observable
final class OnboardingModel {
    /// Raw values are stored ("onboarding.step"), so a new step gets a new number — its place is the declaration order.
    enum Step: Int, CaseIterable {
        // `cloud` (12) is "Connect an AI" since 2026-12-14 — nothing is understood without it, so it comes early.
        case welcome = 0, microphone = 1, accessibility = 2, fnKey = 3, language = 8, cloud = 12, location = 4, personal = 11,
             listening = 9, wakeWord = 7, connect = 10, notes = 13, screen = 5, ready = 6
    }

    private let defaults: UserDefaults
    private(set) var step: Step
    private(set) var micGranted = Permissions.microphoneGranted
    private(set) var axGranted = Permissions.accessibilityGranted
    private(set) var fnUsage = FnKeyUsage.current
    private(set) var locationAllowed = LocationProvider.shared.isAllowed
    private(set) var displays = DisplayInfo.current()
    private(set) var gmailConnected = GmailDirect.isSetUp
    private(set) var personalGranted = Set(Permissions.Personal.allCases.filter(Permissions.granted))
    /// Mirrors “Listen for Aethera”. Off by default (owner 2026-11-14: the notch Talk button and fn are the way in), and
    /// the voice lesson only matters — and only shows — when it is on.
    var listening = false
    /// Notes: the macOS "record system audio" prompt was asked for (there is no API to read its answer).
    private(set) var systemAudioAsked: Bool
    private var timer: Timer?

    /// `defaults`: tests pass their own suite — the test host is the app, so `.standard` is the owner's real settings.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        step = Step(rawValue: defaults.integer(forKey: "onboarding.step")) ?? .welcome
        systemAudioAsked = defaults.bool(forKey: Self.systemAudioAskedKey)
    }

    static let systemAudioAskedKey = "notes.systemAudioAsked"

    /// Opens the Mac's sound for a moment so macOS asks "record system audio" now, not in the middle of a call.
    func askSystemAudio() {
        let tap = SystemAudioTap()
        tap.start { _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { tap.stop() }  // the prompt is answered by then (or later)
        systemAudioAsked = true
        defaults.set(true, forKey: Self.systemAudioAskedKey)
    }

    /// Steps actually shown: the screen step only with more than one display, the voice lesson only while listening.
    var steps: [Step] {
        Step.allCases.filter { ($0 != .screen || displays.count > 1) && ($0 != .wakeWord || listening) }
    }

    var canGoBack: Bool { steps.first != step }
    var isLast: Bool { steps.last == step }

    /// By declaration order, so a stored step that is hidden now (listening switched off, a display unplugged) still
    /// moves on instead of leaving the tour stuck.
    func next() {
        let order = Step.allCases
        guard let at = order.firstIndex(of: step), let n = order[(at + 1)...].first(where: steps.contains) else { return }
        go(to: n)
    }

    func back() {
        let order = Step.allCases
        guard let at = order.firstIndex(of: step), let p = order[..<at].last(where: steps.contains) else { return }
        go(to: p)
    }

    /// "Show welcome tour again" starts from the first step.
    func restartTour() { go(to: .welcome) }

    private func go(to s: Step) {
        step = s
        defaults.set(s.rawValue, forKey: "onboarding.step")
    }

    /// Adds Aethera to the Accessibility list with the system prompt — only once per launch, so the dialog
    /// doesn't pop up again every time the button is pressed.
    private var promptedAccessibility = false
    func openAccessibility() {
        if !promptedAccessibility {
            promptedAccessibility = true
            Permissions.requestAccessibility()
        }
        SystemLinks.openAccessibility()
    }

    func requestMicrophone() {
        Task {
            _ = await Permissions.requestMicrophone()
            refresh()
        }
    }

    /// The system prompt the first time; after a "Don't Allow", System Settings (the prompt never comes back).
    func allow(_ p: Permissions.Personal) {
        guard Permissions.undecided(p) else { SystemLinks.open(p); return }
        Task {
            _ = await Permissions.request(p)
            refresh()
        }
    }

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        micGranted = Permissions.microphoneGranted
        axGranted = Permissions.accessibilityGranted
        fnUsage = FnKeyUsage.current
        locationAllowed = LocationProvider.shared.isAllowed
        displays = DisplayInfo.current()
        gmailConnected = GmailDirect.isSetUp
        personalGranted = Set(Permissions.Personal.allCases.filter(Permissions.granted))
    }
}
