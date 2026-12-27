import Foundation

/// Tells when a helper program is over. `Process.waitUntilExit()` away from the main thread sometimes never returns
/// although the program is gone (measured 2026-12-27: 4 of 287 short ffmpeg runs, four at a time); the termination
/// handler came every time in 1000.
struct ProcessExit: Sendable {
    private let over = DispatchSemaphore(value: 0)

    /// Before `run()`: a short program may be over before anyone asks.
    init(_ process: Process) {
        process.terminationHandler = { [over] _ in over.signal() }
    }

    func wait() {
        over.wait()
        // Asked again, it answers at once.
        over.signal()
    }
}
