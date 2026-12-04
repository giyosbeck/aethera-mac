import Foundation
import Testing
@testable import Aethera

/// Owner's Mac 2026-11-26: the notch asked macOS "may Aethera script Spotify?" on the main thread every 2 s, the
/// system call hung, and the whole app froze. The question now runs elsewhere and gives up after a timeout.
@Suite("Permission questions never freeze the app")
struct PermissionQueryTests {
    @Test("A question that never answers gives nil after the timeout instead of waiting forever")
    func hangingQuestionTimesOut() async {
        let never = Task<Int, Never> {
            while true { try? await Task.sleep(for: .seconds(60)) }
        }
        let start = ContinuousClock.now
        let answer = await PermissionQueries.first(never, within: .milliseconds(200))
        #expect(answer == nil)
        #expect(start.duration(to: .now) < .seconds(2))
        never.cancel()
    }

    @Test("A quick answer comes back as it is")
    func quickAnswer() async {
        let quick = Task<Int, Never> { 7 }
        #expect(await PermissionQueries.first(quick, within: .seconds(2)) == 7)
    }
}
