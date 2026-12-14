import Foundation
import Testing
@testable import Aethera

/// Onboarding: the tour shows the steps that matter now (the wake word and its voice lesson went on 2026-12-14),
/// and never gets stuck on a step that is hidden or gone.
@MainActor
@Suite("Onboarding")
struct OnboardingTests {
    private func fresh() throws -> (OnboardingModel, UserDefaults, String) {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (OnboardingModel(defaults: defaults), defaults, suite)
    }

    @Test("Language, the AI and how to talk to Aethera are part of the tour; every step has its own number")
    func steps() throws {
        let (m, d, suite) = try fresh()
        defer { d.removePersistentDomain(forName: suite) }
        #expect(m.steps.contains(.language) && m.steps.contains(.cloud) && m.steps.contains(.listening))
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
        #expect(Set(OnboardingModel.retired.keys) == [4, 7, 10, 11, 13])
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
