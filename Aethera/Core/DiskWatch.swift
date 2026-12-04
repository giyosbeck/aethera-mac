import Foundation

/// Owner's Mac 2026-11-22: the disk was 97% full (14 GB free) and macOS emptied Aethera's Core ML cache, so the next
/// Uzbek dictation waited ~3.5 minutes while Kotib was compiled again. A notch line tells him before that happens.
@MainActor
enum DiskWatch {
    /// Below this much real free space (purgeable space not counted — that is what macOS deletes) the notch warns.
    nonisolated static let lowBytes: Int64 = 20_000_000_000
    /// One warning per this long, so a full disk does not nag all day.
    nonisolated static let repeatAfter: TimeInterval = 6 * 3600
    private static let warnedKey = "diskWatch.lastWarned"

    nonisolated static func shouldWarn(freeBytes: Int64, lastWarned: Date?, now: Date) -> Bool {
        guard freeBytes < lowBytes else { return false }
        guard let lastWarned else { return true }
        return now.timeIntervalSince(lastWarned) >= repeatAfter
    }

    /// Free bytes on the home volume, without the purgeable part.
    nonisolated static func freeBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return nil }
        return Int64(free)
    }

    /// Checks at launch and every 15 minutes.
    static func start(model: NotchModel, defaults: UserDefaults = .standard) {
        Task { @MainActor in
            while true {
                check(model: model, defaults: defaults)
                try? await Task.sleep(for: .seconds(900))
            }
        }
    }

    static func check(model: NotchModel, defaults: UserDefaults) {
        guard let free = freeBytes() else { return }
        let last = defaults.object(forKey: warnedKey) as? Date
        guard shouldWarn(freeBytes: free, lastWarned: last, now: .now) else { return }
        defaults.set(Date.now, forKey: warnedKey)
        let gb = free / 1_000_000_000
        Log.app.notice("disk low: \(gb) GB free")
        model.showPeek(.init(symbol: "internaldrive", text: String(localized: "Disk almost full"),
                             detail: String(localized: "\(gb) GB free — Uzbek dictation may slow down"), urgency: 1),
                       for: 8)
    }
}
