import Foundation
import Testing
@testable import Aethera

/// Onboarding after the owner's 2026-11-14 decisions: Aethera does not listen all the time unless he turns it on, the
/// voice lesson only matters (and only shows) while it listens, and the tour never gets stuck on a step that is
/// hidden now.
@MainActor
@Suite("Onboarding")
struct OnboardingTests {
    private func fresh() throws -> (OnboardingModel, UserDefaults, String) {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (OnboardingModel(defaults: defaults), defaults, suite)
    }

    @Test("A new Mac starts with listening off — the notch Talk button and fn are the way in")
    func listeningOffByDefault() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!AppSettings(defaults: defaults).listeningEnabled)
    }

    @Test("Language, the AI and listening are part of the tour; the voice lesson only while listening")
    func steps() throws {
        let (m, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        #expect(m.steps.contains(.language) && m.steps.contains(.cloud) && m.steps.contains(.listening))
        #expect(Set(OnboardingModel.Step.allCases.map(\.rawValue)).count == OnboardingModel.Step.allCases.count)
        #expect(!m.steps.contains(.wakeWord))
        m.listening = true
        #expect(m.steps.contains(.wakeWord))
        // The lesson comes right after the listening switch, so turning it on leads straight to it.
        let i = try #require(m.steps.firstIndex(of: .listening))
        #expect(m.steps[i + 1] == .wakeWord)
    }

    @Test("A stored step that is hidden now still moves on instead of leaving the tour stuck")
    func hiddenStepMovesOn() throws {
        let (_, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        d.set(OnboardingModel.Step.wakeWord.rawValue, forKey: "onboarding.step")  // lesson open, then listening off
        let m = OnboardingModel(defaults: d)
        #expect(m.step == .wakeWord && !m.steps.contains(.wakeWord))
        m.next()
        #expect(m.step == (m.steps.contains(.screen) ? .screen : .ready))  // the screen step shows only with 2+ displays
        m.back()
        #expect(m.step == .listening)
    }

    @Test("A tour stored on a step that is gone carries on at the step after it; its number is never reused")
    func retiredStepsCarryOn() throws {
        let (_, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        for (old, next) in OnboardingModel.retired {
            #expect(OnboardingModel.Step(rawValue: old) == nil)
            d.set(old, forKey: "onboarding.step")
            #expect(OnboardingModel(defaults: d).step == next)
        }
        #expect(Set(OnboardingModel.retired.keys) == [4, 10, 11, 13])
    }

    @Test("The step is remembered across launches, in its own defaults")
    func persists() throws {
        let (m, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        m.next()
        #expect(OnboardingModel(defaults: d).step == m.step)
        #expect(m.step != .welcome)
    }
}
