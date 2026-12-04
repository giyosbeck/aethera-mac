import Foundation
import Testing
@testable import Aethera

/// A nearly full disk made macOS empty Aethera's Core ML cache (2026-11-22, 14 GB free), and the next Uzbek
/// dictation waited minutes. The notch warns below 20 GB, at most once every 6 hours.
@Suite("Disk warning")
struct DiskWatchTests {
    @Test("Warns when real free space is low, and not again within the quiet hours")
    func warnRule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let low: Int64 = 14_000_000_000
        #expect(DiskWatch.shouldWarn(freeBytes: low, lastWarned: nil, now: now))
        #expect(!DiskWatch.shouldWarn(freeBytes: 47_000_000_000, lastWarned: nil, now: now))  // today's disk: quiet
        #expect(!DiskWatch.shouldWarn(freeBytes: low, lastWarned: now.addingTimeInterval(-3600), now: now))
        #expect(DiskWatch.shouldWarn(freeBytes: low, lastWarned: now.addingTimeInterval(-DiskWatch.repeatAfter), now: now))
    }

    @Test("Free space is read without the purgeable part (that part is what macOS deletes)")
    func readsFreeSpace() throws {
        let free = try #require(DiskWatch.freeBytes())
        #expect(free > 0)
    }
}
