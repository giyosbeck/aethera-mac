import AppKit
import Observation

/// First-run flow: five steps since 2026-12-14 (owner review) — hello and language, permissions, the AI, the dictation
/// key, talking in the notch — and subtitles from a video with «Connect to Claude» since 2026-12-20, plus the screen
/// choice when there are two or more displays. The displays are polled
/// once a second only while the window is open.
@MainActor
@Observable
final class OnboardingModel {
    /// Raw values are stored ("onboarding.step"), so a new step gets a new number — its place is the declaration order.
    enum Step: Int, CaseIterable {
        case welcome = 0, permissions = 14, cloud = 12, dictation = 15, screen = 5, talk = 16, subtitles = 17
    }

    /// Steps that are gone, and where a tour stored on one carries on instead of starting over. Their numbers are
    /// never used again: location 4, personal 11, connect 10, call notes 13, voice lesson 7; and on 2026-12-14
    /// microphone 1 and accessibility 2 (now permissions), fn key 3 (now dictation), language 8 (now in welcome;
    /// carries on at the AI), listening 9 and ready 6 (now talk).
    static let retired: [Int: Step] = [
        4: .talk, 11: .talk, 10: .screen, 13: .screen, 7: .screen,
        1: .permissions, 2: .permissions, 3: .dictation, 8: .cloud, 9: .talk, 6: .talk,
    ]

    private let defaults: UserDefaults
    private(set) var step: Step
    private(set) var displays = DisplayInfo.current()
    private var timer: Timer?

    /// `defaults`: tests pass their own suite — the test host is the app, so `.standard` is the owner's real settings.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.integer(forKey: "onboarding.step")
        step = Step(rawValue: stored) ?? Self.retired[stored] ?? .welcome
    }

    /// Steps actually shown: the screen step only with more than one display.
    var steps: [Step] {
        Step.allCases.filter { $0 != .screen || displays.count > 1 }
    }

    var canGoBack: Bool { steps.first != step }
    var isLast: Bool { steps.last == step }

    /// By declaration order, so a stored step that is hidden now (a display unplugged) still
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
        displays = DisplayInfo.current()
    }
}
