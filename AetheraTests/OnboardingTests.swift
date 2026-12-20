import Foundation
import Testing
@testable import Aethera

/// Onboarding: five steps since 2026-12-14 (owner review) — hello and language, permissions, the AI, the dictation key,
/// talking — and the tour never gets stuck on a step that is hidden or gone.
@MainActor
@Suite("Onboarding")
struct OnboardingTests {
    private func fresh() throws -> (OnboardingModel, UserDefaults, String) {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (OnboardingModel(defaults: defaults), defaults, suite)
    }

    @Test("Six steps in the owner's order (subtitles last since 2026-12-20) — the screen choice only with two or more displays; every step has its own number")
    func steps() throws {
        let (m, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        let six: [OnboardingModel.Step] = [.welcome, .permissions, .cloud, .dictation, .talk, .subtitles]
        #expect(m.steps == (m.displays.count > 1
            ? [.welcome, .permissions, .cloud, .dictation, .screen, .talk, .subtitles] : six))
        #expect(Set(OnboardingModel.Step.allCases.map(\.rawValue)).count == OnboardingModel.Step.allCases.count)
    }

    @Test("A tour stored on the voice lesson (gone) carries on at the step after it, not at the start")
    func lessonStepMovesOn() throws {
        let (_, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        d.set(7, forKey: "onboarding.step")
        #expect(OnboardingModel(defaults: d).step == .screen)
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
        #expect(Set(OnboardingModel.retired.keys) == [1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 13])
        // New steps take new numbers (14 and up); a retired number never comes back.
        #expect(OnboardingModel.Step.allCases.allSatisfy { OnboardingModel.retired[$0.rawValue] == nil })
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
