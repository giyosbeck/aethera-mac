import Foundation
import Testing
@testable import Aethera

/// A dictation press never waits for a model that isn't there, and the login item stays on the copy in /Applications
/// (it pointed at a deleted build folder, so Aethera never came back after it stopped — owner's Mac 2026-11-26).
@Suite("Dictation press and login item")
struct BackgroundPriorityTests {
    @Test("A missing model fails the press at once instead of waiting for a stand-in")
    func missingModelFailsFast() async {
        let uzbek = UzbekTranscriber(tinyasr: false)
        let start = ContinuousClock.now
        await #expect(throws: UzbekTranscriber.Failure.modelMissing) { _ = try await uzbek.transcribe([0, 0, 0]) }
        #expect(start.duration(to: .now) < .seconds(1))
    }

    @Test("Only the installed copy takes the login item, and only when it points somewhere else")
    func loginItemRepoint() {
        let installed = "/Applications/Aethera.app"
        #expect(LaunchAtLogin.shouldRepoint(running: installed, registered: nil))
        #expect(LaunchAtLogin.shouldRepoint(running: installed,
                                            registered: "/Users/x/aethera-mac/build/DD-notes-rel/Aethera.app"))
        #expect(!LaunchAtLogin.shouldRepoint(running: installed, registered: installed))
        // A test or Xcode build must never steal the login item from the installed app.
        #expect(!LaunchAtLogin.shouldRepoint(running: "/Users/x/aethera-mac/build/Release/Aethera.app", registered: nil))
    }
}
