import Foundation
import Testing
@testable import Aethera

/// AVAudioEngine reports a bad microphone format by raising an Objective-C exception. Unwinding through Swift left the
/// app broken and it crashed seconds later (owner 2026-11-15 16:06); the catcher must turn it into a plain error.
@Suite("Objective-C exceptions")
struct ObjCCatchTests {
    @Test("An exception becomes an error with its reason, and the app keeps running")
    func exceptionBecomesError() {
        var error: NSError?
        let ok = AetheraCatchException({
            NSException(name: .invalidArgumentException, reason: "Format mismatch", userInfo: nil).raise()
        }, &error)
        #expect(!ok)
        #expect(error?.localizedDescription == "Format mismatch")
    }

    @Test("Without an exception the block runs and nothing is reported")
    func normalRun() {
        var ran = false
        var error: NSError?
        #expect(AetheraCatchException({ ran = true }, &error))
        #expect(ran && error == nil)
    }
}
