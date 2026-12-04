import Foundation
import Testing
@testable import Aethera

/// Owner's Mac 2026-11-22/23: CRM voice messages and his dictation shared one Kotib model, and a dictation waited
/// up to 3 minutes behind a CRM batch. These checks keep the CRM behind the key press, and keep the login item on the
/// copy in /Applications (it pointed at a deleted build folder, so Aethera never came back after it stopped).
@Suite("Background work yields to dictation")
struct BackgroundPriorityTests {
    @Test("CRM work may start only when no dictation is running and the last one was a while ago")
    func backgroundRule() {
        let quiet = UzbekTranscriber.backgroundQuiet
        #expect(UzbekTranscriber.mayRunBackground(foreground: 0, sinceForeground: quiet))
        #expect(!UzbekTranscriber.mayRunBackground(foreground: 1, sinceForeground: .seconds(3600)))  // a press is live
        // The pauses inside one held dictation and a second press right after must not let a CRM job in.
        #expect(!UzbekTranscriber.mayRunBackground(foreground: 0, sinceForeground: quiet - .seconds(1)))
    }

    @Test("A key-down makes waiting CRM work hold back, even before the model is loaded")
    func keyDownHoldsBackground() async throws {
        let uzbek = UzbekTranscriber(tinyasr: false)
        #expect(try await uzbek.waitForForegroundQuietReturnsQuickly())  // nothing pressed yet: CRM runs at once
        _ = try? await uzbek.warmUp()  // a dictation key-down (the model is missing here, the press still counts)
        let started = Flag()
        let waiter = Task {
            try? await uzbek.waitForForegroundQuiet()
            if !Task.isCancelled { await started.set() }
        }
        try await Task.sleep(for: .seconds(1))
        #expect(await !started.value)  // still holding back 1 s after the key-down
        waiter.cancel()
    }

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

private extension UzbekTranscriber {
    func waitForForegroundQuietReturnsQuickly() async throws -> Bool {
        let start = ContinuousClock.now
        try await waitForForegroundQuiet()
        return start.duration(to: .now) < .milliseconds(200)
    }
}

private actor Flag {
    private(set) var value = false
    func set() { value = true }
}
